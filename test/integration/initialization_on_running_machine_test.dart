import 'dart:async';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart'
    show GrblMessageParser, GrblRealtimeReportParser;
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:rove_infrastructure/src/backends/session_message_parser.dart';
import 'package:rove_backend_grblhal/src/character_counting_streaming_service.dart';
import 'package:rove_backend_grblhal/src/grbl_origin_router.dart';
import 'package:rove_backend_grblhal/src/grblhal_alarm_error_metadata_repository.dart';
import 'package:rove_backend_grblhal/src/grblhal_backend_parser.dart';
import 'package:rove_backend_grblhal/src/grblhal_initialization_tasks.dart';
import 'package:rove_backend_grblhal/src/grblhal_initializer.dart';
import 'package:rove_backend_grblhal/src/grblhal_message_translator.dart';
import 'package:rove_backend_linuxcnc/src/linuxcnc_backend_parser.dart';
import 'package:rove_infrastructure/src/repositories/settings_repository_impl.dart';
import 'package:rove_infrastructure/src/repositories/user_tasks_repository_impl.dart';
import 'package:rove_backend_grblhal/src/grblhal_initialization.dart';

import '../utils/real_run_stack.dart';
import '../utils/test_backends.dart';
import '../utils/test_mocks.dart';

class _MockProtocolService extends Mock implements ProtocolService {}

const String _url = 'ws://controller.test';
const String _program = 'G1 X1 F100\nG1 X2\n';

/// grblHAL's status poll interval.
const int _pollIntervalMs = 8;

/// The controller's reply to a `$` line it will not process while it
/// moves.
const String _notIdleError = 'error:8';
const String _ok = 'ok';

/// The settings a resting controller reports: the three axis travels the
/// work envelope is built from.
const List<String> _settingsDump = [
  r'$130=300.000',
  r'$131=200.000',
  r'$132=100.000',
];

/// A resting controller's answer to the build info query.
const List<String> _buildInfo = [
  '[VER:1.1f.20240101:]',
  '[OPT:VNMSL,35,1024,3]',
];

/// The status report mask setting, the mask Rove requires, and the banner
/// the controller prints when it starts.
const int _statusMaskSetting = 10;
const int _statusMask = GrblHalInitialization.statusReportMask;
const String _banner = "GrblHAL 1.1f ['\$' or '\$HELP' for help]";

/// What a controller that is not moving reports of itself.
const String _idleReport = '<Idle|MPos:1.000,2.000,3.000|FS:0,0>';

/// The settings of a controller that reports no axis travels.
const List<String> _settingsWithoutTravels = [r'$0=10', r'$1=25'];

/// A grblHAL controller reduced to the behavior under test. It answers
/// every status request. While a cycle runs it refuses the settings dump
/// and a setting write with error 8, and still answers the queries that
/// need no idle machine, as grblHAL's `system.c` does.
class _ScriptedController {
  _ScriptedController(this._messages, {required this.moving});

  final StreamController<ControllerMessage> _messages;

  /// Whether the machine is making a move started before the app joined.
  bool moving;

  /// How long the controller takes to answer a `$` line.
  Duration answerDelay = Duration.zero;

  /// Whether the controller's settings hold no axis travels.
  bool omitsTravels = false;

  /// Whether the controller reports idle while it moves, as a report
  /// does that was written before the motion began.
  bool reportsOutOfDate = false;

  /// Whether the controller is in alarm. It answers the initialization
  /// queries in alarm, as grblHAL does, and leaves it on an unlock.
  bool alarmed = false;

  /// What the controller reports of itself now.
  String get _report => alarmed
      ? '<Alarm|MPos:1.000,2.000,3.000|FS:0,0>'
      : moving && !reportsOutOfDate
      ? '<Run|MPos:1.000,2.000,3.000|FS:60,0>'
      : _idleReport;

  /// Whether a `$` line is lost before the controller answers it.
  bool losesQueries = false;

  /// Every command the app handed over, in order.
  final List<MachineCommand> received = [];

  int count<T extends MachineCommand>() => received.whereType<T>().length;

  void receive(MachineCommand command) {
    received.add(command);
    final wire = commandTranslatorOf(
      ControllerBackend.grblHal,
    ).translate(command);
    switch (wire) {
      case BinaryWireCommand():
        if (command is StatusRequestCommand ||
            command is CompleteReportCommand) {
          _reply(_report);
        }
      case TextWireCommand(:final text) when text.startsWith(r'$'):
        if (command is UnlockCommand) {
          alarmed = false;
          _reply(_ok);
        } else if (losesQueries) {
          break;
        } else if (moving &&
            (command is SettingsRequestCommand ||
                command is SettingUpdateCommand ||
                command is FixtureOffsetsRequestCommand)) {
          _reply(_notIdleError);
        } else if (answerDelay > Duration.zero) {
          Timer(answerDelay, () => _answer(command));
        } else {
          _answer(command);
        }
      case TextWireCommand():
        _reply(_ok);
      case null:
        break;
    }
  }

  /// Answers a `$` line at rest.
  ///
  /// A real controller answers 125 status requests a second, so its
  /// reports arrive between the lines of a long answer.
  void _answer(MachineCommand command) {
    for (final line in switch (command) {
      SettingsRequestCommand() =>
        omitsTravels ? _settingsWithoutTravels : _settingsDump,
      BuildInfoRequestCommand() => _buildInfo,
      SettingQueryCommand(settingNumber: _statusMaskSetting) => [
        '\$$_statusMaskSetting=$_statusMask',
      ],
      _ => const <String>[],
    }) {
      _reply(line);
      _reply(_report);
    }
    _reply(_ok);
  }

  /// The controller restarts and prints its start-up banner.
  void restart() => _reply(_banner);

  /// A reply crosses the link, so it arrives after the send returns.
  void _reply(String raw) =>
      scheduleMicrotask(() => _messages.add(MessageTranslator.fromRaw(raw)));
}

/// @spec §spec:system-lifecycle — a connection to a machine that is
/// already moving is operational on its status reports, and the
/// initialization queries the controller refuses are owed until it comes
/// to rest.
///
/// The lifecycle cubit, the machine-state cubit and its watchdog, the
/// execution bloc, the initialization service, the grblHAL initializer,
/// the status poller, the settings repository, the configuration cubit,
/// the parser, the distributor, and the task repository are the real
/// components. The controller and the connection are scripted.
void main() {
  setUpAll(ScriptedRun.registerFallbacks);

  /// Connects the stack to a controller the handshake saw [moving], and
  /// runs [body] under fake time.
  void join(
    void Function(
      FakeAsync async,
      _ScriptedController controller,
      RealRunStack stack,
      MachineConfigurationCubit configuration,
    )
    body, {
    required bool moving,
    bool alarmed = false,
    Duration answerDelay = Duration.zero,
    bool omitsTravels = false,
    bool losesQueries = false,
  }) {
    fakeAsync((async) {
      final epoch = DateTime(2026);
      final messages = StreamController<ControllerMessage>.broadcast(
        sync: true,
      );
      final controller = _ScriptedController(messages, moving: moving)
        ..alarmed = alarmed
        ..answerDelay = answerDelay
        ..omitsTravels = omitsTravels
        ..losesQueries = losesQueries;

      final connection = MockConnectionBloc();
      final connectionStates = StreamController<CncConnectionState>.broadcast(
        sync: true,
      );
      when(() => connection.stream).thenAnswer((_) => connectionStates.stream);
      when(() => connection.state).thenReturn(const CncDisconnected());

      final communication = MockCommunicationRepository();
      when(
        () => communication.messageStream,
      ).thenAnswer((_) => messages.stream);
      when(
        () => communication.sendCommand(any(), origin: any(named: 'origin')),
      ).thenAnswer((invocation) async {
        controller.receive(
          invocation.positionalArguments.first as MachineCommand,
        );
        return true;
      });
      when(communication.isConnected).thenAnswer((_) async => true);
      when(communication.getConnectionUrl).thenAnswer((_) async => _url);
      when(
        communication.getConnectionBackend,
      ).thenAnswer((_) async => ControllerBackend.grblHal);
      when(() => communication.controllerStartCount).thenReturn(0);
      when(
        communication.getConnectionStateStream,
      ).thenAnswer((_) => connectionStates.stream);

      final alarmMetadata = GrblHalAlarmErrorMetadataRepository(
        communication,
        link: connection,
      );
      final messageParser = GrblMessageParser(GrblRealtimeReportParser());
      final monitoring = PerformanceMonitoringBloc(link: connection);
      final distributor = MachineMessageDistributor(
        SessionMessageParser(
          backendSessions(
            link: () => connection,
            grblHalParser: GrblHalBackendParser(
              messageParser,
              alarmMetadata,
              link: connection,
              pendantMode: () => null,
            ),
          ),
        ),
        communication,
        monitoring,
      );
      final protocol = _MockProtocolService();
      when(() => protocol.defaultPollingIntervalMs).thenReturn(_pollIntervalMs);
      final poller = MachineStatusService(
        communicationRepository: communication,
        protocolService: protocol,
        pinnedHalNamesProvider: PinnedHalNamesProvider(),
        performance: monitoring,
      );
      final tasks = UserTasksRepositoryImpl();
      final initialization =
          MachineInitializationService(connectionStates.stream, [
            GrblHalInitializer(
              userTasksRepository: tasks,
              communicationRepository: communication,
              settingsRepository: SettingsRepositoryImpl(
                communication,
                distributor,
                link: connection,
              ),
              alarmErrorRepository: alarmMetadata,
              messageParser: messageParser,
            ),
          ], poller);
      final performance = MockMachinePerformanceCubit();
      when(() => performance.stream).thenAnswer((_) => const Stream.empty());
      when(
        () => performance.state,
      ).thenReturn(const MachinePerformanceInitial());
      final configuration = MachineConfigurationCubit(
        distributor,
        link: connection,
      );
      final lineRecord = GrblOriginRouter(
        openLinkGeneration: () => connection.openLinkGeneration,
      );
      final stack = RealRunStack(
        connection: connection,
        distributor: distributor,
        initialization: initialization,
        communication: communication,
        streamingFactory: CharacterCountingStreamingServiceFactory(
          communicationRepository: communication,
          lineRecord: lineRecord,
        ),
        motionRecord: lineRecord,
        bufferStatus: distributor.bufferStatusUpdates,
        performance: performance,
        file: GCodeFile(filename: 'job.ngc', content: _program),
        tasks: tasks,
        clock: () => async.getClock(epoch).now(),
      );
      // The reporter of the machine-state alarm task, as production
      // wires it.
      final profiles = MockProfileManagementBloc();
      when(() => profiles.stream).thenAnswer((_) => const Stream.empty());
      when(() => profiles.state).thenReturn(const ProfileManagementEmpty());
      final fixtureTable = FixtureTableCubit(
        distributor,
        communication,
        link: connection,
      );
      final factCache = ControllerFactCache(
        link: connection,
        distributor: distributor,
        systemLifecycleCubit: stack.lifecycle,
        communication: communication,
      );
      final setupTasks = MachineSetupTaskReporter(
        factCache: factCache,
        userTasksRepository: tasks,
        systemLifecycleCubit: stack.lifecycle,
        configurationCubit: configuration,
        profileManagementBloc: profiles,
        fixtureTableCubit: fixtureTable,
      );
      stack.lifecycle.startInitServiceLifecycle();

      final connected = CncConnected(
        url: _url,
        machineStatus: alarmed
            ? MachineStatus.alarm
            : moving
            ? MachineStatus.running
            : MachineStatus.idle,
        backend: ControllerBackend.grblHal,
      );
      when(() => connection.state).thenReturn(connected);
      connectionStates.add(connected);
      async.flushMicrotasks();

      try {
        body(async, controller, stack, configuration);
      } finally {
        setupTasks.dispose();
        factCache.dispose();
        unawaited(fixtureTable.close());
        stack.lifecycle.stopInitServiceLifecycle();
        initialization.dispose();
        poller.dispose();
        unawaited(stack.dispose());
        unawaited(configuration.close());
        unawaited(connectionStates.close());
        unawaited(messages.close());
        async.flushMicrotasks();
      }
    });
  }

  void joinMovingMachine(
    void Function(
      FakeAsync async,
      _ScriptedController controller,
      RealRunStack stack,
      MachineConfigurationCubit configuration,
    )
    body,
  ) => join(body, moving: true);

  /// Long enough for one poll to go out and its report to be handled.
  const onePoll = Duration(milliseconds: _pollIntervalMs * 2);

  /// Long enough for the queries to be answered and the completion to
  /// reach the lifecycle.
  const settle = Duration(milliseconds: 200);

  void elapse(FakeAsync async, Duration duration) {
    async.elapse(duration);
    async.flushMicrotasks();
  }

  test('is operational on the first status report, with the machine shown '
      'moving', () {
    joinMovingMachine((async, controller, stack, configuration) {
      elapse(async, onePoll);

      final lifecycle = stack.lifecycle.state.lifecycle;
      expect(lifecycle.phase, SystemPhase.operational);
      expect(lifecycle.activityState, isA<ActivityExecuting>());
    });
  });

  test('polls for status while the queries are refused, and shows no stale '
      'transport', () {
    joinMovingMachine((async, controller, stack, configuration) {
      elapse(async, onePoll);
      final pollsAtJoin = controller.count<StatusRequestCommand>();

      // Long enough for the watchdog to wake and signal a silent link.
      elapse(async, stack.watchdog.stalenessThreshold * 4);

      expect(
        controller.count<StatusRequestCommand>(),
        greaterThan(pollsAtJoin),
      );
      expect(stack.watchdog.staleSignalled, isFalse);
      expect(stack.hasTask(UserTaskIds.transportStale), isFalse);
    });
  });

  test('holds the initialization queries back and says why in one task', () {
    joinMovingMachine((async, controller, stack, configuration) {
      elapse(async, const Duration(seconds: 5));

      expect(controller.count<SettingsRequestCommand>(), 0);
      expect(stack.lifecycle.state.initializationOwed, isTrue);
      expect(configuration.state, isA<MachineConfigurationInitial>());
      expect(
        stack.tasks
            .getCurrentUserTasks()
            .where(
              (task) => task.source == UserTaskSource.machineInitialization,
            )
            .map((task) => task.id),
        [GrblHalInitializationTaskIds.machineInitializationMoving],
      );
    });
  });

  test('refuses a program start while the configuration is owed', () {
    joinMovingMachine((async, controller, stack, configuration) {
      elapse(async, onePoll);

      stack.bloc.add(const ProgramExecutionStartRequested());
      elapse(async, onePoll);

      expect(stack.bloc.state, isA<ProgramExecutionInitial>());
      expect(controller.received.whereType<SystemCommand>(), isEmpty);
      // The machine is running, which is the first thing in the way.
      expect(
        stack.hasTask(UserTaskIds.programExecutionConfigurationOwed),
        isFalse,
      );
    });
  });

  test('refuses a start on a machine at rest whose settings have not '
      'arrived', () {
    joinMovingMachine((async, controller, stack, configuration) {
      elapse(async, onePoll);
      controller
        ..moving = false
        ..losesQueries = true;
      elapse(async, settle);
      expect(
        stack.lifecycle.state.lifecycle.activityState,
        isA<ActivityIdle>(),
      );
      expect(stack.lifecycle.state.initializationOwed, isTrue);

      stack.bloc.add(const ProgramExecutionStartRequested());
      async.flushMicrotasks();

      expect(stack.bloc.state, isA<ProgramExecutionInitial>());
      // The machine is ready, so the task names the settings.
      expect(
        stack.hasTask(UserTaskIds.programExecutionConfigurationOwed),
        isTrue,
      );
    });
  });

  test('runs the queries when the machine comes to rest, with no '
      'reconnect', () {
    joinMovingMachine((async, controller, stack, configuration) {
      elapse(async, onePoll);
      final offsetRequestsWhileMoving = controller
          .count<FixtureOffsetsRequestCommand>();

      controller.moving = false;
      elapse(async, settle);

      expect(controller.count<SettingsRequestCommand>(), 1);
      expect(stack.lifecycle.state.initializationOwed, isFalse);
      expect(stack.lifecycle.state.initializationCommandGated, isFalse);
      expect(configuration.state, isA<MachineConfigurationUpdated>());
      expect(configuration.currentConfiguration?.xMaxTravel, 300.0);
      expect(
        stack.hasTask(GrblHalInitializationTaskIds.machineInitializationMoving),
        isFalse,
      );
      // The offsets are asked for once, when the controller can answer:
      // asked while it moved, the query would have drawn an error.
      expect(offsetRequestsWhileMoving, 0);
      expect(controller.count<FixtureOffsetsRequestCommand>(), 1);
      expect(controller.count<ParserStateRequestCommand>(), 1);
    });
  });

  test('allows a program start once the queries have run', () {
    joinMovingMachine((async, controller, stack, configuration) {
      elapse(async, onePoll);
      controller.moving = false;
      elapse(async, settle);

      stack.bloc.add(const ProgramExecutionStartRequested());
      elapse(async, onePoll);

      expect(stack.bloc.state, isNot(isA<ProgramExecutionInitial>()));
      expect(
        controller.received.whereType<SystemCommand>().map((c) => c.command),
        contains('N1 G1 X1 F100'),
      );
    });
  });

  test('does not send the queries again when the machine moves off and '
      'comes back to rest while they are in flight', () {
    join(moving: false, answerDelay: const Duration(seconds: 1), (
      async,
      controller,
      stack,
      configuration,
    ) {
      elapse(async, onePoll);
      expect(controller.count<SettingsRequestCommand>(), 1);

      // A jog, a stop, another jog: the status flickers while the answers
      // are on their way.
      for (var flicker = 0; flicker < 3; flicker++) {
        controller.moving = true;
        elapse(async, onePoll);
        controller.moving = false;
        elapse(async, onePoll);
      }
      elapse(async, const Duration(seconds: 1));

      expect(controller.count<SettingsRequestCommand>(), 1);
      expect(controller.count<SettingUpdateCommand>(), 1);
      expect(stack.lifecycle.state.initializationOwed, isFalse);
    });
  });

  test('sends the queries again after the controller refused them on an '
      'out-of-date status', () {
    join(moving: true, (async, controller, stack, configuration) {
      // The machine starts a cycle as the app asks: its last report said
      // idle, and it refuses the settings query.
      controller.reportsOutOfDate = true;
      elapse(async, onePoll);
      controller.reportsOutOfDate = false;
      final sentOnOutOfDateStatus = controller.count<SettingsRequestCommand>();
      expect(sentOnOutOfDateStatus, greaterThan(0));
      expect(stack.lifecycle.state.initializationOwed, isTrue);

      elapse(async, const Duration(seconds: 2));
      expect(controller.count<SettingsRequestCommand>(), sentOnOutOfDateStatus);

      controller.moving = false;
      elapse(async, settle);

      expect(
        controller.count<SettingsRequestCommand>(),
        sentOnOutOfDateStatus + 1,
      );
      expect(stack.lifecycle.state.initializationOwed, isFalse);
      expect(configuration.currentConfiguration?.xMaxTravel, 300.0);
    });
  });

  test('sends unanswered queries again at the answer timeout, and the '
      'settings load with no reconnect', () {
    const answerTimeout = Duration(seconds: 15);
    join(moving: false, losesQueries: true, (
      async,
      controller,
      stack,
      configuration,
    ) {
      elapse(async, onePoll);
      expect(controller.count<SettingsRequestCommand>(), 1);

      elapse(async, answerTimeout);
      expect(controller.count<SettingsRequestCommand>(), 2);
      expect(
        stack.hasTask(
          GrblHalInitializationTaskIds.machineInitializationTimeout,
        ),
        isTrue,
      );
      expect(stack.lifecycle.state.initializationOwed, isTrue);

      controller.losesQueries = false;
      elapse(async, answerTimeout);

      expect(controller.count<SettingsRequestCommand>(), 3);
      expect(stack.lifecycle.state.initializationOwed, isFalse);
      expect(
        stack.hasTask(
          GrblHalInitializationTaskIds.machineInitializationTimeout,
        ),
        isFalse,
      );
    });
  });

  group('an idle controller', () {
    bool canRunProgram(RealRunStack stack) => stack
        .lifecycle
        .state
        .lifecycle
        .capabilities
        .contains(MachineCapability.canRunProgram);

    /// A slow controller, so the wait for its answers can be observed.
    const answerDelay = Duration(milliseconds: 300);

    test('withholds the capability to run a program until the queries are '
        'answered, and grants it with the answer', () {
      join(moving: false, answerDelay: answerDelay, (
        async,
        controller,
        stack,
        configuration,
      ) {
        elapse(async, onePoll);
        expect(stack.lifecycle.state.lifecycle.phase, SystemPhase.operational);
        expect(stack.lifecycle.state.initializationOwed, isTrue);
        expect(canRunProgram(stack), isFalse);

        // The answers arrive. Nothing else prompts the lifecycle: no
        // further wait is given for a timer to notice them.
        elapse(async, answerDelay);

        expect(stack.lifecycle.state.initializationOwed, isFalse);
        expect(canRunProgram(stack), isTrue);
        expect(configuration.currentConfiguration?.xMaxTravel, 300.0);
      });
    });

    test('a start requested as soon as the capability shows is accepted', () {
      join(moving: false, answerDelay: answerDelay, (
        async,
        controller,
        stack,
        configuration,
      ) {
        // What an operator, or a test, waiting on the start control does.
        var waited = Duration.zero;
        while (!canRunProgram(stack)) {
          elapse(async, onePoll);
          waited += onePoll;
          expect(waited, lessThan(const Duration(seconds: 2)));
        }

        stack.bloc.add(const ProgramExecutionStartRequested());
        elapse(async, onePoll);

        expect(stack.bloc.state, isNot(isA<ProgramExecutionInitial>()));
        expect(
          stack.hasTask(UserTaskIds.programExecutionConfigurationOwed),
          isFalse,
        );
      });
    });

    test('completes while status reports arrive between the lines of the '
        'answers', () {
      join(moving: false, (async, controller, stack, configuration) {
        elapse(async, settle);

        expect(controller.count<SettingsRequestCommand>(), 1);
        expect(stack.lifecycle.state.initializationOwed, isFalse);
        expect(configuration.state, isA<MachineConfigurationUpdated>());
      });
    });

    // grblHAL loads its settings once, at power-up, so a soft reset
    // leaves them as they were. It does reset the modal state, the tool,
    // and possibly G92 (§spec:derived-state).
    test('a restart after the settings loaded reads the mask alone, '
        'withholds a run until it is read, and asks again for the offsets '
        'and the modal state', () {
      join(moving: false, answerDelay: answerDelay, (
        async,
        controller,
        stack,
        configuration,
      ) {
        elapse(async, answerDelay * 2 + settle);
        expect(canRunProgram(stack), isTrue);
        final offsetQueries = controller.count<FixtureOffsetsRequestCommand>();
        final parserQueries = controller.count<ParserStateRequestCommand>();

        controller.restart();
        elapse(async, onePoll);

        expect(stack.lifecycle.state.initializationOwed, isTrue);
        expect(canRunProgram(stack), isFalse);

        elapse(async, answerDelay * 2 + settle);

        expect(stack.lifecycle.state.initializationOwed, isFalse);
        expect(canRunProgram(stack), isTrue);
        expect(controller.count<SettingsRequestCommand>(), 1);
        expect(controller.count<SettingUpdateCommand>(), 1);
        expect(controller.count<SettingQueryCommand>(), 1);
        expect(
          controller.count<FixtureOffsetsRequestCommand>(),
          offsetQueries + 1,
        );
        expect(
          controller.count<ParserStateRequestCommand>(),
          parserQueries + 1,
        );
      });
    });

    test('a controller that answers the queries without the travel '
        'settings still completes', () {
      join(moving: false, omitsTravels: true, (
        async,
        controller,
        stack,
        configuration,
      ) {
        elapse(async, settle);

        expect(configuration.currentConfiguration?.xMaxTravel, isNull);
        expect(stack.lifecycle.state.initializationOwed, isFalse);
        expect(canRunProgram(stack), isTrue);
      });
    });
  });

  group('a controller in alarm', () {
    bool can(RealRunStack stack, MachineCapability capability) =>
        stack.lifecycle.state.lifecycle.capabilities.contains(capability);

    test('loads its settings at connect, and the alarm task is the one task '
        'that holds', () {
      join(moving: false, alarmed: true, (
        async,
        controller,
        stack,
        configuration,
      ) {
        elapse(async, settle);

        expect(controller.count<SettingsRequestCommand>(), 1);
        expect(stack.lifecycle.state.initializationOwed, isFalse);
        expect(configuration.currentConfiguration?.xMaxTravel, 300.0);
        expect(stack.hasTask(UserTaskIds.stateMachineAlarm), isTrue);
        expect(
          stack.tasks.getCurrentUserTasks().where(
            (task) => task.source == UserTaskSource.machineInitialization,
          ),
          isEmpty,
        );
      });
    });

    test('keeps jogging and running a program refused', () {
      join(moving: false, alarmed: true, (
        async,
        controller,
        stack,
        configuration,
      ) {
        elapse(async, settle);

        expect(can(stack, MachineCapability.canJog), isFalse);
        expect(can(stack, MachineCapability.canRunProgram), isFalse);
        expect(stack.lifecycle.state.withheldCapabilities, isEmpty);
        expect(
          stack.lifecycle.state.lifecycle.modeClassification,
          ModeClassification.restricted,
        );

        stack.bloc.add(const ProgramExecutionStartRequested());
        elapse(async, onePoll);

        expect(stack.bloc.state, isA<ProgramExecutionInitial>());
        expect(stack.hasTask(UserTaskIds.programExecutionAlarmGated), isTrue);
        expect(
          stack.hasTask(UserTaskIds.programExecutionConfigurationOwed),
          isFalse,
        );
      });
    });

    test('sends nothing again after an unlock', () {
      join(moving: false, alarmed: true, (
        async,
        controller,
        stack,
        configuration,
      ) {
        elapse(async, settle);
        final settings = controller.count<SettingsRequestCommand>();
        final offsets = controller.count<FixtureOffsetsRequestCommand>();
        final modal = controller.count<ParserStateRequestCommand>();
        final settingWrites = controller.count<SettingUpdateCommand>();
        expect(offsets, 1);

        // The operator unlocks: the command reaches the controller.
        controller.receive(const UnlockCommand());
        elapse(async, settle);

        expect(stack.hasTask(UserTaskIds.stateMachineAlarm), isFalse);
        expect(can(stack, MachineCapability.canJog), isTrue);
        expect(controller.count<SettingsRequestCommand>(), settings);
        expect(controller.count<FixtureOffsetsRequestCommand>(), offsets);
        expect(controller.count<ParserStateRequestCommand>(), modal);
        expect(controller.count<SettingUpdateCommand>(), settingWrites);
      });
    });
  });
}
