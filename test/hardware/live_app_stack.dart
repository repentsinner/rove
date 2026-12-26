import 'dart:async';

import 'package:grblhal_protocol/grblhal_protocol.dart'
    show
        GrblMessageParser,
        GrblRealtimeReportParser,
        GrblStringMessage,
        GrblStringMessageType;
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/rove_infrastructure.dart';
import 'package:rove_infrastructure/src/backends/session_message_parser.dart';
import 'package:rove_infrastructure/src/backends/session_message_plane.dart';
import 'package:rove_infrastructure/src/backends/session_optional_members.dart';
import 'package:rove_backend_grblhal/src/grbl_message_plane.dart';
import 'package:rove_backend_grblhal/src/grbl_origin_router.dart';
import 'package:rove_backend_grblhal/src/grblhal_alarm_error_metadata_repository.dart';
import 'package:rove_backend_grblhal/src/grblhal_backend_parser.dart';
import 'package:rove_backend_grblhal/src/grblhal_initializer.dart';
import 'package:rove_backend_linuxcnc/src/linuxcnc_backend_parser.dart';
import 'package:rove_infrastructure/src/repositories/settings_repository_impl.dart';
import 'package:rove_infrastructure/src/repositories/user_tasks_repository_impl.dart';
import 'package:rove_infrastructure/src/services/websocket_transport_service.dart';
import 'package:test/test.dart';

import '../utils/real_run_stack.dart';
import '../utils/recording_transport.dart';
import '../utils/test_backends.dart';
import '../utils/test_mocks.dart';
import 'controller_test_fixture.dart';

const Duration _handshakeTimeout = Duration(seconds: 5);
const Duration _operationalTimeout = Duration(seconds: 20);
const Duration _runningTimeout = Duration(seconds: 15);
const Duration _pollInterval = Duration(milliseconds: 10);

/// The application stack on a live controller: the real connection stack
/// (transport, framer, strategies, connection bloc), the real command seam,
/// parser, distributor, initialization, and status polling, under the real
/// run stack ([RealRunStack]). The lifecycle owns the controller
/// projections the app shows (coordinates, fixture table, configuration,
/// overrides), and clears them when the link closes, as in the app.
class LiveApp {
  /// [validationGate] is the start gate a validation cubit publishes to;
  /// without one the run starts with no verdict to check.
  LiveApp({
    required String program,
    String filename = 'bench.nc',
    PreRunValidationGate? validationGate,
  }) {
    final transport = _connection.transport;
    final protocol = _connection.protocol;
    _coordination = CommunicationCoordinationService(
      transportService: transport,
      protocolService: protocol,
    );
    // The ports are built over the holder the bloc opens the link
    // through, so they reach the session the handshake ran in.
    final sessions = _connection.sessions;
    repository = CommunicationRepositoryImpl(
      coordinationService: _coordination,
      connectionStateProvider: _connection.bloc,
      messagePlane: SessionMessagePlane(sessions: sessions),
      sessions: sessions,
    );
    final alarmMetadata = SessionAlarmErrorMetadataRepository(sessions);
    final messageParser = GrblMessageParser(GrblRealtimeReportParser());
    final backendParser = SessionMessageParser(sessions);
    distributor = MachineMessageDistributor(
      backendParser,
      repository,
      _performanceMonitoring,
    );
    console = CommunicationService(repository, backendParser);
    _subscriptions.addAll([
      console.consoleMessages.listen(consoleMessages.add),
      console.rawMessageStream.listen((message) {
        if (message.startsWith('<')) lastStatusReport = message;
        if (GrblStringMessage.classify(message) ==
            GrblStringMessageType.welcome) {
          restarts++;
        }
      }),
      distributor.codesUpdates.listen((update) => activeCodes = update),
      distributor.errorUpdates.listen(errors.add),
    ]);
    _statusPoller = MachineStatusService(
      communicationRepository: repository,
      protocolService: protocol,
      pinnedHalNamesProvider: PinnedHalNamesProvider(),
      performance: _performanceMonitoring,
    );
    performance = MachinePerformanceCubit(distributor, link: _connection.bloc);
    coordinates = MachineCoordinatesCubit(distributor, link: _connection.bloc);
    fixtureTable = FixtureTableCubit(
      distributor,
      repository,
      link: _connection.bloc,
    );
    configuration = MachineConfigurationCubit(
      distributor,
      link: _connection.bloc,
    );

    // One task list serves the initializer and the run stack, as in the
    // app.
    final tasks = UserTasksRepositoryImpl();
    final initialization =
        MachineInitializationService(_connection.bloc.stream, [
          GrblHalInitializer(
            userTasksRepository: tasks,
            communicationRepository: repository,
            settingsRepository: SettingsRepositoryImpl(
              repository,
              distributor,
              link: _connection.bloc,
            ),
            alarmErrorRepository: alarmMetadata,
            messageParser: messageParser,
          ),
        ], _statusPoller);
    stack = RealRunStack(
      connection: _connection.bloc,
      distributor: distributor,
      initialization: initialization,
      communication: repository,
      streamingFactory: SessionCommandStreamingServiceFactory(sessions),
      motionRecord: linkMotion,
      bufferStatus: distributor.bufferStatusUpdates,
      performance: performance,
      file: GCodeFile(filename: filename, content: program),
      tasks: tasks,
      configuration: configuration,
      fixtureTable: fixtureTable,
      validationGate: validationGate,
    );
    _subscriptions.add(stack.bloc.stream.listen(_recordRunEnd));
    stack.lifecycle.startInitServiceLifecycle();
  }

  void _recordRunEnd(ProgramExecutionState state) {
    if (state is ProgramExecutionStarting) runEnd = null;
    if (runPhaseOf(state) case RunPhase.ended || RunPhase.interrupted) {
      runEnd = state;
    }
  }

  /// The link's record of motion, as the app's jog and run rules read it:
  /// the open link's session holds the record, and this port reads it.
  late final LinkMotionRecord linkMotion = SessionLinkMotionRecord(
    _connection.sessions,
  );

  /// Check-mode validation by the open link's session, as the app's
  /// validation cubit reaches it.
  late final CheckModeValidationService checkModeValidation =
      SessionCheckModeValidationService(_connection.sessions);
  late final RealConnectionStack _connection = RealConnectionStack(
    handshakeTimeout: _handshakeTimeout,
    communication: () => repository,
    webSocket: RecordingTransport(),
  );
  late final PerformanceMonitoringBloc _performanceMonitoring =
      PerformanceMonitoringBloc(link: _connection.bloc);
  late final CommunicationCoordinationService _coordination;
  late final CommunicationRepositoryImpl repository;
  late final MachineMessageDistributor distributor;
  late final MachineStatusService _statusPoller;
  late final MachinePerformanceCubit performance;
  late final MachineCoordinatesCubit coordinates;
  late final FixtureTableCubit fixtureTable;
  late final MachineConfigurationCubit configuration;
  late final RealRunStack stack;

  /// The operator console's send path: a typed line goes out tagged as the
  /// operator's, and its reply echoes to [consoleMessages].
  late final CommunicationService console;

  final List<StreamSubscription<Object?>> _subscriptions = [];

  /// Every message the console received, in order.
  final List<ConsoleMessage> consoleMessages = [];

  /// Every controller error the distributor reported, in order.
  final List<ErrorUpdate> errors = [];

  /// The last modal state the controller reported to the app.
  CodesUpdate? activeCodes;

  /// The last status report the controller sent, as received.
  String? lastStatusReport;

  /// How many times the controller has announced a restart to the app.
  /// A reset has taken effect once this count has grown. Until then the
  /// controller may still be reading what was sent ahead of the reset.
  int restarts = 0;

  /// Every task the connection bloc reported, in order.
  /// The tasks the connection reported, read from the stack's journal.
  List<UserTask> get connectionTasks => _connection.reportedTasks;

  /// What the stack wrote to the wire, in order.
  List<String> get written =>
      (_connection.transport as RecordingTransport).written;

  SystemLifecycle get lifecycle => stack.lifecycle.state.lifecycle;

  ProgramExecutionState get execution => stack.bloc.state;

  /// How the newest run ended, or null while none has. The bloc settles a
  /// run's end state to Idle, or to Initial when the link closed, in the
  /// handler that emits it (§spec:derived-state), so [execution] never
  /// holds it long enough for a test to read.
  ProgramExecutionState? runEnd;

  bool get reportedConnectionLost => connectionTasks.any(
    (task) => task.id == UserTaskIds.communicationDisconnected,
  );

  /// Connects and waits for the link to be operational.
  Future<void> connect() async {
    _connection.bloc.add(ConnectRequested(controllerUrl));
    await until(
      () => lifecycle.isOperational,
      _operationalTimeout,
      'the link to become operational',
    );
  }

  /// Disconnects at the operator's request and waits for the phase to
  /// show it.
  Future<void> disconnect() async {
    _connection.bloc.add(const DisconnectRequested());
    await until(
      () => lifecycle.phase == SystemPhase.disconnected,
      _handshakeTimeout,
      'the phase to become disconnected',
    );
  }

  /// Waits until the connect sequence has delivered what the app asks the
  /// controller for: its settings, fixture offsets, and modal state, and a
  /// status report with the work offset.
  Future<void> awaitConnectSequence() => until(
    () =>
        configuration.currentConfiguration != null &&
        fixtureTable.state.slots.isNotEmpty &&
        activeCodes != null &&
        switch (coordinates.state) {
          MachineCoordinatesUpdated(workCoordinateOffsets: _?) => true,
          _ => false,
        },
    _operationalTimeout,
    'the settings, fixture offsets, modal state, and work offset',
  );

  /// Waits until the machine is ready to run a program.
  Future<void> awaitReady() => until(
    () => lifecycle.capabilities.contains(MachineCapability.canRunProgram),
    _operationalTimeout,
    'the machine to be ready to run a program',
  );

  /// Starts the program and waits until the machine is executing it:
  /// [lines] are acknowledged and the run reports a line at or past
  /// [firstMoveLine], the 0-based file line of the program's first move.
  ///
  /// The start does not wait for the controller to answer the queries the
  /// app sends on becoming operational. Their replies arrive during the
  /// first burst, and the sender counts none of them as its own.
  ///
  /// [timeout] bounds the wait for that line to be reported.
  Future<void> startAndFeed(
    int lines, {
    required int firstMoveLine,
    Duration timeout = _runningTimeout,
  }) async {
    await awaitReady();
    stack.bloc.add(const ProgramExecutionStartRequested());
    await until(
      () => switch (execution) {
        ProgramExecutionRunning(
          :final commandsAcknowledged,
          :final currentLineIndex?,
        ) =>
          commandsAcknowledged >= lines && currentLineIndex >= firstMoveLine,
        _ => false,
      },
      timeout,
      '$lines lines to be acknowledged and a line of motion to be reported',
    );
  }

  /// Closes the socket under the stack, with no disconnect request to the
  /// connection bloc.
  Future<void> abortSocket() => _connection.transport.disconnect();

  /// Sends one realtime byte on the stack's own link, past the application.
  void sendRealtime(int byte) => _connection.transport.sendRawBytes([byte]);

  Future<void> dispose() async {
    _statusPoller.dispose();
    if (_connection.bloc.state is CncConnected) {
      _connection.bloc.add(const DisconnectRequested());
      await _connection.bloc.stream
          .firstWhere((state) => state is! CncConnected)
          .timeout(_handshakeTimeout, onTimeout: () => const CncDisconnected());
    }
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await stack.dispose();
    await coordinates.close();
    await fixtureTable.close();
    await configuration.close();
    await performance.close();
    distributor.dispose();
    await _performanceMonitoring.close();
    await _connection.dispose();
    _connection.transport.dispose();
  }
}

/// Polls [condition] until it holds. Fails naming [what] after [timeout].
Future<void> until(
  bool Function() condition,
  Duration timeout,
  String what,
) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out after $timeout waiting for $what');
    }
    await Future<void>.delayed(_pollInterval);
  }
}

/// Polls [condition] for up to [timeout] and returns whether it held.
Future<bool> within(bool Function() condition, Duration timeout) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) return false;
    await Future<void>.delayed(_pollInterval);
  }
  return true;
}

/// What the controller holds of the state the app projects, read on a
/// fixture connection with no reset.
class ControllerState {
  ControllerState._({
    required this.status,
    required this.parserState,
    required this.offsets,
    required this.settings,
  });

  /// Reads the controller's state, including the `$` settings numbered in
  /// [settingNumbers].
  static Future<ControllerState> read({
    List<int> settingNumbers = const [],
  }) async {
    final link = ControllerTestFixture(controllerUrl);
    await link.connect();
    try {
      return await readOn(link, settingNumbers: settingNumbers);
    } finally {
      await link.disconnect();
    }
  }

  /// Reads the controller's state on an open [link].
  static Future<ControllerState> readOn(
    ControllerTestFixture link, {
    List<int> settingNumbers = const [],
  }) async {
    final status = await link.statusWith(['WCO', 'WCS', 'Ov']);
    final parser = (await link.command(
      r'$G',
    )).firstWhere((line) => line.startsWith('[GC:'));
    final offsets = <String, List<double>>{};
    for (final line in await link.command(r'$#')) {
      final match = RegExp(r'^\[([A-Z0-9.]+):([-0-9.,]+)').firstMatch(line);
      if (match == null) continue;
      offsets[match.group(1)!] = _numbers(match.group(2)!);
    }
    final settings = <int, String>{};
    for (final number in settingNumbers) {
      final reply = await link.command('\$$number');
      final line = reply.firstWhere((l) => l.startsWith('\$$number='));
      settings[number] = line.substring(line.indexOf('=') + 1);
    }
    return ControllerState._(
      status: status,
      parserState: parser,
      offsets: offsets,
      settings: settings,
    );
  }

  /// A status report carrying the work offset, system, and overrides.
  final String status;

  /// The `[GC:…]` parser-state report.
  final String parserState;

  /// The `$#` table by name (`G54`, `G92`, `TLO`, …), axes in order.
  final Map<String, List<double>> offsets;

  /// The `$` settings asked for, by number.
  final Map<int, String> settings;

  List<double> _field(String name) {
    final match = RegExp('\\|$name:([-0-9.,]+)').firstMatch(status);
    return match == null ? const [] : _numbers(match.group(1)!);
  }

  List<double> get machinePosition => _field('MPos');
  List<double> get workOffset => _field('WCO');
  List<int> get overrides => _field('Ov').map((v) => v.round()).toList();

  /// The work position the controller reports: machine minus work offset.
  List<double> get workPosition => [
    for (var i = 0; i < machinePosition.length; i++)
      machinePosition[i] - workOffset[i],
  ];

  /// 0 for G54 through 5 for G59.
  int get workCoordinateSystem {
    final name = RegExp(r'\|WCS:G5([4-9])').firstMatch(status)!.group(1)!;
    return int.parse(name) - _g54Digit;
  }

  static const int _g54Digit = 4;

  /// The parser-state words, `G21`, `T2`, and so on.
  List<String> get modalWords =>
      parserState.substring(4, parserState.length - 1).split(' ');

  static List<double> _numbers(String csv) =>
      csv.split(',').map(double.parse).toList();
}
