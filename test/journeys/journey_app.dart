import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:rove/di/injection.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/services/websocket_transport_service.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/recording_transport.dart';
import '../utils/scripted_app.dart';
import 'journey_target.dart';

/// The channel `path_provider` asks the platform for directories on.
const MethodChannel _pathProviderChannel = MethodChannel(
  'plugins.flutter.io/path_provider',
);

const Duration _pollInterval = Duration(milliseconds: 20);
const Duration _defaultTimeout = Duration(seconds: 20);

/// How long a recovery through the tasks may take: a homing cycle among it.
const Duration _recoveryTimeout = Duration(seconds: 60);

/// The units word for inches, and millimetres to the inch.
const String _inches = 'G20';
const double _mmPerInch = 25.4;

/// How close, in millimetres, the controller reads a position it has
/// reached: within a few of its motor steps.
const double _atPosition = 0.01;

/// The whole application, composed as the app composes it
/// ([configureOpenDependencies]), connected to a live controller over its
/// real link (§spec:backend-agnostic-journeys).
///
/// Nothing is scripted: the transport, the controller and its programs
/// are the [target]'s, and the app detects the backend when it connects.
/// The steps here are the operator's at the app. What the operator does at
/// the controller, and what the controller reports of itself, are the
/// target's.
class JourneyApp {
  JourneyApp._(this.target);

  /// The controller the app connects to.
  final JourneyTarget target;

  /// Where the listing shows each program the operator put, by name.
  final Map<String, String> _listedAt = {};

  StreamSubscription<ProgramRunState>? _runEnds;

  /// Every run end the app reached since it was composed, oldest first.
  /// The bloc settles a run's end state to Idle, or to Initial when the
  /// link closed, in the handler that emits it, so [execution] never holds
  /// it long enough for a step to read.
  final List<ProgramRunState> runEnds = [];

  /// How the newest run ended, or null while the newest run has not ended.
  ProgramRunState? get runEnd => _runStarted ? null : runEnds.lastOrNull;
  bool _runStarted = false;

  void _recordRunEnd(ProgramRunState state) {
    if (state is ProgramRunStarting) _runStarted = true;
    if (runPhaseOf(state) case RunPhase.ended || RunPhase.interrupted) {
      runEnds.add(state);
      _runStarted = false;
    }
  }

  /// The socket the app writes the controller's link on, which keeps what
  /// it wrote. It is the app's own socket class, so the app runs as it does
  /// on a machine.
  final RecordingTransport _socket = RecordingTransport();

  /// Every frame the app wrote on the controller's link, in order: text as
  /// sent and realtime bytes as `0xNN`.
  List<String> get written => List.unmodifiable(_socket.written);

  /// The lines of [program] the app wrote after the first [mark] frames of
  /// [written]: the lines a sender fed after the moment the mark names.
  /// A sender numbers each line it feeds (`N3 G1 X1`), so a frame is
  /// compared without its line number. A grblHAL check-mode validation
  /// streams the program between two `$C` toggles and runs none of it,
  /// so the lines it sends are no line a sender fed.
  List<String> programLinesAfter(int mark, String program) {
    final lines = {
      for (final line in program.split('\n'))
        if (line.trim().isNotEmpty) line.trim(),
    };
    final fed = <String>[];
    var checking = false;
    for (final frame in _socket.written.skip(mark)) {
      final text = frame.trim();
      if (text == _checkModeToggle) {
        checking = !checking;
      } else if (!checking &&
          lines.contains(text.replaceFirst(_lineNumber, ''))) {
        fed.add(text.replaceFirst(_lineNumber, ''));
      }
    }
    return fed;
  }

  /// The jogs the app wrote after the first [mark] frames of [written], as
  /// the target tells a jog on its link.
  List<String> jogsAfter(int mark) => [
    for (final frame in _socket.written.skip(mark))
      if (target.isJog(frame)) frame,
  ];

  /// The line number a sender puts ahead of a program line.
  static final RegExp _lineNumber = RegExp(r'^N\d+\s*');

  /// grblHAL's check-mode toggle, as a frame reads trimmed.
  static const String _checkModeToggle = '\$C';

  /// Composes the app with its profile pointed at [target], after the
  /// operator has put [programs] (content by name) where the app lists
  /// them and brought the machine up.
  static Future<JourneyApp> start(
    JourneyTarget target, {
    Map<String, String> programs = const {},
  }) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // The test binding answers every HTTP request with 400, and the
    // WebSocket handshake is an HTTP request. The controller is a real
    // server.
    HttpOverrides.global = null;
    final documents = await Directory.systemTemp.createTemp('rove_journey');
    addTearDown(() => documents.delete(recursive: true));

    final app = JourneyApp._(target);
    addTearDown(app.dispose);
    await target.open();
    for (final MapEntry(key: name, value: content) in programs.entries) {
      app._listedAt[name] = await target.operator.putProgram(name, content);
    }
    await target.operator.bringUp();

    await GetIt.instance.reset();
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          _pathProviderChannel,
          (_) async => documents.path,
        );
    await seedBenchProfile(
      controllerAddress: target.address,
      programDirectory: target.programDirectory,
    );
    await configureOpenDependencies(
      bindLinks: (getIt) => getIt
        ..unregister<WebSocketTransportService>()
        ..registerSingleton<WebSocketTransportService>(app._socket),
    );
    target.joinAppLink(GetIt.instance<TransportService>());
    app._runEnds = app.execution.stream.listen(app._recordRunEnd);
    startAsTheShellDoes(GetIt.instance);
    await app.waitFor(
      (app) => app.getIt<ProfileRepository>().activeProfile != null,
      'the profile to load',
    );
    return app;
  }

  GetIt get getIt => GetIt.instance;

  SystemLifecycleCubit get lifecycle => getIt<SystemLifecycleCubit>();
  ConnectionBloc get connection => getIt<ConnectionBloc>();
  ProgramRunBloc get execution => getIt<ProgramRunBloc>();
  FileManagementBloc get files => getIt<FileManagementBloc>();
  RunJobViewCubit get runJob => getIt<RunJobViewCubit>();
  SceneManager get scene => getIt<SceneManager>();

  /// The tasks the Tasks panel shows.
  List<UserTask> get shownTasks => getIt<UserTasksCubit>().state;

  /// The task titled [title] the Tasks panel shows, or null.
  UserTask? taskTitled(String title) =>
      shownTasks.where((task) => task.title == title).firstOrNull;

  /// The operator presses [action] on a task the Tasks panel shows, and the
  /// step dispatches it as the panel does (`user_tasks.dart`): a machine
  /// command through the communication service, an application action
  /// through the bloc that owns it. An action no journey presses fails the
  /// step.
  Future<void> pressTaskAction(UserTaskAction action) async {
    switch (action.type) {
      case UserTaskActionType.machineCommand:
        final sent = await getIt<CommunicationService>().sendTypedCommand(
          action.command!,
        );
        if (!sent) fail('The app did not send ${action.label}');
      case UserTaskActionType.applicationAction:
        switch (action.applicationActionId!) {
          case ApplicationActionId.enableMachine:
            await getIt<MachinePowerCubit>().enable();
          case ApplicationActionId.homeMachine:
            getIt<HomingBloc>().add(const HomingRequested());
          case final other:
            fail('No journey presses ${other.name}');
        }
      case UserTaskActionType.navigate || UserTaskActionType.dismiss:
        fail('${action.label} does not recover the machine');
    }
  }

  /// The operator recovers from a stop the way the Tasks panel offers:
  /// presses the action of the task that reports the machine's safety, and
  /// again while one stands, until the app shows the machine safe and
  /// operational and the controller reports it accepts motion. Fails when
  /// no task offers a way out.
  Future<void> recoverThroughTasks({
    Duration timeout = _recoveryTimeout,
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (true) {
      final report = await target.oracle.report();
      if (report.safe &&
          lifecycle.state.lifecycle.safetyState is SafetyOk &&
          lifecycle.state.lifecycle.isOperational) {
        return;
      }
      if (DateTime.now().isAfter(deadline)) {
        fail(
          'The machine did not recover through its tasks. It reports '
          '$report; tasks: ${shownTasks.map((task) => task.title).toList()}',
        );
      }
      final safety = shownTasks
          .where((task) => _safetyTasks.contains(task.id))
          .firstOrNull;
      if (safety == null) {
        await Future<void>.delayed(_pollInterval);
        continue;
      }
      final action = safety.defaultAction;
      await pressTaskAction(action);
      await waitFor(
        (app) => !app.shownTasks.contains(safety),
        '${safety.title} to answer ${action.label}',
        timeout: _recoveryTimeout,
      );
    }
  }

  /// The tasks that report the machine's safety: an alarm, an emergency
  /// stop.
  static const Set<String> _safetyTasks = {
    UserTaskIds.stateMachineAlarm,
    UserTaskIds.stateEStop,
  };

  /// The operator connects to the controller, and the step waits until
  /// the link is open. [connect] also waits for a machine the app can
  /// operate, which a machine found moving or in alarm is not yet.
  Future<void> openLink() async {
    connection.add(ConnectRequested(target.address));
    await waitFor(
      (app) => app.connection.state is CncConnected,
      'the link to open',
    );
  }

  /// The operator connects to the controller, and the step waits until
  /// the app is operational.
  Future<void> connect() async {
    connection.add(ConnectRequested(target.address));
    await waitFor(
      (app) => app.lifecycle.state.lifecycle.isOperational,
      'the app to become operational',
    );
  }

  /// The operator disconnects, and the step waits until the link is closed.
  Future<void> disconnect() async {
    connection.add(const DisconnectRequested());
    await waitFor(
      (app) => app.connection.state is! CncConnected,
      'the link to close',
    );
  }

  /// The operator selects [name] from the program directory,
  /// once the listing shows it, as the operator picks from the list.
  Future<void> selectProgram(String name) async {
    final path = _listedAt[name] ?? name;
    await waitFor(
      (app) =>
          app.files.state.directoryRoot != null &&
          app.files.state.entries.any((entry) => entry.path == path),
      'the listing to show $path',
    );
    files.add(
      FileManagementSelectEntry(ProgramDirectoryEntry(path: path, size: 0)),
    );
    await waitFor(
      (app) => app.files.state.selectedFile?.filename.endsWith(name) ?? false,
      'the program to be selected',
    );
  }

  /// Waits until the Run Job panel offers Start, as the operator waits
  /// for the control: the controller's settings are loaded and the
  /// selected program is validated.
  Future<void> awaitStartOffered() => waitFor(
    (app) => app.runJob.state.canStart,
    'the Run Job panel to offer Start',
  );

  /// The operator starts the selected program once the panel offers Start,
  /// and the step waits until the controller runs it. A program shows as
  /// selected while it is still being parsed, and Start is refused until
  /// then. A machine a restart left unhomed where a machine would not be
  /// ([JourneyTarget.homingLostToRestart]) is homed again first, where it
  /// stood.
  Future<void> startProgram() async {
    if (target.homingLostToRestart) await _homeWhereItStood();
    await awaitStartOffered();
    execution.add(const ProgramRunStartRequested());
    await waitFor(
      (app) => app.execution.state is ProgramRunning,
      'the run to start',
    );
  }

  /// The operator presses Home, then sends the machine back where it
  /// stood with a move typed at the console. A machine with homing
  /// switches keeps both its homing and its position through a restart.
  /// The target that loses its homing homes manually, which places every
  /// axis at home, so the move puts back the position the journey set up.
  Future<void> _homeWhereItStood() async {
    final stood = await target.oracle.report();
    getIt<HomingBloc>().add(const HomingRequested());
    await waitFor(
      (app) =>
          !app.target.homingLostToRestart &&
          app.getIt<HomingBloc>().state is! HomingInProgress,
      'the machine to home again after the controller restarted',
    );

    // The controller reports its machine position in millimetres, and
    // reads a move in the units it holds.
    final scale = stood.units == _inches ? 1 / _mmPerInch : 1.0;
    final at = [
      for (final mm in stood.machinePosition) (mm * scale).toStringAsFixed(4),
    ];
    final move = 'G53 G0 X${at[0]} Y${at[1]} Z${at[2]}';
    if (!await getIt<CommunicationService>().sendTypedCommand(
      SystemCommand(move),
    )) {
      fail('The app did not send $move');
    }
    final deadline = DateTime.now().add(_defaultTimeout);
    while (true) {
      final report = await target.oracle.report();
      final back = [
        for (final (axis, mm) in report.machinePosition.indexed)
          (mm - stood.machinePosition[axis]).abs() <= _atPosition,
      ].every((reached) => reached);
      if (report.idle && back) break;
      if (DateTime.now().isAfter(deadline)) {
        fail('The machine did not return to where it stood: $stood; $report');
      }
    }
    // The app sees the move end a report after the controller does.
    await awaitStartOffered();
  }

  /// Waits until the run reports the 0-based file [line] or a later one:
  /// the controller has reached it.
  Future<void> awaitLine(int line, {Duration timeout = _defaultTimeout}) =>
      waitFor(
        (app) => switch (app.execution.state) {
          ProgramRunning(:final currentLineIndex?) => currentLineIndex >= line,
          _ => false,
        },
        'the run to reach line ${line + 1}',
        timeout: timeout,
      );

  /// The operator pauses the run, and the step waits until the run is
  /// paused and the app shows the machine holding.
  Future<void> pauseProgram() async {
    execution.add(const ProgramRunPauseRequested());
    await waitFor(
      (app) =>
          app.execution.state is ProgramRunPaused &&
          app.lifecycle.state.lifecycle.activityState is ActivityHolding,
      'the run to pause and the machine to hold',
    );
  }

  /// Closes the app's link under it with no disconnect request, as a cable
  /// pulled or a network lost would.
  Future<void> dropLink() => getIt<TransportService>().disconnect();

  /// The operator stops the run, and the step waits until it has ended.
  Future<void> stopProgram() async {
    execution.add(const ProgramRunStopRequested());
    await waitFor(
      (app) => !_inProgress.contains(runPhaseOf(app.execution.state)),
      'the run to stop',
    );
  }

  /// Every run state the app passes through from now until [until] holds.
  Future<List<ProgramRunState>> recordRun({
    required bool Function(JourneyApp app) until,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final states = <ProgramRunState>[];
    final sub = execution.stream.listen(states.add);
    try {
      await waitFor(until, 'the run to end', timeout: timeout);
    } finally {
      await sub.cancel();
    }
    return states;
  }

  /// Waits until [condition] holds, failing with [what] after [timeout].
  Future<void> waitFor(
    bool Function(JourneyApp app) condition,
    String what, {
    Duration timeout = _defaultTimeout,
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (!condition(this)) {
      if (DateTime.now().isAfter(deadline)) {
        fail(
          'Timed out waiting for $what. Connection: ${connection.state}; '
          'lifecycle: ${lifecycle.state.lifecycle}; '
          'execution: ${execution.state}; files: ${files.state}; '
          'tasks: ${shownTasks.map((task) => task.title).toList()}',
        );
      }
      await Future<void>.delayed(_pollInterval);
    }
  }

  /// Samples [read] every [interval] until [until] holds, and returns
  /// every value read.
  Future<List<T>> sample<T>(
    T Function(JourneyApp app) read, {
    required bool Function(JourneyApp app) until,
    Duration interval = const Duration(milliseconds: 100),
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final values = <T>[];
    final deadline = DateTime.now().add(timeout);
    while (!until(this)) {
      if (DateTime.now().isAfter(deadline)) {
        fail('Sampling did not finish within $timeout: $values');
      }
      values.add(read(this));
      await Future<void>.delayed(interval);
    }
    return values;
  }

  /// The phases of a run still in progress, a stop the controller has not
  /// yet confirmed among them.
  static const _inProgress = {
    RunPhase.starting,
    RunPhase.running,
    RunPhase.paused,
    RunPhase.toolChange,
    RunPhase.aborting,
    RunPhase.stopping,
    RunPhase.stopUnconfirmed,
  };

  bool _disposed = false;

  /// Disconnects the app and leaves the controller idle for the next
  /// test.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _runEnds?.cancel();
    // The rest runs though the link fails to close in time, because the
    // next test would inherit the app and a controller left running.
    try {
      if (GetIt.instance.isRegistered<ConnectionBloc>()) await disconnect();
    } finally {
      await GetIt.instance.reset();
      await target.close();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_pathProviderChannel, null);
    }
  }
}
