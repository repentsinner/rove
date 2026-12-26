// Each test homes the machine before and after it runs.
@Timeout(Duration(minutes: 8))
@Tags(['hardware'])
library;

import 'dart:async';
import 'dart:io';

import 'package:gcode_core/gcode_core.dart' show Point;
import 'package:grblhal_protocol/grblhal_protocol.dart'
    as grbl
    show MachineStatus;
import 'package:grblhal_protocol/grblhal_protocol.dart'
    show
        GrblMessageParser,
        GrblMessageResultType,
        GrblRealtimeReportParser,
        StatusUpdateResult;
import 'package:logging/logging.dart';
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
import 'package:test/test.dart';
import 'package:rove_backend_grblhal/src/grblhal_initialization.dart';

import '../utils/real_run_stack.dart';
import '../utils/test_backends.dart';
import '../utils/test_mocks.dart';
import 'controller_test_fixture.dart';

/// How far the test square travels from its start, per axis. The machine
/// starts at its post-homing pull-off just inside the positive end of
/// travel, so negative moves of this size stay inside any envelope.
const int _squareSideMm = 5;

/// Segments per side. Many short segments keep lines flowing to the
/// controller for most of the run, so a fault lands mid-stream.
const int _segmentsPerSide = 20;

/// Slow enough that the square takes about ten seconds.
const int _feedMmPerMin = 120;

/// A small square in relative moves that ends where it started.
final String _program = () {
  const step = _squareSideMm / _segmentsPerSide;
  String side(String axis, double delta) =>
      List.filled(_segmentsPerSide, 'G1 $axis$delta').join('\n');
  return [
    'G21',
    'G91',
    'G1 F$_feedMmPerMin',
    side('X', -step),
    side('Y', -step),
    side('X', step),
    side('Y', step),
    'G90',
    '',
  ].join('\n');
}();

/// 0-based file line of the program's first move. A run that reports a
/// line at or past it is executing motion.
const int _firstMoveLineIndex = 3;

const Duration _handshakeTimeout = Duration(seconds: 5);
const Duration _operationalTimeout = Duration(seconds: 20);
const Duration _runningTimeout = Duration(seconds: 15);

/// How long the controller has to come to rest once left alone.
const Duration _restTimeout = Duration(seconds: 30);

const Duration _pollInterval = Duration(milliseconds: 10);
const Duration _controllerSettle = Duration(milliseconds: 500);

/// grblHAL realtime bytes.
const int _softReset = 0x18;
const int _statusReport = 0x87;

/// A setting with no effect on a machine at rest: the arc tolerance.
const int _harmlessSetting = 12;
const double _harmlessValue = 0.004;
const double _harmlessAlternative = 0.003;

/// A value grblHAL refuses for any numeric setting.
const String _refusedValue = 'abc';

/// The status report mask setting, the mask Rove writes, and a mask
/// without the fields Rove reads beyond the position and the buffer.
const int _statusMaskSetting = 10;
const int _fullMask = GrblHalInitialization.statusReportMask;
const int _reducedMask = 3;

/// How long the controller has to answer a refresh query.
const Duration _answerTimeout = Duration(seconds: 10);

/// The application stack on a live controller: the real connection stack
/// (transport, framer, strategies, connection bloc), the real command seam,
/// parser, distributor, initialization, and status polling, under the real
/// run stack ([RealRunStack]).
class _LiveRun {
  /// [refreshFacts] gives the lifecycle the distributor, so it refreshes
  /// cached controller facts as the app does.
  _LiveRun({bool refreshFacts = false}) {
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
    _distributor = MachineMessageDistributor(
      SessionMessageParser(sessions),
      repository,
      _performanceMonitoring,
    );
    _statusPoller = MachineStatusService(
      communicationRepository: repository,
      protocolService: protocol,
      pinnedHalNamesProvider: PinnedHalNamesProvider(),
      performance: _performanceMonitoring,
    );
    _performance = MachinePerformanceCubit(
      _distributor,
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
              _distributor,
              link: _connection.bloc,
            ),
            alarmErrorRepository: alarmMetadata,
            messageParser: messageParser,
          ),
        ], _statusPoller);
    stack = RealRunStack(
      connection: _connection.bloc,
      distributor: _distributor,
      initialization: initialization,
      communication: repository,
      streamingFactory: SessionCommandStreamingServiceFactory(sessions),
      motionRecord: linkMotion,
      bufferStatus: _distributor.bufferStatusUpdates,
      performance: _performance,
      file: GCodeFile(filename: 'square.nc', content: _program),
      tasks: tasks,
      factSource: refreshFacts ? _distributor : null,
    );
    stack.lifecycle.startInitServiceLifecycle();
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
  );
  late final PerformanceMonitoringBloc _performanceMonitoring =
      PerformanceMonitoringBloc(link: _connection.bloc);
  late final CommunicationCoordinationService _coordination;
  late final CommunicationRepositoryImpl repository;
  late final MachineMessageDistributor _distributor;

  /// The distributor the stack's parser feeds.
  MachineMessageDistributor get distributor => _distributor;
  late final MachineStatusService _statusPoller;
  late final MachinePerformanceCubit _performance;
  late final RealRunStack stack;

  /// The owner of the link, for a holder of controller facts a test
  /// builds on this run.
  ConnectionStateProvider get link => _connection.bloc;

  /// Every task the connection bloc reported, in order.
  /// The tasks the connection reported, read from the stack's journal.
  List<UserTask> get connectionTasks => _connection.reportedTasks;

  SystemLifecycle get lifecycle => stack.lifecycle.state.lifecycle;

  ProgramExecutionState get execution => stack.bloc.state;

  bool get reportedConnectionLost => connectionTasks.any(
    (task) => task.id == UserTaskIds.communicationDisconnected,
  );

  /// Connects and waits for the link to be operational.
  Future<void> connect() async {
    _connection.bloc.add(ConnectRequested(controllerUrl));
    await _until(
      () => lifecycle.isOperational,
      _operationalTimeout,
      'the link to become operational',
    );
  }

  /// Starts the program and waits until the machine is executing it:
  /// [lines] are acknowledged and the run reports a line of motion.
  ///
  /// The start does not wait for the controller to answer the queries the
  /// app sends on becoming operational. Their replies arrive during the
  /// first burst, and the sender counts none of them as its own.
  Future<void> startAndFeed(int lines) async {
    await _until(
      () => lifecycle.capabilities.contains(MachineCapability.canRunProgram),
      _operationalTimeout,
      'the machine to be ready to run a program',
    );
    stack.bloc.add(const ProgramExecutionStartRequested());
    await _until(
      () => switch (execution) {
        ProgramExecutionRunning(
          :final commandsAcknowledged,
          :final currentLineIndex?,
        ) =>
          commandsAcknowledged >= lines &&
              currentLineIndex >= _firstMoveLineIndex,
        _ => false,
      },
      _runningTimeout,
      '$lines lines to be acknowledged and a line of motion to be reported',
    );
  }

  /// Closes the socket under the stack, with no disconnect request to the
  /// connection bloc.
  Future<void> abortSocket() => _connection.transport.disconnect();

  /// Sends one realtime byte on the stack's own link.
  void sendRealtime(int byte) => _connection.transport.sendRawBytes([byte]);

  Future<void> dispose() async {
    _statusPoller.dispose();
    if (_connection.bloc.state is CncConnected) {
      _connection.bloc.add(const DisconnectRequested());
      await _connection.bloc.stream
          .firstWhere((state) => state is! CncConnected)
          .timeout(_handshakeTimeout, onTimeout: () => const CncDisconnected());
    }
    await stack.dispose();
    await _performance.close();
    _distributor.dispose();
    await _performanceMonitoring.close();
    await _connection.dispose();
    _connection.transport.dispose();
  }
}

/// Polls [condition] until it holds. Fails naming [what] after [timeout].
Future<void> _until(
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
Future<bool> _within(bool Function() condition, Duration timeout) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) return false;
    await Future<void>.delayed(_pollInterval);
  }
  return true;
}

/// What the controller reports on a raw connection that sends it nothing
/// but status requests: the state it settled in, and the position field of
/// that report.
///
/// Connects without the fixture's reset sequence, so the report shows what
/// the fault left behind.
Future<({grbl.MachineStatus? status, String? position})>
_observeController() async {
  final parser = GrblMessageParser(GrblRealtimeReportParser());
  final socket = await WebSocket.connect(controllerUrl);
  grbl.MachineStatus? status;
  String? position;
  final sub = socket.listen(
    wholeLines((line) {
      final result = parser.parseMessage(content: line);
      if (!result.isSuccess) return;
      final message = result.value;
      if (message.type != GrblMessageResultType.statusUpdate) return;
      status = (message as StatusUpdateResult).status;
      // Only the position field is kept; the rest of the line is dropped.
      position = RegExp(r'[MW]Pos:[-0-9.,]+').firstMatch(line)?.group(0);
    }),
  );
  try {
    final deadline = DateTime.now().add(_restTimeout);
    while (status != grbl.MachineStatus.idle &&
        status != grbl.MachineStatus.hold) {
      if (DateTime.now().isAfter(deadline)) break;
      socket.add(String.fromCharCode(_statusReport));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return (status: status, position: position);
  } finally {
    await sub.cancel();
    await socket.close();
  }
}

/// @spec §spec:derived-state — cached controller facts on a live grblHAL
/// controller. Each test drives the real application stack with fact
/// refresh and checks that a cached fact follows the controller after a
/// change the app did not make.
///
/// Every move stays inside a [_squareSideMm] mm square from the post-homing
/// position. Each test leaves the controller reset, unlocked, homed, and
/// idle.
void main() {
  Logger.root.level = Level.INFO;
  Logger.root.onRecord.listen(
    (record) =>
        print('${record.level.name}: ${record.loggerName}: ${record.message}'),
  );

  if (controllerUrl.isEmpty) {
    print('GRBLHAL_URL not set — skipping hardware tests.');
    return;
  }

  setUpAll(RealConnectionStack.registerFallbacks);

  _LiveRun? run;

  /// Resets, unlocks, and homes through a raw connection, then frees the
  /// controller's single WebSocket. Returns null when it is unreachable.
  Future<ControllerTestFixture?> prepareController() async {
    final fixture = ControllerTestFixture(controllerUrl);
    try {
      await fixture.setUp();
    } on SocketException {
      markTestSkipped('Controller unreachable');
      return null;
    }
    return fixture;
  }

  tearDown(() async {
    await run?.dispose();
    run = null;
    await Future<void>.delayed(_controllerSettle);

    // Leave the controller as the next test expects it: reset, unlocked,
    // homed, and idle.
    final fixture = ControllerTestFixture(controllerUrl);
    try {
      await fixture.setUp();
      await fixture.tearDown();
    } on SocketException {
      // Unreachable: the test was skipped for the same reason.
    }
    await Future<void>.delayed(_controllerSettle);
  });

  // A cached controller fact is refreshed whenever anything could have
  // changed it (§spec:derived-state). Each test records every value it
  // changes, restores it, and reads it back from the controller.
  group('cached controller facts', () {
    /// Connects the stack with fact refresh to a homed, idle controller,
    /// and waits until the controller is settled with its offsets fresh.
    /// Returns null when the controller is unreachable.
    Future<
      ({
        _LiveRun live,
        MachineConfigurationCubit configuration,
        FixtureTableCubit fixtures,
      })?
    >
    connectSettled() async {
      final fixture = await prepareController();
      if (fixture == null) return null;
      await fixture.disconnect();

      final live = run = _LiveRun(refreshFacts: true);
      final configuration = MachineConfigurationCubit(
        live.distributor,
        link: live.link,
      );
      final fixtures = FixtureTableCubit(
        live.distributor,
        live.repository,
        link: live.link,
      );
      addTearDown(configuration.close);
      addTearDown(fixtures.close);
      await live.connect();
      await _until(
        () => !live.stack.lifecycle.state.initializationOwed,
        _operationalTimeout,
        'the configuration to load',
      );
      final fresh = await live.stack.lifecycle.factRefresh.refreshOffsets();
      expect(fresh, isTrue, reason: 'the offsets answer arrives at rest');

      return (live: live, configuration: configuration, fixtures: fixtures);
    }

    String? settingOf(MachineConfigurationCubit configuration, int number) =>
        configuration.currentConfiguration?.settings[number]?.value;

    Future<void> console(_LiveRun live, String line) => live.repository
        .sendCommand(SystemCommand(line), origin: MessageOrigin.operator);

    test('a setting written at the console is read back, and a refused '
        "write leaves the controller's value", () async {
      final connected = await connectSettled();
      if (connected == null) return;
      final (:live, :configuration, fixtures: _) = connected;
      final original = settingOf(configuration, _harmlessSetting);
      if (original == null) {
        markTestSkipped('The controller reports no \$$_harmlessSetting');
        return;
      }
      final originalValue = double.parse(original);
      addTearDown(() async {
        // Restores the setting whatever the test reached.
        if (live.lifecycle.isOperational) {
          await console(live, '\$$_harmlessSetting=$original');
          await Future<void>.delayed(_controllerSettle);
        }
      });
      final changed = originalValue == _harmlessValue
          ? _harmlessAlternative
          : _harmlessValue;

      await console(live, '\$$_harmlessSetting=$changed');
      await _until(
        () =>
            double.tryParse(settingOf(configuration, _harmlessSetting) ?? '') ==
            changed,
        _answerTimeout,
        'the cache to read back \$$_harmlessSetting=$changed',
      );

      await console(live, '\$$_harmlessSetting=$_refusedValue');
      await Future<void>.delayed(_controllerSettle);
      expect(
        double.tryParse(settingOf(configuration, _harmlessSetting) ?? ''),
        changed,
        reason: 'a refused write leaves the value the controller holds',
      );

      await console(live, '\$$_harmlessSetting=$original');
      await _until(
        () =>
            double.tryParse(settingOf(configuration, _harmlessSetting) ?? '') ==
            originalValue,
        _answerTimeout,
        'the cache to read back the restored \$$_harmlessSetting',
      );
    });

    test('a status report mask changed at the console is rewritten and '
        'read back', () async {
      final connected = await connectSettled();
      if (connected == null) return;
      final (:live, :configuration, fixtures: _) = connected;
      expect(settingOf(configuration, _statusMaskSetting), '$_fullMask');

      await console(live, '\$$_statusMaskSetting=$_reducedMask');

      // The read-back shows the reduced mask, the initialization owes the
      // configuration and rewrites it, and the next read-back holds.
      await _until(
        () => live.stack.lifecycle.state.initializationOwed,
        _answerTimeout,
        'the configuration to be owed while the mask lacks fields',
      );
      await _until(
        () =>
            !live.stack.lifecycle.state.initializationOwed &&
            settingOf(configuration, _statusMaskSetting) == '$_fullMask',
        _answerTimeout,
        'the mask to be rewritten and read back',
      );
    });

    test('a soft reset owes the configuration until the mask is read, '
        'withholds jogging, and asks for the reset facts afresh', () async {
      final connected = await connectSettled();
      if (connected == null) return;
      final (:live, :configuration, :fixtures) = connected;
      var settingsAfterRestart = 0;
      final settings = live.distributor.configurationSettingUpdates.listen(
        (_) => settingsAfterRestart++,
      );
      addTearDown(settings.cancel);

      live.sendRealtime(_softReset);

      await _until(
        () => live.stack.lifecycle.state.initializationOwed,
        _answerTimeout,
        'the configuration to be owed after the restart',
      );
      expect(
        live.lifecycle.capabilities,
        isNot(contains(MachineCapability.canJog)),
      );
      await _until(
        () => !live.stack.lifecycle.state.initializationOwed,
        _operationalTimeout,
        'the configuration to load again',
      );
      expect(await live.stack.lifecycle.factRefresh.refreshOffsets(), isTrue);
      expect(
        settingsAfterRestart,
        1,
        reason: 'a restart reads the mask alone, not the settings dump',
      );
      expect(
        fixtures.state.homePositions[MachineDestinationKind.toolChange],
        isNotNull,
      );
    });
  });
}
