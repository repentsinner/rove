import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart' show Point;
import 'package:grblhal_protocol/grblhal_protocol.dart' as grblhal;
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_backend_grblhal/src/grblhal_initialization.dart';
import 'package:rove_backend_grblhal/src/grblhal_initialization_tasks.dart';
import 'package:rove_infrastructure/src/repositories/user_tasks_repository_impl.dart';

import '../utils/test_mocks.dart';

class _MockSettingsRepository extends Mock implements SettingsRepository {}

class _MockAlarmErrorRepository extends Mock
    implements AlarmErrorMetadataRepository {}

class _MockParser extends Mock implements grblhal.GrblMessageParser {}

const _connected = CncConnected(
  url: 'ws://test',
  machineStatus: MachineStatus.idle,
  backend: ControllerBackend.grblHal,
);

const _idle = StatusUpdate(
  status: MachineStatus.idle,
  safetyState: SafetyOk(),
  activityState: ActivityIdle(),
);

const _running = StatusUpdate(
  status: MachineStatus.running,
  safetyState: SafetyOk(),
  activityState: ActivityExecuting(context: ExecutionContext.program),
);

const _jogging = StatusUpdate(
  status: MachineStatus.jogging,
  safetyState: SafetyOk(),
  activityState: ActivityJogging(),
);

StatusUpdate _alarm(int code) => StatusUpdate(
  status: MachineStatus.alarm,
  safetyState: SafetyAlarm(code: code),
  activityState: const ActivityIdle(),
);

final _zero = Point.xyz(0.0, 0.0, 0.0);
final _somewhere = Point.xyz(5.0, 0.0, -20.0);

/// A profile whose tool setter is enabled, at [position] when given.
MachineProfile _profileWithToolSetter({Point? position}) => MachineProfile(
  id: 'profile',
  name: 'Test',
  controllerAddress: 'ws://test',
  wellKnownDestinations: {
    for (final kind in WellKnownDestinationKind.values)
      kind: WellKnownDestination.withDefaults(kind),
    WellKnownDestinationKind.toolSetter: WellKnownDestination(
      kind: WellKnownDestinationKind.toolSetter,
      label: 'Tool Setter',
      enabled: true,
      coordinates: position,
    ),
  },
);

/// The machine and setup tasks are condition tasks (§spec:derived-state):
/// each is present exactly while its condition holds, and each source has
/// one reporter. The task repository, the machine state, configuration,
/// fixture table and lifecycle cubits, the setup task reporter, and the
/// grblHAL initialization are the real components. The message
/// distributor, the connection, and the profile bloc are stand-ins that
/// carry real values.
void main() {
  late MockMachineMessageDistributor distributor;
  late StreamController<StatusUpdate> statuses;
  late StreamController<ConfigurationUpdate> configurations;
  late StreamController<ConfigurationSettingUpdate> settings;
  late StreamController<FixtureOffsetUpdate> fixtureOffsets;
  late StreamController<TloOffsetUpdate> toolLengthOffsets;
  late StreamController<CodesUpdate> codes;
  late StreamController<ToolUpdate> tools;
  late StreamController<FirmwareWelcomeUpdate> welcomes;
  late MockConnectionBloc connection;
  late StreamController<CncConnectionState> connectionStates;
  late MockMachineInitializationService initService;
  late MockProfileManagementBloc profileBloc;
  late StreamController<ProfileManagementState> profileStates;
  late UserTasksRepositoryImpl tasks;
  late MachineStateCubit machineState;
  late MachineConfigurationCubit configuration;
  late SystemLifecycleCubit lifecycle;
  late FixtureTableCubit fixtureTable;
  late MachineSetupTaskReporter reporter;
  late ControllerFactCache factCache;

  setUpAll(() => registerFallbackValue(const StatusRequestCommand()));

  setUp(() {
    distributor = MockMachineMessageDistributor();
    statuses = StreamController.broadcast(sync: true);
    configurations = StreamController.broadcast(sync: true);
    settings = StreamController.broadcast(sync: true);
    fixtureOffsets = StreamController.broadcast(sync: true);
    toolLengthOffsets = StreamController.broadcast(sync: true);
    codes = StreamController.broadcast(sync: true);
    tools = StreamController.broadcast(sync: true);
    welcomes = StreamController.broadcast(sync: true);
    when(() => distributor.statusUpdates).thenAnswer((_) => statuses.stream);
    when(
      () => distributor.configurationUpdates,
    ).thenAnswer((_) => configurations.stream);
    when(
      () => distributor.configurationSettingUpdates,
    ).thenAnswer((_) => settings.stream);
    when(
      () => distributor.fixtureOffsetUpdates,
    ).thenAnswer((_) => fixtureOffsets.stream);
    when(
      () => distributor.tloOffsetUpdates,
    ).thenAnswer((_) => toolLengthOffsets.stream);
    when(() => distributor.codesUpdates).thenAnswer((_) => codes.stream);
    when(() => distributor.toolUpdates).thenAnswer((_) => tools.stream);
    when(
      () => distributor.machineUnitsUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.factsStaleUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.firmwareWelcomeUpdates,
    ).thenAnswer((_) => welcomes.stream);

    connection = MockConnectionBloc();
    connectionStates = StreamController.broadcast(sync: true);
    when(() => connection.stream).thenAnswer((_) => connectionStates.stream);
    when(() => connection.state).thenReturn(const CncDisconnected());

    initService = MockMachineInitializationService();
    when(() => initService.isInitializationComplete).thenReturn(true);
    when(() => initService.isCommandGated).thenReturn(false);

    profileBloc = MockProfileManagementBloc();
    profileStates = StreamController.broadcast(sync: true);
    when(() => profileBloc.stream).thenAnswer((_) => profileStates.stream);
    when(() => profileBloc.state).thenReturn(const ProfileManagementEmpty());

    tasks = UserTasksRepositoryImpl();
    machineState = MachineStateCubit(
      distributor,
      link: connection,
      watchdog: stillWatchdog(connection),
    );
    fixtureTable = FixtureTableCubit(
      distributor,
      MockCommunicationRepository(),
      link: connection,
    );
    configuration = MachineConfigurationCubit(distributor, link: connection);
    lifecycle = SystemLifecycleCubit(
      connectionBloc: connection,
      machineStateCubit: machineState,
      machineInitializationService: initService,
      userTasksRepository: tasks,
      configurationCubit: configuration,
    )..startInitServiceLifecycle();
    factCache = ControllerFactCache(
      link: connection,
      distributor: distributor,
      systemLifecycleCubit: lifecycle,
      communication: MockCommunicationRepository(),
    );
    reporter = MachineSetupTaskReporter(
      factCache: factCache,
      userTasksRepository: tasks,
      systemLifecycleCubit: lifecycle,
      configurationCubit: configuration,
      profileManagementBloc: profileBloc,
      fixtureTableCubit: fixtureTable,
    );
  });

  tearDown(() async {
    reporter.dispose();
    factCache.dispose();
    await lifecycle.close();
    await fixtureTable.close();
    await configuration.close();
    await machineState.close();
    await connectionStates.close();
    await profileStates.close();
    await tools.close();
    await welcomes.close();
    tasks.dispose();
  });

  Set<String> taskIds() =>
      tasks.getCurrentUserTasks().map((task) => task.id).toSet();

  UserTask taskWithId(String id) =>
      tasks.getCurrentUserTasks().singleWhere((task) => task.id == id);

  Future<void> setConnection(CncConnectionState state) async {
    when(() => connection.state).thenReturn(state);
    connectionStates.add(state);
    await pumpEventQueue();
  }

  /// The listener the lifecycle hands the initialization service.
  void Function() captureProgress() =>
      verify(() => initService.onProgress = captureAny()).captured.last
          as void Function();

  Future<void> connect() async {
    await setConnection(_connected);
    expect(lifecycle.state.lifecycle.phase, SystemPhase.operational);
  }

  Future<void> disconnect() => setConnection(const CncDisconnected());

  Future<void> report(StatusUpdate status) async {
    statuses.add(status);
    await pumpEventQueue();
  }

  Future<void> setToolChangeSetting(int value) async {
    settings.add(
      ConfigurationSettingUpdate(settingNumber: 341, value: '$value'),
    );
    await pumpEventQueue();
  }

  Future<void> setProfile(MachineProfile profile) async {
    final state = ProfileManagementLoaded(
      profiles: [profile],
      activeProfile: profile,
    );
    when(() => profileBloc.state).thenReturn(state);
    profileStates.add(state);
    await pumpEventQueue();
  }

  Future<void> reportOffset(int gCodeNumber, Point offset) async {
    fixtureOffsets.add(
      FixtureOffsetUpdate(gCodeNumber: gCodeNumber, offset: offset),
    );
    await pumpEventQueue();
  }

  Future<void> reportToolLengthOffset(double offset) async {
    toolLengthOffsets.add(TloOffsetUpdate(offset: offset));
    await pumpEventQueue();
  }

  Future<void> reportToolNumber(int toolNumber) async {
    codes.add(
      CodesUpdate(activeCodes: ActiveCodes(gCodes: ['G0', 'T$toolNumber'])),
    );
    await pumpEventQueue();
  }

  /// Starts a real grblHAL initialization on the task repository, on a
  /// controller the connection saw in [initialStatus].
  GrblHalInitialization startGatedInitialization(MachineStatus initialStatus) {
    final communication = MockCommunicationRepository();
    when(() => communication.sendCommand(any())).thenAnswer((_) async => true);
    when(
      () => communication.messageStream,
    ).thenAnswer((_) => const Stream.empty());
    const answered = Result<void, String>.success(null);
    final settingsRepository = _MockSettingsRepository();
    when(settingsRepository.requestMetadata).thenAnswer((_) async => answered);
    when(settingsRepository.requestGroups).thenAnswer((_) async => answered);
    final alarmRepository = _MockAlarmErrorRepository();
    when(
      alarmRepository.requestAlarmMetadata,
    ).thenAnswer((_) async => answered);
    when(
      alarmRepository.requestErrorMetadata,
    ).thenAnswer((_) async => answered);
    final initialization = GrblHalInitialization(
      tasks,
      communication,
      settingsRepository,
      alarmRepository,
      _MockParser(),
    )..startInitializationProcess(initialStatus: initialStatus);
    addTearDown(initialization.dispose);
    return initialization;
  }

  group('alarm task', () {
    test('is present while an operational machine is in alarm', () async {
      await connect();

      await report(_alarm(9));
      expect(taskIds(), contains(UserTaskIds.stateMachineAlarm));

      await report(_idle);
      expect(taskIds(), isNot(contains(UserTaskIds.stateMachineAlarm)));
    });

    test('follows the alarm code the controller reports', () async {
      await connect();
      await report(_alarm(1));

      await report(_alarm(9));

      final task = taskWithId(UserTaskIds.stateMachineAlarm);
      expect(task.payload, const AlarmPayload(alarmCode: 9));
    });

    test('is absent for an e-stop', () async {
      await connect();

      await report(
        const StatusUpdate(
          status: MachineStatus.alarm,
          safetyState: SafetyEStop(recovery: EStopRecovery.reset),
          activityState: ActivityIdle(),
        ),
      );

      expect(taskIds(), isNot(contains(UserTaskIds.stateMachineAlarm)));
    });

    test('leaves when the link closes', () async {
      await connect();
      await report(_alarm(9));

      await disconnect();

      expect(taskIds(), isNot(contains(UserTaskIds.stateMachineAlarm)));
    });

    test('survives a grblHAL initialization starting', () async {
      await connect();
      await report(_alarm(9));

      startGatedInitialization(MachineStatus.alarm);

      expect(taskIds(), contains(UserTaskIds.stateMachineAlarm));
    });

    test('an alarm at connect shows one alarm task, the machine '
        'state\'s, while the settings load', () async {
      when(() => initService.isInitializationComplete).thenReturn(false);
      startGatedInitialization(MachineStatus.alarm);
      await setConnection(_connected);

      await report(_alarm(9));
      expect(lifecycle.state.lifecycle.phase, SystemPhase.operational);

      expect(taskIds(), contains(UserTaskIds.stateMachineAlarm));
      expect(
        tasks.getCurrentUserTasks().where(
          (task) => task.source == UserTaskSource.machineInitialization,
        ),
        isEmpty,
      );
    });

    test('is present for an alarm during an ungated initialization', () async {
      when(() => initService.isInitializationComplete).thenReturn(false);
      await setConnection(_connected);
      expect(lifecycle.state.lifecycle.phase, SystemPhase.initializing);

      await report(_alarm(9));
      expect(taskIds(), contains(UserTaskIds.stateMachineAlarm));

      when(() => initService.isInitializationComplete).thenReturn(true);
      (verify(() => initService.onProgress = captureAny()).captured.last
              as void Function())
          .call();
      await pumpEventQueue();

      expect(lifecycle.state.lifecycle.phase, SystemPhase.operational);
      expect(taskIds(), contains(UserTaskIds.stateMachineAlarm));
    });

    test('is not rewritten while the alarm stands', () async {
      await connect();
      await report(_alarm(9));
      var notifications = 0;
      final subscription = tasks.getUserTasksStream().skip(1).listen((_) {
        notifications++;
      });
      addTearDown(subscription.cancel);
      await pumpEventQueue();

      await report(
        const StatusUpdate(
          status: MachineStatus.alarm,
          safetyState: SafetyAlarm(code: 9),
          activityState: ActivityHoming(),
        ),
      );

      expect(notifications, 0);
    });
  });

  group('controller mode tasks', () {
    const pendant = StatusUpdate(
      status: MachineStatus.idle,
      safetyState: SafetyOk(),
      activityState: ActivityIdle(),
      mpgMode: true,
    );
    const noPendant = StatusUpdate(
      status: MachineStatus.idle,
      safetyState: SafetyOk(),
      activityState: ActivityIdle(),
      mpgMode: false,
    );

    Future<void> setReportInches(int value) async {
      settings.add(
        ConfigurationSettingUpdate(settingNumber: 13, value: '$value'),
      );
      await pumpEventQueue();
    }

    test(
      'the pendant task is present while a pendant holds the input',
      () async {
        await connect();
        await report(pendant);
        expect(taskIds(), contains(UserTaskIds.machineStatePendantMode));

        await report(noPendant);
        expect(taskIds(), isNot(contains(UserTaskIds.machineStatePendantMode)));
      },
    );

    test('the pendant task leaves when the link closes', () async {
      await connect();
      await report(pendant);
      await disconnect();

      expect(taskIds(), isNot(contains(UserTaskIds.machineStatePendantMode)));
    });

    // One copy of `$13`: the configuration. The lifecycle withholds jog
    // and run at the next report after the setting changes
    // (§spec:machine-state-abstraction).
    test('jog and run follow the configuration\'s inch setting', () async {
      const jogReady = StatusUpdate(
        status: MachineStatus.idle,
        safetyState: SafetyOk(),
        activityState: ActivityIdle(),
        capabilities: {
          MachineCapability.canJog,
          MachineCapability.canRunProgram,
          MachineCapability.canMdi,
        },
      );
      Set<MachineCapability> capabilities() =>
          switch (lifecycle.state.lifecycle) {
            SystemLifecycleOperational(:final capabilities) => capabilities,
            _ => const {},
          };
      await connect();
      await report(jogReady);
      expect(capabilities(), contains(MachineCapability.canJog));

      await setReportInches(1);
      await report(jogReady);
      expect(capabilities(), isNot(contains(MachineCapability.canJog)));
      expect(capabilities(), isNot(contains(MachineCapability.canRunProgram)));
      expect(capabilities(), contains(MachineCapability.canMdi));

      await setReportInches(0);
      await report(jogReady);
      expect(capabilities(), contains(MachineCapability.canJog));
    });

    test('the inch report task follows the setting', () async {
      await connect();
      await setReportInches(1);
      expect(taskIds(), contains(UserTaskIds.machineStateInchReports));

      await setReportInches(0);
      expect(taskIds(), isNot(contains(UserTaskIds.machineStateInchReports)));
    });
  });

  group('tool change mode task', () {
    test('leaves when the operator fixes the setting', () async {
      await connect();
      await setToolChangeSetting(2);
      expect(taskIds(), contains(UserTaskIds.probeSettingsAutonomousMode));

      await setToolChangeSetting(1);

      expect(
        taskIds(),
        isNot(contains(UserTaskIds.probeSettingsAutonomousMode)),
      );
    });

    test('appears when the settings arrive after operational', () async {
      await connect();
      expect(
        taskIds(),
        isNot(contains(UserTaskIds.probeSettingsAutonomousMode)),
      );

      await setToolChangeSetting(3);

      expect(taskIds(), contains(UserTaskIds.probeSettingsAutonomousMode));
    });

    test('survives initialization clearing its own tasks', () async {
      await connect();
      await setToolChangeSetting(2);

      startGatedInitialization(MachineStatus.alarm).dispose();

      expect(taskIds(), contains(UserTaskIds.probeSettingsAutonomousMode));
    });

    test('leaves when the link closes', () async {
      await connect();
      await setToolChangeSetting(2);
      expect(taskIds(), contains(UserTaskIds.probeSettingsAutonomousMode));

      await disconnect();

      expect(
        taskIds(),
        isNot(contains(UserTaskIds.probeSettingsAutonomousMode)),
      );
    });
  });

  group('tool setter tasks', () {
    test('the position task leaves when the position is set', () async {
      await setProfile(_profileWithToolSetter());
      await connect();
      expect(taskIds(), contains(UserTaskIds.tlsPositionMissing));

      await setProfile(_profileWithToolSetter(position: _somewhere));

      expect(taskIds(), isNot(contains(UserTaskIds.tlsPositionMissing)));
    });

    test('the position task appears when the profile changes', () async {
      await setProfile(_profileWithToolSetter(position: _somewhere));
      await connect();
      expect(taskIds(), isNot(contains(UserTaskIds.tlsPositionMissing)));

      await setProfile(_profileWithToolSetter());

      expect(taskIds(), contains(UserTaskIds.tlsPositionMissing));
    });

    test('the G59.3 import task follows the tool change mode', () async {
      await setProfile(_profileWithToolSetter());
      await connect();
      expect(taskIds(), isNot(contains(UserTaskIds.tlsG593ImportAvailable)));

      await setToolChangeSetting(2);
      expect(taskIds(), contains(UserTaskIds.tlsG593ImportAvailable));

      await setToolChangeSetting(1);
      expect(taskIds(), isNot(contains(UserTaskIds.tlsG593ImportAvailable)));
    });
  });

  group('offset tasks', () {
    test('the G30 task leaves when the position is set', () async {
      await connect();
      await reportOffset(30, _zero);
      expect(taskIds(), contains(UserTaskIds.sanityToolChangePosition));

      await reportOffset(30, _somewhere);

      expect(taskIds(), isNot(contains(UserTaskIds.sanityToolChangePosition)));
    });

    test('the tool length task leaves when the offset becomes zero', () async {
      await connect();
      await reportToolNumber(0);
      await reportToolLengthOffset(1.5);
      expect(taskIds(), contains(UserTaskIds.sanityTloWithoutTool));

      await reportToolLengthOffset(0.0);

      expect(taskIds(), isNot(contains(UserTaskIds.sanityTloWithoutTool)));
    });

    test('the tool length task leaves when a tool is loaded', () async {
      await connect();
      await reportToolNumber(0);
      await reportToolLengthOffset(1.5);

      await reportToolNumber(3);

      expect(taskIds(), isNot(contains(UserTaskIds.sanityTloWithoutTool)));
    });

    test('the G92 task follows the offset', () async {
      await connect();
      await reportOffset(92, _somewhere);
      expect(taskIds(), contains(UserTaskIds.sanityG92Offset));

      await reportOffset(92, _zero);

      expect(taskIds(), isNot(contains(UserTaskIds.sanityG92Offset)));
    });

    // grblHAL reports the tool in its status report after a tool change
    // (`report.c`, the `T:` field), so an M6 in a program or a macro
    // reaches the task without a parser-state query.
    test('the tool the status report names is the tool number', () async {
      await connect();
      await reportToolNumber(3);
      await reportToolLengthOffset(1.5);
      expect(taskIds(), isNot(contains(UserTaskIds.sanityTloWithoutTool)));

      tools.add(const ToolUpdate(toolNumber: 0));
      await pumpEventQueue();

      expect(taskIds(), contains(UserTaskIds.sanityTloWithoutTool));
    });

    /// The controller's offsets and tool, as both holders hold them.
    Future<void> reportStoredFacts() async {
      await reportOffset(54, _somewhere);
      await reportOffset(92, _somewhere);
      await reportToolNumber(0);
      await reportToolLengthOffset(1.5);
      expect(fixtureTable.state.slots, isNotEmpty);
      expect(factCache.g92Offset, isNotNull);
      expect(factCache.toolLengthOffset, isNotNull);
    }

    // A restart resets the tool and the tool length offset, and may reset
    // G92 and follow a change another sender made to the stored offsets.
    // What both holders held before it no longer holds, under one rule
    // (§spec:derived-state).
    test('a restart takes the offsets and the tool with it, in both '
        'holders', () async {
      await connect();
      await reportStoredFacts();

      welcomes.add(const FirmwareWelcomeUpdate(welcomeMessage: 'GrblHAL'));
      await pumpEventQueue();

      expect(fixtureTable.state.slots, isEmpty);
      expect(factCache.g92Offset, isNull);
      expect(factCache.toolLengthOffset, isNull);
      expect(factCache.toolNumber, isNull);
      expect(taskIds(), isNot(contains(UserTaskIds.sanityG92Offset)));
      expect(taskIds(), isNot(contains(UserTaskIds.sanityTloWithoutTool)));
    });

    // A report mask rewritten from another sender owes the configuration
    // again with no restart, and changes no offset and no tool.
    test('a configuration owed again with no restart keeps the offsets and '
        'the tool, in both holders', () async {
      final progress = captureProgress();
      await connect();
      await reportStoredFacts();

      when(() => initService.isInitializationComplete).thenReturn(false);
      progress();
      await pumpEventQueue();

      expect(lifecycle.state.lifecycle.isOperational, isTrue);
      expect(fixtureTable.state.slots, isNotEmpty);
      expect(factCache.g92Offset, _somewhere);
      expect(factCache.toolLengthOffset, 1.5);
      expect(factCache.toolNumber, 0);
    });

    test('the G92 task takes the offset at rest, not each change a '
        'running program makes', () async {
      await connect();
      await reportOffset(92, _somewhere);
      tasks.dismissUserTask(UserTaskIds.sanityG92Offset);

      await report(_running);
      await reportOffset(92, Point.xyz(1.0, 0.0, 0.0));
      await reportOffset(92, Point.xyz(2.0, 0.0, 0.0));
      expect(taskIds(), isNot(contains(UserTaskIds.sanityG92Offset)));

      await report(_idle);
      await reportOffset(92, Point.xyz(2.0, 0.0, 0.0));
      expect(
        (taskWithId(UserTaskIds.sanityG92Offset).payload!
                as CoordinateOffsetPayload)
            .x,
        2.0,
      );
    });

    test('a closed link takes its offsets with it', () async {
      await connect();
      await reportOffset(92, _somewhere);
      await reportOffset(30, _zero);

      await disconnect();
      expect(taskIds(), isEmpty);

      await connect();
      expect(taskIds(), isEmpty);
    });
  });

  group('a dismissed task', () {
    test('stays hidden while an unrelated fact changes', () async {
      await connect();
      await reportOffset(30, _zero);
      tasks.dismissUserTask(UserTaskIds.sanityToolChangePosition);

      await reportOffset(92, _somewhere);
      await reportOffset(30, _zero);

      expect(taskIds(), {UserTaskIds.sanityG92Offset});
    });

    test('stays hidden across repeated status reports', () async {
      await setProfile(_profileWithToolSetter());
      await connect();
      tasks.dismissUserTask(UserTaskIds.tlsPositionMissing);

      // A jog: the machine leaves idle and comes back.
      await report(_jogging);
      await report(_idle);
      await report(_jogging);
      await report(_idle);

      expect(taskIds(), isNot(contains(UserTaskIds.tlsPositionMissing)));
    });

    test('returns after a reconnect', () async {
      await setProfile(_profileWithToolSetter());
      await connect();
      tasks.dismissUserTask(UserTaskIds.tlsPositionMissing);

      await disconnect();
      await connect();

      expect(taskIds(), contains(UserTaskIds.tlsPositionMissing));
    });

    test('returns when its condition holds again', () async {
      await connect();
      await reportOffset(92, _somewhere);
      tasks.dismissUserTask(UserTaskIds.sanityG92Offset);

      await reportOffset(92, _zero);
      await reportOffset(92, _somewhere);

      expect(taskIds(), contains(UserTaskIds.sanityG92Offset));
    });

    test('returns when its content changes', () async {
      await connect();
      await reportOffset(92, _somewhere);
      tasks.dismissUserTask(UserTaskIds.sanityG92Offset);

      await reportOffset(92, _somewhere);
      expect(taskIds(), isNot(contains(UserTaskIds.sanityG92Offset)));
      await reportOffset(92, Point.xyz(1.0, 0.0, 0.0));

      expect(
        (taskWithId(UserTaskIds.sanityG92Offset).payload!
                as CoordinateOffsetPayload)
            .x,
        1.0,
      );
    });
  });

  test('the alarm task cannot be dismissed while the alarm holds', () async {
    await connect();
    await report(_alarm(9));

    tasks.dismissUserTask(UserTaskIds.stateMachineAlarm);

    expect(taskIds(), contains(UserTaskIds.stateMachineAlarm));
  });

  test('disposing the reporter stops it reporting', () async {
    await connect();
    await reportOffset(92, _somewhere);

    reporter.dispose();
    await reportOffset(92, _zero);
    await reportOffset(92, _somewhere);
    await reportOffset(30, _zero);

    expect(taskIds(), isEmpty);
  });
}
