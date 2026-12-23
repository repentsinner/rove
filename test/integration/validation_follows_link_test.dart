import 'dart:async';

import 'package:cnc_machine_domain/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/repositories/user_tasks_repository_impl.dart';

import '../utils/test_mocks.dart';

const _wideTravel = 300.0;
const _narrowTravel = 200.0;

/// Reaches X-250, inside [_wideTravel] and outside [_narrowTravel]. States no
/// distance mode or units, so it carries implicit-state assumptions.
const _program = 'G1 X-250 Y-10 Z-5 F100';

/// Controller modal state that conflicts with the defaults [_program] assumes.
final _conflictingCodes = ActiveCodes(gCodes: ['G91', 'G20']);

/// Controller modal state that matches the defaults [_program] assumes.
final _matchingCodes = ActiveCodes(
  gCodes: ['G0', 'G54', 'G17', 'G21', 'G90', 'G94', 'T0', 'F100', 'S0'],
  mCodes: ['M5', 'M9'],
);

final _running = SystemLifecycleState(
  SystemLifecycleOperational(
    activityState: const ActivityExecuting(context: ExecutionContext.program),
  ),
);

const _disconnected = SystemLifecycleState(SystemLifecycleDisconnected());

final _operational = SystemLifecycleState(
  SystemLifecycleOperational(
    capabilities: const {MachineCapability.canRunProgram},
  ),
);

MachineConfiguration _configuration(double xTravel) => MachineConfiguration(
  settings: {
    130: ConfigurationEntry(index: 130, value: '$xTravel'),
    131: const ConfigurationEntry(index: 131, value: '300.0'),
    132: const ConfigurationEntry(index: 132, value: '100.0'),
  },
);

/// Validation data cached from the controller follows the link
/// (§spec:derived-state). The validation cubit, the configuration cubit, the
/// envelope checker, and the task repository are the real components; the
/// lifecycle cubit is a stand-in that emits real lifecycle states.

/// The key of [file]'s parse on load, which starts in the power-on modes.
GCodeParseKey _loadKey(GCodeFile file) => GCodeParseKey(
  program: file,
  startDistanceMode: const GCodeModalState().distanceMode,
  startUnits: const GCodeModalState().units,
);

void main() {
  late MockGCodeProcessingService gcode;
  late MockSystemLifecycleCubit lifecycle;
  late MockMachineCoordinatesCubit coordinates;
  late MockProgramExecutionBloc execution;
  late MockMessageDistributor distributor;
  late MachineConfigurationCubit configuration;
  late FakeConnectionStateProvider link;
  late UserTasksRepositoryImpl tasks;
  late EventJournal journal;

  /// The tasks the bloc published for the operator to review, oldest first.
  List<UserTask> reported() => [
    for (final entry in journal.state.entries) ?entry.event.attention,
  ];

  /// How many of the published tasks [matcher] matches.
  int reportedMatching(Matcher matcher) =>
      reported().where((task) => matcher.matches(task, {})).length;

  /// Publishes a run failure, as the bloc does when a command is refused.
  void publishRunFailure() => journal.publish(
    OperatorEvent(
      subject: ProgramExecutionBloc.runSubject,
      source: UserTaskSource.programExecution,
      summary: 'Start failed: not ready',
      attention: UserTaskFactory.programExecutionStartFailed('not ready'),
    ),
  );

  late PreRunValidationCubit cubit;
  late ControllerFactCache factCache;

  late StreamController<GCodeProcessingEvent> gcodeEvents;
  late StreamController<SystemLifecycleState> lifecycleStates;
  late StreamController<CodesUpdate> codes;
  late StreamController<FactsStaleUpdate> staleFacts;
  late StreamController<FirmwareWelcomeUpdate> welcomes;
  late MockCommunicationRepository communication;

  final file = GCodeFile(filename: 'job.ngc', content: _program);
  final path = GCodeParser().parseString(_program);

  setUpAll(() {
    registerFallbackValue(const StatusRequestCommand());
    registerFallbackValue(MessageOrigin.system);
  });

  setUp(() {
    gcode = MockGCodeProcessingService();
    lifecycle = MockSystemLifecycleCubit();
    coordinates = MockMachineCoordinatesCubit();
    execution = MockProgramExecutionBloc();
    distributor = MockMessageDistributor();
    tasks = UserTasksRepositoryImpl();
    journal = EventJournal();
    addTearDown(journal.close);

    gcodeEvents = StreamController.broadcast(sync: true);
    lifecycleStates = StreamController.broadcast(sync: true);
    codes = StreamController.broadcast(sync: true);
    staleFacts = StreamController.broadcast(sync: true);
    welcomes = StreamController.broadcast(sync: true);
    communication = MockCommunicationRepository();
    when(
      () => communication.sendCommand(any(), origin: any(named: 'origin')),
    ).thenAnswer((_) async => true);

    when(() => gcode.events).thenAnswer((_) => gcodeEvents.stream);
    when(() => gcode.hasValidFile).thenReturn(false);
    when(() => gcode.currentFile).thenReturn(null);
    when(() => gcode.currentParsedData).thenReturn(null);

    when(() => lifecycle.stream).thenAnswer((_) => lifecycleStates.stream);
    when(() => lifecycle.state).thenReturn(_disconnected);

    when(() => coordinates.stream).thenAnswer((_) => const Stream.empty());
    when(() => coordinates.state).thenReturn(const MachineCoordinatesInitial());

    when(() => execution.stream).thenAnswer((_) => const Stream.empty());
    when(() => execution.state).thenReturn(const ProgramExecutionInitial());

    when(() => distributor.codesUpdates).thenAnswer((_) => codes.stream);
    when(
      () => distributor.factsStaleUpdates,
    ).thenAnswer((_) => staleFacts.stream);
    when(() => distributor.toolUpdates).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.firmwareWelcomeUpdates,
    ).thenAnswer((_) => welcomes.stream);
    when(
      () => distributor.queryAnsweredUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.coordinateUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.fixtureOffsetUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.tloOffsetUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.machineUnitsUpdates,
    ).thenAnswer((_) => const Stream.empty());

    final machineDistributor = MockMachineMessageDistributor();
    when(
      () => machineDistributor.configurationUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => machineDistributor.configurationSettingUpdates,
    ).thenAnswer((_) => const Stream.empty());
    configuration = MachineConfigurationCubit(
      machineDistributor,
      link: link = FakeConnectionStateProvider.opened(),
    );

    final factRefresh = ControllerFactRefresh(
      communicationRepository: communication,
      mayQuery: () => lifecycle.state.lifecycle.isAtRest,
      distributor: distributor,
      link: link,
    );
    factCache = ControllerFactCache(
      link: link,
      distributor: distributor,
      systemLifecycleCubit: lifecycle,
      communication: communication,
      factRefresh: factRefresh,
    );
    // The lifecycle evaluates the owed refreshes on each phase it emits.
    lifecycleStates.stream.listen((_) => factRefresh.evaluate());
    cubit = PreRunValidationCubit(
      gCodeProcessingService: gcode,
      systemLifecycleCubit: lifecycle,
      machineConfigCubit: configuration,
      machineCoordinatesCubit: coordinates,
      programExecutionBloc: execution,
      envelopeChecker: EnvelopeViolationChecker(),
      userTasksRepository: tasks,
      factCache: factCache,
      factRefresh: factRefresh,
    );
  });

  tearDown(() async {
    await cubit.close();
    factCache.dispose();
    await configuration.close();
    await link.close();
    await gcodeEvents.close();
    await lifecycleStates.close();
    await codes.close();
    await staleFacts.close();
    await welcomes.close();
    tasks.dispose();
  });

  Future<void> setLifecycle(SystemLifecycleState state) async {
    when(() => lifecycle.state).thenReturn(state);
    lifecycleStates.add(state);
    await pumpEventQueue();
  }

  /// Opens the link to a controller whose X travel is [xTravel].
  Future<void> connect(double xTravel) async {
    link.emit(
      const CncConnected(
        url: 'ws://controller.test',
        machineStatus: .idle,
        backend: ControllerBackend.grblHal,
      ),
    );
    configuration.updateConfiguration(_configuration(xTravel));
    await setLifecycle(_operational);
  }

  /// Closes the link: the phase becomes disconnected, and the
  /// configuration cubit reads unknown.
  Future<void> disconnect() async {
    link.emit(const CncDisconnected());
    await setLifecycle(_disconnected);
    await pumpEventQueue();
  }

  Future<void> loadFile() async {
    when(() => gcode.hasValidFile).thenReturn(true);
    when(() => gcode.currentFile).thenReturn(file);
    when(() => gcode.currentParsedData).thenReturn(path);
    when(() => gcode.currentParseKey).thenReturn(_loadKey(file));
    gcodeEvents.add(GCodeProcessingCompleted(path, key: _loadKey(file)));
    await pumpEventQueue();
  }

  Future<void> reportCodes(ActiveCodes activeCodes) async {
    codes.add(CodesUpdate(activeCodes: activeCodes));
    await pumpEventQueue();
  }

  /// Whether the Tasks panel would show [id]: a condition task the
  /// repository holds, or an event task the journal derives.
  bool hasTask(String id) => [
    ...tasks.getCurrentUserTasks(),
    ...attentionTasks(journal.state.entries),
  ].any((t) => t.id == id);

  group('controller modal state', () {
    test('the conflict task leaves when the link closes', () async {
      await connect(_wideTravel);
      await loadFile();
      await reportCodes(_conflictingCodes);
      expect(hasTask(UserTaskIds.validationImplicitStateConflict), isTrue);

      await disconnect();

      expect(hasTask(UserTaskIds.validationImplicitStateConflict), isFalse);
      expect(hasTask(UserTaskIds.validationImplicitState), isTrue);
    });

    test('a file loaded offline ignores the previous session', () async {
      await connect(_wideTravel);
      await reportCodes(_conflictingCodes);
      await disconnect();

      await loadFile();

      expect(hasTask(UserTaskIds.validationImplicitStateConflict), isFalse);
      expect(hasTask(UserTaskIds.validationImplicitState), isTrue);
    });

    test('a later connection compares against its own state', () async {
      await connect(_wideTravel);
      await loadFile();
      await reportCodes(_conflictingCodes);
      await disconnect();

      await connect(_wideTravel);
      expect(hasTask(UserTaskIds.validationImplicitStateConflict), isFalse);

      await reportCodes(_conflictingCodes);
      expect(hasTask(UserTaskIds.validationImplicitStateConflict), isTrue);
    });
  });

  // The modal state is a cached controller fact: a comparison is made
  // against a value asked for when it is made, and a value older than the
  // last motion or command reads as unknown (§spec:derived-state).
  group('the modal state a comparison reads', () {
    Set<String> implicitStateTasks() => {
      for (final task in tasks.getCurrentUserTasks())
        if (task.id == UserTaskIds.validationImplicitState ||
            task.id == UserTaskIds.validationImplicitStateConflict)
          task.id,
    };

    test('is asked for when a file loads on an open link', () async {
      await connect(_wideTravel);
      clearInteractions(communication);

      await loadFile();

      verify(
        () => communication.sendCommand(
          const ParserStateRequestCommand(),
          origin: any(named: 'origin'),
        ),
      ).called(1);
    });

    test('is unknown once a line may have changed it', () async {
      await connect(_wideTravel);
      await loadFile();
      final offline = implicitStateTasks();
      await reportCodes(_matchingCodes);
      expect(implicitStateTasks(), isNot(offline));

      staleFacts.add(const FactsStaleUpdate(parserState: true));
      await pumpEventQueue();

      expect(implicitStateTasks(), offline);
    });

    test('is asked for again at rest after a restart, and compares '
        'again', () async {
      await connect(_wideTravel);
      await loadFile();
      await reportCodes(_conflictingCodes);
      expect(hasTask(UserTaskIds.validationImplicitStateConflict), isTrue);
      clearInteractions(communication);

      welcomes.add(const FirmwareWelcomeUpdate(welcomeMessage: 'GrblHAL'));
      await pumpEventQueue();

      expect(hasTask(UserTaskIds.validationImplicitStateConflict), isFalse);
      verify(
        () => communication.sendCommand(
          const ParserStateRequestCommand(),
          origin: any(named: 'origin'),
        ),
      ).called(1);
      await reportCodes(_conflictingCodes);
      expect(hasTask(UserTaskIds.validationImplicitStateConflict), isTrue);
    });

    test('is asked for again at rest after the machine moved', () async {
      await connect(_wideTravel);
      await loadFile();
      await reportCodes(_matchingCodes);
      await setLifecycle(_running);
      clearInteractions(communication);

      await setLifecycle(_operational);

      verify(
        () => communication.sendCommand(
          const ParserStateRequestCommand(),
          origin: any(named: 'origin'),
        ),
      ).called(1);
    });

    test('stands through a jog', () async {
      await connect(_wideTravel);
      await loadFile();
      await reportCodes(_matchingCodes);
      final confirmed = implicitStateTasks();

      await setLifecycle(
        SystemLifecycleState(
          SystemLifecycleOperational(activityState: const ActivityJogging()),
        ),
      );

      expect(implicitStateTasks(), confirmed);
    });

    test('is unknown once the machine moves', () async {
      await connect(_wideTravel);
      await loadFile();
      final offline = implicitStateTasks();
      await reportCodes(_matchingCodes);
      expect(implicitStateTasks(), isNot(offline));

      await setLifecycle(_running);

      expect(implicitStateTasks(), offline);
    });

    // A query sent when a run starts would queue behind the run's first
    // lines and answer with the state they left, too late to inform the
    // start. The comparison is made at rest instead, before the start.
    test('is not asked for when a run starts', () async {
      final executionStates = StreamController<ProgramExecutionState>.broadcast(
        sync: true,
      );
      addTearDown(executionStates.close);
      when(() => execution.stream).thenAnswer((_) => executionStates.stream);
      await cubit.close();
      cubit = PreRunValidationCubit(
        gCodeProcessingService: gcode,
        systemLifecycleCubit: lifecycle,
        machineConfigCubit: configuration,
        machineCoordinatesCubit: coordinates,
        programExecutionBloc: execution,
        envelopeChecker: EnvelopeViolationChecker(),
        userTasksRepository: tasks,
        factCache: factCache,
        factRefresh: ControllerFactRefresh(
          communicationRepository: communication,
          mayQuery: () => lifecycle.state.lifecycle.isOperational,
          link: link,
        ),
      );
      await connect(_wideTravel);
      await loadFile();
      clearInteractions(communication);

      executionStates.add(
        ProgramExecutionStarting(programFile: file, startTime: DateTime(2026)),
      );
      await pumpEventQueue();

      verifyNever(
        () => communication.sendCommand(
          const ParserStateRequestCommand(),
          origin: any(named: 'origin'),
        ),
      );
    });

    // The execution bloc owns whether a run holds the link. A check
    // composed while a run already held it still sees that run let go.
    test('is asked for when a run that held the link before the check '
        'was composed ends', () async {
      final executionStates = StreamController<ProgramExecutionState>.broadcast(
        sync: true,
      );
      addTearDown(executionStates.close);
      when(() => execution.stream).thenAnswer((_) => executionStates.stream);
      when(() => execution.state).thenReturn(
        ProgramExecutionStarting(programFile: file, startTime: DateTime(2026)),
      );
      await cubit.close();
      cubit = PreRunValidationCubit(
        gCodeProcessingService: gcode,
        systemLifecycleCubit: lifecycle,
        machineConfigCubit: configuration,
        machineCoordinatesCubit: coordinates,
        programExecutionBloc: execution,
        envelopeChecker: EnvelopeViolationChecker(),
        userTasksRepository: tasks,
        factCache: factCache,
        factRefresh: ControllerFactRefresh(
          communicationRepository: communication,
          mayQuery: () => lifecycle.state.lifecycle.isOperational,
          link: link,
        ),
      );
      await connect(_wideTravel);
      await loadFile();
      clearInteractions(communication);

      when(() => execution.state).thenReturn(const ProgramExecutionIdle());
      executionStates.add(const ProgramExecutionIdle());
      await pumpEventQueue();

      verify(
        () => communication.sendCommand(
          const ParserStateRequestCommand(),
          origin: any(named: 'origin'),
        ),
      ).called(1);
    });
  });

  group('a configuration with no travel limits', () {
    /// The axis rates arrive before the axis travels in a settings dump,
    /// and a controller may report none.
    final ratesOnly = MachineConfiguration(
      settings: const {110: ConfigurationEntry(index: 110, value: '1000')},
    );

    test('leaves the program not validated, not validated with no '
        'findings', () async {
      configuration.updateConfiguration(ratesOnly);
      await setLifecycle(_operational);

      await loadFile();

      expect(cubit.state, isA<PreRunValidationIdle>());
    });

    test('validates the program when the travel limits arrive', () async {
      configuration.updateConfiguration(ratesOnly);
      await setLifecycle(_operational);
      await loadFile();

      configuration.updateConfiguration(_configuration(_narrowTravel));
      await pumpEventQueue();

      expect(cubit.state, isA<PreRunValidationCompleted>());
      expect(cubit.state.startBlocked, isTrue);
    });
  });

  test('a file load leaves the tasks of the execution bloc', () async {
    final failure = UserTaskFactory.programExecutionStartFailed('not ready');
    journal.publish(
      OperatorEvent(
        subject: ProgramExecutionBloc.runSubject,
        source: UserTaskSource.programExecution,
        summary: 'Start failed: not ready',
        attention: failure,
      ),
    );

    await loadFile();

    expect(hasTask(failure.id), isTrue);
  });

  group('a dismissed task', () {
    test('returns when a later connection becomes operational', () async {
      await loadFile();
      tasks.dismissUserTask(UserTaskIds.validationImplicitState);
      expect(hasTask(UserTaskIds.validationImplicitState), isFalse);

      // No modal state arrives, so the content of the task is unchanged.
      await connect(_wideTravel);

      expect(hasTask(UserTaskIds.validationImplicitState), isTrue);
    });

    test('stays hidden while the controller reports the same state', () async {
      await connect(_wideTravel);
      await loadFile();
      await reportCodes(_conflictingCodes);
      tasks.dismissUserTask(UserTaskIds.validationImplicitStateConflict);

      await reportCodes(_conflictingCodes);

      expect(hasTask(UserTaskIds.validationImplicitStateConflict), isFalse);
    });

    test('an envelope violation cannot be dismissed while it holds', () async {
      await connect(_narrowTravel);
      await loadFile();

      tasks.dismissUserTask(UserTaskIds.validationEnvelopeViolation);

      expect(hasTask(UserTaskIds.validationEnvelopeViolation), isTrue);
    });

    test(
      'returns on a later connection that finds the same conflict',
      () async {
        await connect(_wideTravel);
        await loadFile();
        await reportCodes(_conflictingCodes);
        tasks.dismissUserTask(UserTaskIds.validationImplicitStateConflict);

        await disconnect();
        await connect(_wideTravel);
        await reportCodes(_conflictingCodes);

        expect(hasTask(UserTaskIds.validationImplicitStateConflict), isTrue);
      },
    );
  });

  group('envelope report', () {
    test('a smaller machine after reconnect reports violations', () async {
      await connect(_wideTravel);
      await loadFile();
      expect(hasTask(UserTaskIds.validationEnvelopeViolation), isFalse);

      await disconnect();
      await connect(_narrowTravel);

      expect(hasTask(UserTaskIds.validationEnvelopeViolation), isTrue);
      expect(
        (cubit.state as PreRunValidationCompleted).report.hasBlockingErrors,
        isTrue,
      );
    });

    test('a larger machine after reconnect clears violations', () async {
      await connect(_narrowTravel);
      await loadFile();
      expect(hasTask(UserTaskIds.validationEnvelopeViolation), isTrue);

      await disconnect();
      await connect(_wideTravel);

      expect(hasTask(UserTaskIds.validationEnvelopeViolation), isFalse);
      expect(
        (cubit.state as PreRunValidationCompleted).report.hasBlockingErrors,
        isFalse,
      );
    });

    test('the violation task leaves when the link closes', () async {
      await connect(_narrowTravel);
      await loadFile();
      expect(hasTask(UserTaskIds.validationEnvelopeViolation), isTrue);

      await disconnect();

      expect(hasTask(UserTaskIds.validationEnvelopeViolation), isFalse);
      expect(cubit.state, isA<PreRunValidationIdle>());
    });

    test('a travel edited mid-session recomputes the report', () async {
      await connect(_wideTravel);
      await loadFile();
      expect(hasTask(UserTaskIds.validationEnvelopeViolation), isFalse);

      configuration.updateSetting(130, '$_narrowTravel');
      await pumpEventQueue();
      expect(hasTask(UserTaskIds.validationEnvelopeViolation), isTrue);

      configuration.updateSetting(130, '$_wideTravel');
      await pumpEventQueue();
      expect(hasTask(UserTaskIds.validationEnvelopeViolation), isFalse);
    });
  });
}
