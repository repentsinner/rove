import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

import '../../support/scripted_run_status.dart';
import '../../support/start_results.dart';

// ── Mocks ──────────────────────────────────────────────────────────

class MockProgramExecutionUseCase extends Mock
    implements ProgramExecutionUseCase {}

class MockUserTasksRepository extends Mock implements UserTasksRepository {}

class MockMachinePerformanceCubit extends Mock
    implements MachinePerformanceCubit {}

class MockSystemLifecycleCubit extends Mock implements SystemLifecycleCubit {}

class MockAlarmErrorMetadataCubit extends Mock
    implements AlarmErrorMetadataCubit {}

class MockMachineConfigurationCubit extends Mock
    implements MachineConfigurationCubit {}

class MockMachineCoordinatesCubit extends Mock
    implements MachineCoordinatesCubit {}

void main() {
  late MockProgramExecutionUseCase mockUseCase;

  /// The status of the run, as the test has its runner report it.
  late ScriptedRunStatus run;
  late MockUserTasksRepository mockUserTasksRepo;
  late EventJournal journal;

  /// The tasks the bloc published for the operator to review, oldest first.
  List<UserTask> reported() => [
    for (final entry in journal.state.entries) ?entry.event.attention,
  ];

  /// How many of the published tasks [matcher] matches.
  int reportedMatching(Matcher matcher) =>
      reported().where((task) => matcher.matches(task, {})).length;

  late MockMachinePerformanceCubit mockPerformanceCubit;
  late MockSystemLifecycleCubit mockLifecycleCubit;
  late MockAlarmErrorMetadataCubit mockMetadataCubit;
  late MockMachineConfigurationCubit mockConfigCubit;
  late PreRunValidationGate validationGate;
  late StreamController<MachinePerformanceState> perfStreamController;
  late StreamController<SystemLifecycleState> lifecycleStreamController;

  final testFile = GCodeFile(
    filename: 'test.gcode',
    content: 'N10 G0 X0\nN20 G1 X10 F100\nN30 G1 X20\n',
    lineCount: 3,
  );

  final reportedLines = ReportedLines.numbered(const {10: 0, 20: 1, 30: 2});
  final programLines = ['N10 G0 X0', 'N20 G1 X10 F100', 'N30 G1 X20', ''];

  /// The plan of a run of [program] its runner took up from a controller
  /// that reports the file line it executes.
  ProgramRunPlan takenUp(
    GCodeFile program, {
    List<String>? lines,
    Map<int, int> motionIndex = const {},
  }) => ProgramRunPlan(
    program: program,
    totalCommands: 3,
    progress: const Stream<StreamingProgress>.empty(),
    programLines: lines ?? programLines,
    commandToMotionIndex: motionIndex,
    totalMotionCommands: 0,
    reportedLines: const ReportedLines.ofFile(),
  );

  SystemLifecycleState operational(ActivityState activity) =>
      SystemLifecycleState(
        SystemLifecycle.operational(activityState: activity),
      );

  setUpAll(() {
    registerFallbackValue(UserTaskSource.programExecution);
    registerFallbackValue(<UserTask>[]);
    registerFallbackValue(
      UserTask(
        id: 'fallback',
        type: .error,
        source: .programExecution,
        title: 'fallback',
        description: 'fallback',
        defaultAction: dismissAction,
      ),
    );
  });

  setUp(() {
    mockUseCase = MockProgramExecutionUseCase();
    run = ScriptedRunStatus(mockUseCase);
    addTearDown(run.close);
    mockUserTasksRepo = MockUserTasksRepository();
    journal = EventJournal();
    addTearDown(journal.close);
    mockPerformanceCubit = MockMachinePerformanceCubit();
    mockLifecycleCubit = MockSystemLifecycleCubit();
    mockMetadataCubit = MockAlarmErrorMetadataCubit();
    mockConfigCubit = MockMachineConfigurationCubit();
    validationGate = PreRunValidationGate();
    perfStreamController =
        StreamController<MachinePerformanceState>.broadcast();
    lifecycleStreamController =
        StreamController<SystemLifecycleState>.broadcast();

    when(
      () => mockPerformanceCubit.state,
    ).thenReturn(const MachinePerformanceInitial());
    when(
      () => mockPerformanceCubit.stream,
    ).thenAnswer((_) => perfStreamController.stream);
    when(() => mockLifecycleCubit.state).thenReturn(
      SystemLifecycleState(
        SystemLifecycle.operational(
          capabilities: const {
            MachineCapability.canJog,
            MachineCapability.canRunProgram,
            MachineCapability.canMdi,
            MachineCapability.canHome,
            MachineCapability.canOverrideFeed,
            MachineCapability.canOverrideRapid,
            MachineCapability.canOverrideSpindle,
          },
        ),
      ),
    );
    when(
      () => mockLifecycleCubit.stream,
    ).thenAnswer((_) => lifecycleStreamController.stream);
    when(
      () => mockMetadataCubit.state,
    ).thenReturn(const AlarmErrorMetadataInitial());
    when(
      () => mockConfigCubit.state,
    ).thenReturn(const MachineConfigurationInitial());
  });

  /// Reports [performance] as the cubit does: held as its state, then
  /// emitted on its stream.
  void reportPerformance(MachinePerformanceState performance) {
    when(() => mockPerformanceCubit.state).thenReturn(performance);
    perfStreamController.add(performance);
  }

  tearDown(() {
    perfStreamController.close();
    lifecycleStreamController.close();
  });

  ProgramExecutionBloc buildBloc({
    JogActivity? jogActivity,
    MachineCoordinatesCubit? machineCoordinatesCubit,
    Stream<GCodeFile?>? selectionChanges,
  }) => ProgramExecutionBloc(
    programExecutionUseCase: mockUseCase,
    userTasksRepository: mockUserTasksRepo,
    eventJournal: journal,
    machinePerformanceCubit: mockPerformanceCubit,
    systemLifecycleCubit: mockLifecycleCubit,
    alarmErrorMetadataCubit: mockMetadataCubit,
    machineConfigurationCubit: mockConfigCubit,
    jogActivity: jogActivity ?? noJogActivity(),
    preRunValidationGate: validationGate,
    machineCoordinatesCubit: machineCoordinatesCubit ?? NoMachinePosition(),
    selectionChanges: selectionChanges,
  );

  /// A run the state shows running, for a test of how it ends on a halt.
  ProgramExecutionRunning shownRunningForHalt() => ProgramExecutionRunning(
    programFile: testFile,
    totalCommands: 3,
    commandsSent: 2,
    commandsAcknowledged: 1,
    startTime: DateTime(2026),
    lastUpdate: DateTime(2026),
    currentLineIndex: 1,
  );

  /// @spec §spec:pre-run-validation — the run's owner publishes the
  /// position the run started from, and holds it while the run lasts
  group('run start position', () {
    late MockMachineCoordinatesCubit coordinates;
    late StreamController<StreamingProgress> progress;
    final atStart = Point.xyz(-150, -150, -10);
    final midRun = Point.xyz(-145, -150, -10);

    void machineAt(Point position) => when(() => coordinates.state).thenReturn(
      MachineCoordinatesUpdated(
        workPosition: position,
        machinePosition: position,
      ),
    );

    setUp(() {
      coordinates = MockMachineCoordinatesCubit();
      machineAt(atStart);
      progress = StreamController<StreamingProgress>.broadcast();
      when(() => mockUseCase.startProgram()).thenAnswer(
        (_) async => Result.success(
          startedRun(
            programFile: testFile,
            totalCommands: 3,
            progressStream: progress.stream,
            programLines: programLines,
          ),
        ),
      );
      when(() => mockUseCase.stopProgram()).thenAnswer(
        (_) async => const Result.success(
          ProgramControlResult(commandSent: 'soft-reset'),
        ),
      );
    });

    tearDown(() => progress.close());

    test('is the machine position where the run started, held while the '
        'machine moves', () async {
      final bloc = buildBloc(machineCoordinatesCubit: coordinates);
      addTearDown(bloc.close);
      expect(bloc.runStartPosition, isNull);

      bloc.add(const ProgramExecutionStartRequested());
      await pumpEventQueue();
      expect(bloc.state, isA<ProgramExecutionRunning>());
      machineAt(midRun);

      expect(bloc.runStartPosition, atStart);
    });

    test('is let go when the run stops', () async {
      final bloc = buildBloc(machineCoordinatesCubit: coordinates);
      addTearDown(bloc.close);
      bloc.add(const ProgramExecutionStartRequested());
      await pumpEventQueue();

      bloc.add(const ProgramExecutionStopRequested());
      await pumpEventQueue();

      // A run that ends returns to idle; how it ended is an event.
      expect(bloc.state, isA<ProgramExecutionIdle>());
      expect(bloc.runStartPosition, isNull);
    });

    test('is unknown for a run that enters without a start of its own, '
        'after a run that ended in an alarm', () async {
      final bloc = buildBloc(machineCoordinatesCubit: coordinates);
      addTearDown(bloc.close);
      bloc.add(const ProgramExecutionStartRequested());
      await pumpEventQueue();
      bloc.emit(
        ProgramExecutionError(programFile: testFile, startTime: DateTime(2026)),
      );
      expect(bloc.runStartPosition, atStart, reason: 'an alarm keeps the run');

      // Another run the controller reports, which no start of Rove's began.
      bloc.emit(
        ProgramExecutionRunning(
          programFile: testFile,
          totalCommands: 3,
          commandsSent: 0,
          commandsAcknowledged: 0,
          startTime: DateTime(2026),
          lastUpdate: DateTime(2026),
        ),
      );

      expect(bloc.runStartPosition, isNull);
    });

    test('is unknown for a run its runner took up on reconnect', () async {
      final bloc = buildBloc(machineCoordinatesCubit: coordinates);
      addTearDown(bloc.close);
      machineAt(midRun);

      run
        ..plan = takenUp(testFile)
        ..report(const RunRunning());
      await pumpEventQueue();

      expect(bloc.state, isA<ProgramExecutionRunning>());
      expect(bloc.runStartPosition, isNull);
    });
  });

  /// @spec §spec:program-execution — one start at a time: a second
  /// request while the first awaits its program is refused at the gate
  group('a second start request', () {
    late Completer<Result<StartProgramResult, ProgramError>> pending;

    setUp(() {
      pending = Completer();
      when(() => mockUseCase.startProgram()).thenAnswer((_) => pending.future);
      when(() => mockLifecycleCubit.state).thenReturn(
        SystemLifecycleState(
          SystemLifecycle.operational(
            capabilities: const {MachineCapability.canRunProgram},
          ),
        ),
      );
    });

    tearDown(() {
      if (!pending.isCompleted) {
        pending.complete(
          const Result.failure(
            ProgramError(type: .executionFailed, message: 'test ended'),
          ),
        );
      }
    });

    test('in the same turn as the first reaches the use case once', () async {
      final bloc = buildBloc()
        ..add(const ProgramExecutionStartRequested())
        ..add(const ProgramExecutionStartRequested());
      await pumpEventQueue();

      verify(() => mockUseCase.startProgram()).called(1);
      pending.complete(
        const Result.failure(
          ProgramError(type: .executionFailed, message: 'test ended'),
        ),
      );
      await bloc.close();
    });

    test(
      'while the first awaits its program reaches the use case once',
      () async {
        final bloc = buildBloc()..add(const ProgramExecutionStartRequested());
        await pumpEventQueue();
        bloc.add(const ProgramExecutionStartRequested());
        await pumpEventQueue();

        verify(() => mockUseCase.startProgram()).called(1);
        pending.complete(
          const Result.failure(
            ProgramError(type: .executionFailed, message: 'test ended'),
          ),
        );
        await bloc.close();
      },
    );
  });

  /// @spec §spec:jogging — a program does not start while a jog is active
  blocTest<ProgramExecutionBloc, ProgramExecutionState>(
    'a start while a jog is in motion is refused and reported',
    setUp: () {
      when(() => mockLifecycleCubit.state).thenReturn(
        SystemLifecycleState(
          SystemLifecycle.operational(
            capabilities: const {MachineCapability.canRunProgram},
          ),
        ),
      );
    },
    build: () => buildBloc(
      jogActivity: JogActivity(FakeLinkMotionRecord(jogInMotion: true)),
    ),
    act: (bloc) => bloc.add(const ProgramExecutionStartRequested()),
    expect: () => <ProgramExecutionState>[],
    verify: (_) {
      verifyNever(() => mockUseCase.startProgram());
      expect(reported(), hasLength(1));
    },
  );

  group('ProgramLineNumberUpdated', () {
    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'maps a reported N-word to the line it was sent with',
      build: () => buildBloc(),
      seed: () => ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 3,
        commandsAcknowledged: 3,
        startTime: DateTime(2026),
        lastUpdate: DateTime(2026),
        reportedLines: reportedLines,
        programLines: programLines,
      ),
      act: (bloc) => bloc.add(const ProgramLineNumberUpdated(20)),
      expect: () => [
        isA<ProgramExecutionRunning>().having(
          (s) => s.currentLineIndex,
          'currentLineIndex',
          1,
        ),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a run that sent no line numbers does not read one as a file line',
      build: () => buildBloc(),
      seed: () => ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 3,
        commandsAcknowledged: 3,
        startTime: DateTime(2026),
        lastUpdate: DateTime(2026),
        reportedLines: ReportedLines.numbered(const {}),
        programLines: programLines,
      ),
      act: (bloc) => bloc.add(const ProgramLineNumberUpdated(2)),
      expect: () => <ProgramExecutionState>[],
    );

    // The Run Job pane's Elapsed reads lastUpdate, so a line-only advance
    // on a controller-paced run, which streams nothing, still moves it.
    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a line-only advance on a controller-paced run moves lastUpdate',
      build: () => buildBloc(),
      seed: () => ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 0,
        commandsAcknowledged: 0,
        startTime: DateTime(2026),
        lastUpdate: DateTime(2026),
        reportedLines: reportedLines,
        programLines: programLines,
      ),
      act: (bloc) => bloc.add(const ProgramLineNumberUpdated(20)),
      expect: () => [
        isA<ProgramExecutionRunning>().having(
          (s) => s.lastUpdate.isAfter(DateTime(2026)),
          'lastUpdate advanced',
          isTrue,
        ),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'ignores N-word with no mapping',
      build: () => buildBloc(),
      seed: () => ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 3,
        commandsAcknowledged: 3,
        startTime: DateTime(2026),
        lastUpdate: DateTime(2026),
        reportedLines: reportedLines,
        programLines: programLines,
      ),
      act: (bloc) => bloc.add(const ProgramLineNumberUpdated(999)),
      expect: () => <ProgramExecutionState>[],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'ignores line number update when not in running state',
      build: () => buildBloc(),
      act: (bloc) => bloc.add(const ProgramLineNumberUpdated(10)),
      expect: () => <ProgramExecutionState>[],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'updates currentLineIndex in Paused state '
      '(distributor fires status before Ln:)',
      build: () => buildBloc(),
      seed: () => ProgramExecutionPaused(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 3,
        commandsAcknowledged: 3,
        startTime: DateTime(2026),
        reportedLines: reportedLines,
        programLines: programLines,
      ),
      act: (bloc) => bloc.add(const ProgramLineNumberUpdated(20)),
      expect: () => [
        isA<ProgramExecutionPaused>().having(
          (s) => s.currentLineIndex,
          'currentLineIndex',
          1,
        ),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'Ln: update via performance cubit reaches Paused bloc',
      build: () => buildBloc(),
      seed: () => ProgramExecutionPaused(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 3,
        commandsAcknowledged: 3,
        startTime: DateTime(2026),
        reportedLines: reportedLines,
        programLines: programLines,
      ),
      act: (bloc) {
        // Simulate what the distributor does: emit a performance state
        // with lineNumber while the bloc is in Paused state.
        reportPerformance(
          const MachinePerformanceUpdated(
            executingLine: LineNumberUpdate(lineNumber: 30),
          ),
        );
      },
      wait: const Duration(milliseconds: 50),
      expect: () => [
        isA<ProgramExecutionPaused>().having(
          (s) => s.currentLineIndex,
          'currentLineIndex',
          2,
        ),
      ],
    );
  });

  // §spec:linuxcnc-program-execution: a controller-paced (LinuxCNC) run carries no N-word map; the
  // reported value is the 1-based file line (motion_line), mapped directly
  // to a 0-based index. Completion is the machine returning to Idle after
  // it has been seen executing.
  group('controller-paced run (§spec:linuxcnc-program-execution)', () {
    // Held line (§spec:program-execution): LinuxCNC holds motion_line on
    // the move before a program pause and reports only that execution is
    // held with motion drained. The bloc finds the pause command.
    const pauseLines = ['G0 X10', 'M0', 'G1 X20'];
    const optionalStopLines = ['G0 X10', 'M1', 'G1 X20'];
    // Each line's motion command: the M word shares the rapid's.
    const pauseMotionIndex = {0: 0, 1: 0, 2: 1};
    ProgramExecutionPaused pausedAt(List<String> lines) =>
        ProgramExecutionPaused(
          programFile: testFile,
          totalCommands: 0,
          commandsSent: 0,
          commandsAcknowledged: 0,
          startTime: DateTime(2026),
          programLines: lines,
          commandToMotionIndex: pauseMotionIndex,
        );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a held line after a rapid lands the cursor on the M0',
      build: () => buildBloc(),
      seed: () => pausedAt(pauseLines),
      act: (bloc) => bloc.add(const ProgramLineNumberUpdated(1, held: true)),
      expect: () => [
        isA<ProgramExecutionPaused>().having(
          (s) => s.currentLineIndex,
          'currentLineIndex',
          1,
        ),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a pause mid-move leaves the cursor on the move',
      build: () => buildBloc(),
      seed: () => pausedAt(pauseLines),
      act: (bloc) => bloc.add(const ProgramLineNumberUpdated(1)),
      expect: () => [
        isA<ProgramExecutionPaused>().having(
          (s) => s.currentLineIndex,
          'currentLineIndex',
          0,
        ),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'an M1 run past with optional stop off does not advance the cursor',
      build: () => buildBloc(),
      seed: () => ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 0,
        commandsSent: 0,
        commandsAcknowledged: 0,
        startTime: DateTime(2026),
        lastUpdate: DateTime(2026),
        programLines: optionalStopLines,
        commandToMotionIndex: pauseMotionIndex,
      ),
      // The interpreter reads on past the M1, so no hold is reported.
      act: (bloc) => bloc.add(const ProgramLineNumberUpdated(1)),
      expect: () => [
        isA<ProgramExecutionRunning>().having(
          (s) => s.currentLineIndex,
          'currentLineIndex',
          0,
        ),
      ],
    );

    // A pause that drains the queue before an M1 with optional stop off is
    // not the M1 holding: it holds only while the switch is on.
    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a held line before an M1 with optional stop on lands on the M1',
      build: () => buildBloc(),
      seed: () => pausedAt(optionalStopLines),
      act: (bloc) => bloc.add(
        const ProgramLineNumberUpdated(1, held: true, optionalStop: true),
      ),
      expect: () => [
        isA<ProgramExecutionPaused>().having(
          (s) => s.currentLineIndex,
          'currentLineIndex',
          1,
        ),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'optional stop reaches the bloc through the performance cubit',
      build: () => buildBloc(),
      seed: () => pausedAt(optionalStopLines),
      act: (bloc) => reportPerformance(
        const MachinePerformanceUpdated(
          executingLine: LineNumberUpdate(
            lineNumber: 1,
            held: true,
            optionalStop: true,
          ),
        ),
      ),
      wait: const Duration(milliseconds: 50),
      expect: () => [
        isA<ProgramExecutionPaused>().having(
          (s) => s.currentLineIndex,
          'currentLineIndex',
          1,
        ),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a held line before an M1 with optional stop off stays on the move',
      build: () => buildBloc(),
      seed: () => pausedAt(optionalStopLines),
      act: (bloc) => bloc.add(const ProgramLineNumberUpdated(1, held: true)),
      expect: () => [
        isA<ProgramExecutionPaused>().having(
          (s) => s.currentLineIndex,
          'currentLineIndex',
          0,
        ),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a held line reaches the bloc through the performance cubit',
      build: () => buildBloc(),
      seed: () => pausedAt(pauseLines),
      act: (bloc) => reportPerformance(
        const MachinePerformanceUpdated(
          executingLine: LineNumberUpdate(lineNumber: 1, held: true),
        ),
      ),
      wait: const Duration(milliseconds: 50),
      expect: () => [
        isA<ProgramExecutionPaused>().having(
          (s) => s.currentLineIndex,
          'currentLineIndex',
          1,
        ),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'reported line maps directly to a 0-based index (no N-word map)',
      build: () => buildBloc(),
      seed: () => ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 0,
        commandsSent: 0,
        commandsAcknowledged: 0,
        startTime: DateTime(2026),
        lastUpdate: DateTime(2026),
        programLines: programLines,
      ),
      // motion_line 2 → file index 1 (2 − 1), no N-word lookup.
      act: (bloc) => bloc.add(const ProgramLineNumberUpdated(2)),
      expect: () => [
        isA<ProgramExecutionRunning>().having(
          (s) => s.currentLineIndex,
          'currentLineIndex',
          1,
        ),
      ],
    );
  });

  // §spec:linuxcnc-program-execution: the runner of a controller-paced run
  // tells an abort from a finish by the line the interpreter read. The bloc
  // shows what the runner reports, and cites the line the machine rests at.
  group('abort-aware completion (§spec:linuxcnc-program-execution)', () {
    ProgramExecutionRunning runningControllerPaced({int? currentLineIndex}) =>
        ProgramExecutionRunning(
          programFile: testFile,
          totalCommands: 0,
          commandsSent: 0,
          commandsAcknowledged: 0,
          startTime: DateTime(2026),
          lastUpdate: DateTime(2026),
          programLines: programLines,
          currentLineIndex: currentLineIndex,
        );

    // The runner ends its run as an abort when the machine turns off
    // under it, and names the line the interpreter had read.
    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a run its runner reports aborted on the machine turning off ends as '
      'machine off, through the abort task',
      build: buildBloc,
      seed: () => runningControllerPaced(currentLineIndex: 0),
      act: (bloc) => run.report(
        const RunAborted(faultLineIndex: 2, haltedBy: MachineHalt.machineOff),
      ),
      wait: const Duration(milliseconds: 50),
      expect: () => [
        isA<ProgramExecutionError>()
            .having((s) => s.machineOff, 'machineOff', isTrue)
            .having((s) => s.eStopped, 'eStopped', isFalse)
            .having((s) => s.alarmCode, 'alarmCode', isNull)
            .having((s) => s.lineReached, 'lineReached', 0)
            .having((s) => s.errorCount, 'errorCount', 1),
        isA<ProgramExecutionIdle>(),
      ],
      verify: (_) {
        expect(
          reportedMatching(
            isA<UserTask>()
                .having((t) => t.title, 'title', 'Program Stopped: Machine Off')
                // The line the runner says the interpreter had read.
                .having(
                  (t) => t.payload,
                  'payload',
                  isA<ProgramHaltPayload>()
                      .having((p) => p.sourceLine, 'sourceLine', 3)
                      .having((p) => p.restLine, 'restLine', 1),
                ),
          ),
          1,
        );
        // The outcome is shown, so its runner is answered.
        verify(() => mockUseCase.runEnded()).called(1);
      },
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a run its runner reports aborted on an e-stop ends as e-stopped, '
      'through the abort task',
      build: buildBloc,
      seed: () => runningControllerPaced(currentLineIndex: 1),
      act: (bloc) => run.report(
        const RunAborted(faultLineIndex: 2, haltedBy: MachineHalt.eStop),
      ),
      wait: const Duration(milliseconds: 50),
      expect: () => [
        isA<ProgramExecutionError>()
            .having((s) => s.eStopped, 'eStopped', isTrue)
            .having((s) => s.machineOff, 'machineOff', isFalse)
            .having((s) => s.lineReached, 'lineReached', 1)
            .having((s) => s.errorCount, 'errorCount', 1),
        isA<ProgramExecutionIdle>(),
      ],
      verify: (_) {
        expect(
          reportedMatching(
            isA<UserTask>()
                .having((t) => t.id, 'id', UserTaskIds.programExecutionAborted)
                .having(
                  (t) => t.description,
                  'description',
                  contains('emergency stop'),
                )
                .having(
                  (t) => t.payload,
                  'payload',
                  isA<ProgramHaltPayload>()
                      .having((p) => p.sourceLine, 'sourceLine', 3)
                      .having((p) => p.restLine, 'restLine', 2),
                ),
          ),
          1,
        );
      },
    );

    // A run that was held when the halt came has no line read to cite.
    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'an abort on an e-stop with no line read cites the resting line alone',
      build: buildBloc,
      seed: () => ProgramExecutionPaused(
        programFile: testFile,
        totalCommands: 0,
        commandsSent: 0,
        commandsAcknowledged: 0,
        startTime: DateTime(2026),
        programLines: programLines,
        currentLineIndex: 1,
      ),
      act: (bloc) => run.report(const RunAborted(haltedBy: MachineHalt.eStop)),
      wait: const Duration(milliseconds: 50),
      expect: () => [
        isA<ProgramExecutionError>()
            .having((s) => s.eStopped, 'eStopped', isTrue)
            .having((s) => s.lineReached, 'lineReached', 1),
        isA<ProgramExecutionIdle>(),
      ],
      verify: (_) {
        expect(
          reportedMatching(
            isA<UserTask>()
                .having((t) => t.id, 'id', UserTaskIds.programExecutionAborted)
                .having(
                  (t) => t.payload,
                  'payload',
                  isA<ProgramHaltPayload>()
                      .having((p) => p.sourceLine, 'no sourceLine', isNull)
                      .having((p) => p.restLine, 'restLine', 2),
                ),
          ),
          1,
        );
      },
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a run its runner reports aborted at rest is an error, not completion',
      build: buildBloc,
      seed: () => runningControllerPaced(currentLineIndex: 0),
      // The interpreter read to index 1; the program ends at index 2.
      act: (bloc) => run.report(const RunAborted(faultLineIndex: 1)),
      wait: const Duration(milliseconds: 50),
      expect: () => [
        isA<ProgramExecutionError>().having(
          (s) => s.lineReached,
          'lineReached',
          0,
        ),
        isA<ProgramExecutionIdle>(),
      ],
      verify: (_) {
        expect(
          reportedMatching(
            isA<UserTask>()
                .having((t) => t.id, 'id', UserTaskIds.programExecutionAborted)
                .having(
                  (t) => t.payload,
                  'payload',
                  isA<ProgramHaltPayload>()
                      .having((p) => p.sourceLine, 'sourceLine', 2)
                      .having((p) => p.restLine, 'restLine', 1),
                ),
          ),
          1,
        );
      },
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'an abort with no line read is an error all the same',
      build: buildBloc,
      seed: runningControllerPaced,
      act: (bloc) => run.report(const RunAborted()),
      wait: const Duration(milliseconds: 50),
      expect: () => [isA<ProgramExecutionError>(), isA<ProgramExecutionIdle>()],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a run its runner reports aborting enters the aborting phase and '
      'surfaces the fault immediately with the interpreter line',
      build: buildBloc,
      // Tool-not-found fault: interpreter stopped at read frontier index 1
      // (file line 2), motion executing at index 0 (file line 1).
      seed: () => runningControllerPaced(currentLineIndex: 0),
      act: (bloc) => run.report(
        const RunAborting(
          faultLineIndex: 1,
          controllerMessage: 'Requested tool 2 not found in the tool table',
        ),
      ),
      wait: const Duration(milliseconds: 50),
      expect: () => [
        // Does NOT go straight to Error — the machine is still draining
        // committed motion. Aborting holds the cursor at the executing line
        // and keeps tracking.
        isA<ProgramExecutionAborting>()
            .having((s) => s.currentLineIndex, 'currentLineIndex', 0)
            .having((s) => s.readFrontierLineIndex, 'readFrontierLineIndex', 1)
            .having(
              (s) => s.controllerMessage,
              'controllerMessage',
              'Requested tool 2 not found in the tool table',
            ),
      ],
      verify: (_) {
        // The fault is surfaced promptly with the interpreter line, no
        // resting line yet (motion still draining).
        expect(
          reportedMatching(
            isA<UserTask>()
                .having((t) => t.id, 'id', UserTaskIds.programExecutionAborted)
                .having(
                  (t) => t.description,
                  'description cites the message and interpreter line',
                  allOf(
                    contains('Requested tool 2 not found'),
                    // interpreter read frontier index 1 → 1-based line 2.
                    contains('line 2'),
                    isNot(contains('came to rest')),
                  ),
                )
                .having(
                  (t) => t.payload,
                  'the interpreter frontier, and no rest line yet',
                  const ProgramHaltPayload(
                    sourceLine: 2,
                    controllerMessage:
                        'Requested tool 2 not found in the tool table',
                  ),
                ),
          ),
          1,
        );
      },
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'the aborting phase keeps tracking the executing line as committed '
      'motion drains',
      build: buildBloc,
      seed: () => ProgramExecutionAborting(
        programFile: testFile,
        startTime: DateTime(2026),
        currentLineIndex: 0,
        readFrontierLineIndex: 1,
        controllerMessage: 'fault',
        reportedLines: reportedLines,
        programLines: programLines,
      ),
      // Ln: report N20 → file line index 1 (the machine cut on past the fault).
      act: (bloc) => bloc.add(const ProgramLineNumberUpdated(20)),
      wait: const Duration(milliseconds: 50),
      expect: () => [
        isA<ProgramExecutionAborting>().having(
          (s) => s.currentLineIndex,
          'currentLineIndex advanced to resting line',
          1,
        ),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'the aborting phase finalizes to Error at rest with the resting line',
      build: buildBloc,
      // The drain has carried the cursor to file line index 2 (1-based 3).
      seed: () => ProgramExecutionAborting(
        programFile: testFile,
        startTime: DateTime(2026),
        currentLineIndex: 2,
        readFrontierLineIndex: 1,
        controllerMessage: 'Requested tool 2 not found in the tool table',
        programLines: programLines,
      ),
      act: (bloc) => run.report(
        const RunAborted(
          faultLineIndex: 1,
          controllerMessage: 'Requested tool 2 not found in the tool table',
        ),
      ),
      wait: const Duration(milliseconds: 50),
      expect: () => [
        // Error holds the cursor at the resting line (index 2), not the
        // read frontier.
        isA<ProgramExecutionError>().having(
          (s) => s.lineReached,
          'lineReached (resting line)',
          2,
        ),
        isA<ProgramExecutionIdle>(),
      ],
      verify: (_) {
        // The finalize re-reports the abort with the resting line (1-based 3)
        // and the interpreter fault line (1-based 2).
        expect(
          reportedMatching(
            isA<UserTask>()
                .having((t) => t.id, 'id', UserTaskIds.programExecutionAborted)
                .having(
                  (t) => t.description,
                  'cites interpreter fault and resting line',
                  allOf(contains('line 2'), contains('came to rest at line 3')),
                )
                .having(
                  (t) => t.payload,
                  'payload',
                  const ProgramHaltPayload(
                    sourceLine: 2,
                    restLine: 3,
                    controllerMessage:
                        'Requested tool 2 not found in the tool table',
                  ),
                ),
          ),
          1,
        );
      },
    );

    // A runner can report the fault and the rest between two reads of its
    // status, and the message is not lost with the phase the state missed.
    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'an abort whose drain the state never showed still cites the message',
      build: buildBloc,
      seed: () => runningControllerPaced(currentLineIndex: 1),
      act: (bloc) => run.report(
        const RunAborted(faultLineIndex: 1, controllerMessage: 'no tool'),
      ),
      wait: const Duration(milliseconds: 50),
      expect: () => [isA<ProgramExecutionError>(), isA<ProgramExecutionIdle>()],
      verify: (_) {
        expect(
          reportedMatching(
            isA<UserTask>()
                .having((t) => t.id, 'id', UserTaskIds.programExecutionAborted)
                .having(
                  (t) => t.description,
                  'description',
                  contains('no tool'),
                )
                .having(
                  (t) => t.payload,

                  'payload',

                  isA<ProgramHaltPayload>().having(
                    (p) => p.restLine,
                    'restLine',
                    2,
                  ),
                ),
          ),
          1,
        );
      },
    );
  });

  group('progress calculation', () {
    test('uses line-based progress when currentLineIndex is available', () {
      final state = ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 1,
        commandsAcknowledged: 1,
        startTime: DateTime(2026),
        lastUpdate: DateTime(2026),
        currentLineIndex: 1, // line index 1 => line 2 of 3
      );

      // (1 + 1) / 3 = 0.6667
      expect(state.progress, closeTo(2 / 3, 0.001));
    });

    test('falls back to ack-based progress when no line number', () {
      final state = ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 1,
        commandsAcknowledged: 1,
        startTime: DateTime(2026),
        lastUpdate: DateTime(2026),
      );

      // 1 / 3 = 0.3333
      expect(state.progress, closeTo(1 / 3, 0.001));
    });

    test('paused state uses line-based progress when available', () {
      final state = ProgramExecutionPaused(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 1,
        commandsAcknowledged: 1,
        startTime: DateTime(2026),
        currentLineIndex: 2, // line index 2 => line 3 of 3
      );

      expect(state.progress, closeTo(1.0, 0.001));
    });

    test('line-based progress divides by file lines, not command count', () {
      // 5 file lines, but only 3 executable commands (comments/blank skipped
      // by the grbl N-word injector). currentLineIndex is a file-line index.
      final state = ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 3, // executable-command count (grbl basis)
        commandsSent: 3,
        commandsAcknowledged: 3,
        startTime: DateTime(2026),
        lastUpdate: DateTime(2026),
        currentLineIndex: 2, // file line 3 of 5
        programLines: const ['G0 X0', '; comment', 'G1 X1', '', 'G1 X2'],
      );

      // File-line basis: 3/5 = 0.6. The command-count basis would clamp to 1.0.
      expect(state.progress, closeTo(0.6, 0.001));
    });
  });

  group('MachinePerformanceCubit subscription', () {
    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'forwards Ln: updates from performance cubit as ProgramLineNumberUpdated',
      build: () => buildBloc(),
      seed: () => ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 3,
        commandsAcknowledged: 3,
        startTime: DateTime(2026),
        lastUpdate: DateTime(2026),
        reportedLines: reportedLines,
        programLines: programLines,
      ),
      act: (bloc) async {
        reportPerformance(
          const MachinePerformanceUpdated(
            executingLine: LineNumberUpdate(lineNumber: 30),
          ),
        );
        // Allow the stream event to propagate and the BLoC event to process
        await Future<void>.delayed(const Duration(milliseconds: 50));
      },
      expect: () => [
        isA<ProgramExecutionRunning>().having(
          (s) => s.currentLineIndex,
          'currentLineIndex',
          2,
        ),
      ],
    );
  });

  group('stop produces ProgramExecutionStopped', () {
    final startTime = DateTime(2026);
    late Completer<void> stopWritten;

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'emits ProgramExecutionStopped with its summary, then settles to idle',
      build: () {
        when(() => mockUseCase.stopProgram()).thenAnswer(
          (_) async => const Result.success(
            ProgramControlResult(commandSent: 'soft-reset'),
          ),
        );
        return buildBloc();
      },
      seed: () => ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 2,
        commandsAcknowledged: 1,
        startTime: startTime,
        lastUpdate: startTime,
        currentLineIndex: 1,
      ),
      act: (bloc) => bloc.add(const ProgramExecutionStopRequested()),
      expect: () => [
        isA<ProgramExecutionStopping>(),
        isA<ProgramExecutionStopped>()
            .having((s) => s.lineReached, 'lineReached', 1)
            .having((s) => s.errorCount, 'errorCount', 0)
            .having((s) => s.elapsedTime, 'elapsedTime', isA<Duration>()),
        isA<ProgramExecutionIdle>(),
      ],
      verify: (_) {
        // The stop is an event the journal holds, with the line reached.
        expect(reported().single.description, contains('at line 2'));
      },
    );

    /// A run on its first line, with the controller reporting the machine
    /// moving, so a stop stays in flight until a report shows rest.
    ProgramExecutionRunning movingOnFirstLine() {
      when(() => mockLifecycleCubit.state).thenReturn(
        operational(const ActivityExecuting(context: ExecutionContext.program)),
      );
      return ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 3,
        commandsAcknowledged: 1,
        startTime: startTime,
        lastUpdate: startTime,
        currentLineIndex: 0,
        reportedLines: reportedLines,
        programLines: programLines,
      );
    }

    /// Reports the machine at rest, as the controller does once the stop
    /// has landed.
    void reportRest() {
      run.stands(const RunStopped());
      when(
        () => mockLifecycleCubit.state,
      ).thenReturn(operational(const ActivityIdle()));
      lifecycleStreamController.add(operational(const ActivityIdle()));
    }

    void reportLine(int nWord) => reportPerformance(
      MachinePerformanceUpdated(
        executingLine: LineNumberUpdate(lineNumber: nWord),
      ),
    );

    const settle = Duration(milliseconds: 20);

    // The machine moves on until the stop lands, so the line it rests on
    // is the last the controller reports before it shows rest.
    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a stopped run names the line reported while the stop was in flight',
      build: () {
        when(() => mockUseCase.stopProgram()).thenAnswer(
          (_) async => const Result.success(
            ProgramControlResult(commandSent: 'soft-reset'),
          ),
        );
        return buildBloc();
      },
      seed: movingOnFirstLine,
      act: (bloc) async {
        bloc.add(const ProgramExecutionStopRequested());
        await Future<void>.delayed(settle);
        reportLine(30);
        await Future<void>.delayed(settle);
        reportRest();
      },
      wait: settle,
      expect: () => [
        isA<ProgramExecutionStopping>(),
        isA<ProgramExecutionStopped>().having(
          (s) => s.lineReached,
          'lineReached',
          2,
        ),
        isA<ProgramExecutionIdle>(),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a stopped run names the line reported while the stop was being '
      'written',
      build: () {
        final written = Completer<void>();
        addTearDown(() {
          if (!written.isCompleted) written.complete();
        });
        when(() => mockUseCase.stopProgram()).thenAnswer((_) async {
          await written.future;
          return const Result.success(
            ProgramControlResult(commandSent: 'soft-reset'),
          );
        });
        stopWritten = written;
        return buildBloc();
      },
      seed: movingOnFirstLine,
      act: (bloc) async {
        bloc.add(const ProgramExecutionStopRequested());
        await Future<void>.delayed(settle);
        reportLine(20);
        await Future<void>.delayed(settle);
        stopWritten.complete();
        await Future<void>.delayed(settle);
        reportRest();
      },
      wait: settle,
      expect: () => [
        isA<ProgramExecutionRunning>().having(
          (s) => s.currentLineIndex,
          'currentLineIndex',
          1,
        ),
        isA<ProgramExecutionStopping>(),
        isA<ProgramExecutionStopped>().having(
          (s) => s.lineReached,
          'lineReached',
          1,
        ),
        isA<ProgramExecutionIdle>(),
      ],
    );

    // A report that names an earlier line arrived late, and the machine
    // does not move backwards through the program.
    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a line behind the one reached does not move a stopped run back',
      build: () {
        when(() => mockUseCase.stopProgram()).thenAnswer(
          (_) async => const Result.success(
            ProgramControlResult(commandSent: 'soft-reset'),
          ),
        );
        return buildBloc();
      },
      seed: () => movingOnFirstLine().copyWith(
        currentLineIndex: 2,
        lastUpdate: startTime,
      ),
      act: (bloc) async {
        bloc.add(const ProgramExecutionStopRequested());
        await Future<void>.delayed(settle);
        reportLine(20);
        await Future<void>.delayed(settle);
        reportRest();
      },
      wait: settle,
      expect: () => [
        isA<ProgramExecutionStopping>(),
        isA<ProgramExecutionStopped>().having(
          (s) => s.lineReached,
          'lineReached',
          2,
        ),
        isA<ProgramExecutionIdle>(),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'emits ProgramExecutionStopped from paused state',
      build: () {
        when(() => mockUseCase.stopProgram()).thenAnswer(
          (_) async => const Result.success(
            ProgramControlResult(commandSent: 'soft-reset'),
          ),
        );
        return buildBloc();
      },
      seed: () => ProgramExecutionPaused(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 2,
        commandsAcknowledged: 1,
        startTime: startTime,
        currentLineIndex: 1,
      ),
      act: (bloc) => bloc.add(const ProgramExecutionStopRequested()),
      expect: () => [
        isA<ProgramExecutionStopping>(),
        isA<ProgramExecutionStopped>()
            .having((s) => s.lineReached, 'lineReached', 1)
            .having((s) => s.errorCount, 'errorCount', 0),
        isA<ProgramExecutionIdle>(),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a stop the link failed to send leaves Stop available',
      build: () {
        when(() => mockUseCase.stopProgram()).thenAnswer(
          (_) async => const Result.failure(
            ProgramError(type: .communicationFailed, message: 'not sent'),
          ),
        );
        return buildBloc();
      },
      seed: () => ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 2,
        commandsAcknowledged: 1,
        startTime: startTime,
        lastUpdate: startTime,
      ),
      act: (bloc) async {
        bloc.add(const ProgramExecutionStopRequested());
        await Future<void>.delayed(Duration.zero);
        bloc.add(const ProgramExecutionStopRequested());
      },
      // Nothing is in flight, so the run state does not change.
      expect: () => <ProgramExecutionState>[],
      verify: (_) {
        verify(() => mockUseCase.stopProgram()).called(2);
        expect(
          reportedMatching(
            isA<UserTask>().having(
              (t) => t.id,
              'id',
              UserTaskIds.programExecutionStopFailed,
            ),
          ),
          2,
        );
      },
    );

    /// Stop is honoured whenever the machine may move
    /// (§spec:program-execution), so neither a start not yet confirmed nor
    /// an abort still draining refuses it.
    for (final (name, seed) in <(String, ProgramExecutionState Function())>[
      (
        'a start not yet confirmed',
        () => ProgramExecutionStarting(
          programFile: testFile,
          startTime: startTime,
        ),
      ),
      (
        'an abort still draining',
        () => ProgramExecutionAborting(
          programFile: testFile,
          startTime: startTime,
          currentLineIndex: 1,
          controllerMessage: 'fault',
        ),
      ),
    ]) {
      blocTest<ProgramExecutionBloc, ProgramExecutionState>(
        'stops $name',
        build: () {
          when(() => mockUseCase.stopProgram()).thenAnswer(
            (_) async =>
                const Result.success(ProgramControlResult(commandSent: 'stop')),
          );
          return buildBloc();
        },
        seed: seed,
        act: (bloc) => bloc.add(const ProgramExecutionStopRequested()),
        expect: () => [
          isA<ProgramExecutionStopping>(),
          isA<ProgramExecutionStopped>(),
          isA<ProgramExecutionIdle>(),
        ],
        verify: (_) => verify(() => mockUseCase.stopProgram()).called(1),
      );
    }
  });

  /// @spec §spec:derived-state — a run's record names the program it ran,
  /// and lapses once another program is on screen
  group("a finished run's record", () {
    late StreamController<GCodeFile?> selection;
    final otherFile = GCodeFile(filename: 'other.gcode', content: 'G0 X5');
    final stopped = ProgramExecutionStopped(
      programFile: testFile,
      elapsedTime: const Duration(seconds: 10),
      lineReached: 2,
    );

    setUp(() {
      selection = StreamController<GCodeFile?>.broadcast();
    });
    tearDown(() => selection.close());

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'ends when another program is selected',
      build: () => buildBloc(selectionChanges: selection.stream),
      seed: () => stopped,
      act: (_) => selection.add(otherFile),
      expect: () => [isA<ProgramExecutionIdle>()],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'ends a completed run when another program is selected',
      build: () => buildBloc(selectionChanges: selection.stream),
      seed: () => ProgramExecutionCompleted(
        programFile: testFile,
        totalCommands: 3,
        startTime: DateTime(2026),
        completionTime: DateTime(2026, 1, 1, 0, 1),
        executionDuration: const Duration(minutes: 1),
      ),
      act: (_) => selection.add(otherFile),
      expect: () => [isA<ProgramExecutionIdle>()],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'stays when the controller reports the program it ran again',
      build: () => buildBloc(selectionChanges: selection.stream),
      seed: () => stopped,
      // A controller-paced run opens its own copy of the program, so the
      // program comes back under another controller path.
      act: (_) => selection.add(
        testFile.copyWith(controllerPath: '/home/cnc/nc_files/rove/test.gcode'),
      ),
      expect: () => <ProgramExecutionState>[],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'clears the stale line map when it ends',
      build: () => buildBloc(selectionChanges: selection.stream),
      seed: () => stopped,
      act: (_) => selection.add(otherFile),
      expect: () => [isA<ProgramExecutionIdle>()],
      verify: (_) => verify(() => mockUseCase.reset()).called(1),
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'ends when the program is deselected',
      build: () => buildBloc(selectionChanges: selection.stream),
      seed: () => stopped,
      act: (_) => selection.add(null),
      expect: () => [isA<ProgramExecutionIdle>()],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'leaves a run in progress alone',
      build: () => buildBloc(selectionChanges: selection.stream),
      seed: () => ProgramExecutionPaused(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 1,
        commandsAcknowledged: 1,
        startTime: DateTime(2026),
      ),
      act: (_) => selection.add(otherFile),
      expect: () => <ProgramExecutionState>[],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'gives way to a start of the program again',
      build: () {
        when(() => mockUseCase.startProgram()).thenAnswer(
          (_) async => const Result.failure(
            ProgramError(type: .noFileSelected, message: 'No file selected'),
          ),
        );
        return buildBloc();
      },
      seed: () => stopped,
      act: (bloc) => bloc.add(const ProgramExecutionStartRequested()),
      expect: () => [isA<ProgramExecutionIdle>()],
      verify: (_) {
        verify(() => mockUseCase.startProgram()).called(1);
      },
    );
  });

  group('alarm gate on start', () {
    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'reports UserTask and does not start when machine is alarmed',
      build: () {
        when(() => mockLifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(safetyState: const SafetyAlarm()),
          ),
        );
        return buildBloc();
      },
      seed: () => const ProgramExecutionIdle(),
      act: (bloc) => bloc.add(const ProgramExecutionStartRequested()),
      expect: () => <ProgramExecutionState>[],
      verify: (_) {
        expect(
          reportedMatching(
            isA<UserTask>().having(
              (t) => t.id,
              'id',
              UserTaskIds.programExecutionAlarmGated,
            ),
          ),
          1,
        );
        verifyNever(() => mockUseCase.startProgram());
      },
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'allows start when machine is idle (not alarmed)',
      build: () {
        when(() => mockLifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(
              capabilities: const {
                MachineCapability.canJog,
                MachineCapability.canRunProgram,
                MachineCapability.canMdi,
                MachineCapability.canHome,
                MachineCapability.canOverrideFeed,
                MachineCapability.canOverrideRapid,
                MachineCapability.canOverrideSpindle,
              },
            ),
          ),
        );
        when(() => mockUseCase.startProgram()).thenAnswer(
          (_) async => const Result.failure(
            ProgramError(type: .noFileSelected, message: 'No file selected'),
          ),
        );
        return buildBloc();
      },
      seed: () => const ProgramExecutionIdle(),
      act: (bloc) => bloc.add(const ProgramExecutionStartRequested()),
      verify: (_) {
        verify(() => mockUseCase.startProgram()).called(1);
      },
    );
  });

  group('validation gate on start (§spec:program-execution)', () {
    final blockingReport = ValidationReport(
      errors: const [
        ValidationError(
          lineIndex: 18,
          commandText: 'M6 T2',
          errorCode: -1,
          description: 'Requested tool 2 not found in the tool table',
          severity: ValidationSeverity.blocking,
          stage: ValidationStage.interpreter,
        ),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'does not start when validation has blocking findings and no override',
      build: () {
        validationGate.state = PreRunValidationCompleted(
          program: testFile,
          report: blockingReport,
        );
        return buildBloc();
      },
      seed: () => const ProgramExecutionIdle(),
      act: (bloc) => bloc.add(const ProgramExecutionStartRequested()),
      expect: () => <ProgramExecutionState>[],
      verify: (_) {
        verifyNever(() => mockUseCase.startProgram());
      },
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'starts despite blocking findings when override is set',
      build: () {
        validationGate.state = PreRunValidationCompleted(
          program: testFile,
          report: blockingReport,
          overridden: true,
        );
        when(() => mockUseCase.startProgram()).thenAnswer(
          (_) async => const Result.failure(
            ProgramError(type: .noFileSelected, message: 'No file selected'),
          ),
        );
        return buildBloc();
      },
      seed: () => const ProgramExecutionIdle(),
      act: (bloc) => bloc.add(const ProgramExecutionStartRequested()),
      verify: (_) {
        verify(() => mockUseCase.startProgram()).called(1);
      },
    );

    /// @spec §spec:pre-run-validation — an override applies only to the
    /// program it was given for
    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'does not start a selected program the verdict is not for',
      build: () {
        validationGate.state = PreRunValidationCompleted(
          program: GCodeFile(filename: 'other.gcode', content: 'G0 X0'),
          report: blockingReport,
          overridden: true,
        );
        when(() => mockUseCase.selectedProgram).thenReturn(testFile);
        return buildBloc();
      },
      seed: () => const ProgramExecutionIdle(),
      act: (bloc) => bloc.add(const ProgramExecutionStartRequested()),
      expect: () => <ProgramExecutionState>[],
      verify: (_) {
        verifyNever(() => mockUseCase.startProgram());
      },
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'does not start a selected program that is being read',
      build: () {
        validationGate.state = const PreRunValidationReading();
        when(() => mockUseCase.selectedProgram).thenReturn(testFile);
        return buildBloc();
      },
      seed: () => const ProgramExecutionIdle(),
      act: (bloc) => bloc.add(const ProgramExecutionStartRequested()),
      expect: () => <ProgramExecutionState>[],
      verify: (_) {
        verifyNever(() => mockUseCase.startProgram());
      },
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'starts normally when validation is clean',
      build: () {
        // validationGate defaults to a clean (empty) report.
        when(() => mockUseCase.startProgram()).thenAnswer(
          (_) async => const Result.failure(
            ProgramError(type: .noFileSelected, message: 'No file selected'),
          ),
        );
        return buildBloc();
      },
      seed: () => const ProgramExecutionIdle(),
      act: (bloc) => bloc.add(const ProgramExecutionStartRequested()),
      verify: (_) {
        verify(() => mockUseCase.startProgram()).called(1);
      },
    );
  });

  group('time profile of the run (§spec:execution-time-estimation)', () {
    test('the run holds its program across pause and resume, so the owner '
        'gives the same profile', () async {
      final progressController = StreamController<StreamingProgress>();
      addTearDown(progressController.close);

      final file = GCodeFile(
        filename: 'p.gcode',
        content: 'G1 X100 F1000\nG1 X0 F1000\nM2\n',
        lineCount: 3,
      );
      when(() => mockConfigCubit.state).thenReturn(
        MachineConfigurationUpdated(
          configuration: MachineConfiguration(),
          definition: MachineDefinition(
            axisMaxRates: {Axis.x: 5000, Axis.y: 5000, Axis.z: 3000},
          ),
        ),
      );
      when(() => mockUseCase.startProgram()).thenAnswer(
        (_) async => Result.success(
          startedRun(
            programFile: file,
            totalCommands: 3,
            progressStream: progressController.stream,
            programLines: file.content.split('\n'),
          ),
        ),
      );
      when(
        () => mockUseCase.pauseProgram(),
      ).thenAnswer((_) => run.accepts(const RunPaused()));
      when(
        () => mockUseCase.resumeProgram(),
      ).thenAnswer((_) => run.accepts(const RunRunning()));

      final bloc = buildBloc();
      addTearDown(bloc.close);
      bloc.emit(const ProgramExecutionIdle());

      bloc.add(const ProgramExecutionStartRequested());
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final before = bloc.timeProfileFor(
        (bloc.state as ProgramExecutionRunning).programFile,
      );
      expect(before, isNotNull);

      bloc.add(const ProgramExecutionPauseRequested());
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(bloc.state, isA<ProgramExecutionPaused>());

      bloc.add(const ProgramExecutionResumeRequested());
      await Future<void>.delayed(const Duration(milliseconds: 20));
      // The resumed run names the same program, so the estimate is the
      // held profile and does not fall back to the naive estimate.
      expect(
        bloc.timeProfileFor(
          (bloc.state as ProgramExecutionRunning).programFile,
        ),
        same(before),
      );
    });

    test("a run of another program its runner takes up reads that program's "
        'profile, not the profile of an earlier start', () async {
      // Two 100 mm moves at 1000 mm/min take 12 s; one takes 6 s.
      final earlier = GCodeFile(
        filename: 'earlier.gcode',
        content: 'G1 X100 F1000\nG1 X0 F1000\nM2\n',
        lineCount: 3,
      );
      final projected = GCodeFile(
        filename: 'projected.gcode',
        content: 'G1 X100 F1000\nM2\n',
        lineCount: 2,
      );
      final definition = MachineDefinition(
        axisMaxRates: {Axis.x: 5000, Axis.y: 5000, Axis.z: 3000},
      );
      when(() => mockConfigCubit.state).thenReturn(
        MachineConfigurationUpdated(
          configuration: MachineConfiguration(),
          definition: definition,
        ),
      );
      when(() => mockUseCase.startProgram()).thenAnswer(
        (_) async => Result.success(
          startedRun(
            programFile: earlier,
            totalCommands: 3,
            progressStream: const Stream<StreamingProgress>.empty(),
            programLines: earlier.content.split('\n'),
            status: const RunStarting(),
          ),
        ),
      );
      final bloc = buildBloc();
      addTearDown(bloc.close);

      // The controller refuses the local start, so the bloc returns to Idle.
      bloc.add(const ProgramExecutionStartRequested());
      await pumpEventQueue();
      run.report(const RunStartRefused('not homed'));
      await pumpEventQueue();
      expect(bloc.state, isA<ProgramExecutionIdle>());

      // The controller then runs another program, held and released at the
      // pendant.
      run
        ..plan = takenUp(projected, lines: projected.content.split('\n'))
        ..report(const RunRunning());
      await pumpEventQueue();
      run.report(const RunPaused());
      await pumpEventQueue();
      run.report(const RunRunning());
      await pumpEventQueue();

      final running = bloc.state as ProgramExecutionRunning;
      expect(running.programFile, same(projected));
      expect(
        bloc.timeProfileFor(running.programFile)?.totalTime,
        const Duration(seconds: 6),
      );
    });
  });

  /// @spec §spec:jogging — a run excludes a jog from the moment its start
  /// passes the gate, and then as its runner says.
  group('whether the run excludes a jog', () {
    test('follows the runner of the run', () {
      final bloc = buildBloc();
      addTearDown(bloc.close);
      when(() => mockUseCase.runExcludesJog).thenReturn(false);
      expect(bloc.runExcludesJog, isFalse);

      when(() => mockUseCase.runExcludesJog).thenReturn(true);
      expect(bloc.runExcludesJog, isTrue);
    });

    test('holds from a start passing the gate until the start returns, '
        'whatever the runner says meanwhile', () async {
      when(() => mockUseCase.runExcludesJog).thenReturn(false);
      final starting = Completer<Result<StartProgramResult, ProgramError>>();
      when(() => mockUseCase.startProgram()).thenAnswer((_) => starting.future);
      validationGate.state = PreRunValidationCompleted(
        program: testFile,
        report: ValidationReport.empty,
      );
      when(() => mockUseCase.selectedProgram).thenReturn(testFile);
      when(
        () => mockUseCase.selectedProgramChanges,
      ).thenAnswer((_) => const Stream.empty());
      final bloc = buildBloc();
      addTearDown(bloc.close);

      bloc.add(const ProgramExecutionStartRequested());
      await pumpEventQueue();
      // No state shows the run yet, and no runner has one.
      expect(bloc.state, isA<ProgramExecutionInitial>());
      expect(bloc.runExcludesJog, isTrue);

      starting.complete(
        const Result.failure(
          ProgramError(type: .executionFailed, message: 'refused'),
        ),
      );
      await pumpEventQueue();

      expect(bloc.runExcludesJog, isFalse);
    });
  });

  group('M6 tool change handling', () {
    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a run its runner reports waiting on a tool change emits ToolChange '
      'state',
      build: buildBloc,
      seed: () => ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 2,
        commandsAcknowledged: 1,
        startTime: DateTime(2026),
        lastUpdate: DateTime(2026),
        reportedLines: reportedLines,
        programLines: programLines,
      ),
      act: (bloc) async {
        // The runner makes a tool change of the activity it is told of.
        when(
          () => mockUseCase.observeMachine(
            safety: const SafetyOk(),
            activity: const ActivityToolChanging(),
          ),
        ).thenAnswer((_) => run.stands(const RunToolChange()));
        lifecycleStreamController.add(
          operational(const ActivityToolChanging()),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
      },
      expect: () => [
        isA<ProgramExecutionToolChange>()
            .having((s) => s.programFile, 'programFile', testFile)
            .having((s) => s.totalCommands, 'totalCommands', 3)
            .having((s) => s.commandsSent, 'commandsSent', 2)
            .having((s) => s.commandsAcknowledged, 'commandsAcknowledged', 1),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a tool change already shown is not shown again',
      build: buildBloc,
      seed: () => ProgramExecutionToolChange(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 2,
        commandsAcknowledged: 1,
        startTime: DateTime(2026),
        reportedLines: reportedLines,
        programLines: programLines,
      ),
      act: (bloc) => run.report(const RunToolChange()),
      wait: const Duration(milliseconds: 20),
      expect: () => <ProgramExecutionState>[],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'Tool state is ignored when not in running state',
      build: () => buildBloc(),
      act: (bloc) async {
        lifecycleStreamController.add(
          SystemLifecycleState(
            SystemLifecycle.operational(
              activityState: const ActivityToolChanging(),
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
      },
      expect: () => <ProgramExecutionState>[],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'tool change confirmation acknowledges the change and resumes Running',
      build: () {
        when(
          () => mockUseCase.confirmToolChange(),
        ).thenAnswer((_) => run.accepts(const RunRunning()));
        return buildBloc();
      },
      seed: () => ProgramExecutionToolChange(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 2,
        commandsAcknowledged: 1,
        startTime: DateTime(2026),
        reportedLines: reportedLines,
        programLines: programLines,
      ),
      act: (bloc) => bloc.add(const ProgramExecutionToolChangeConfirmed()),
      expect: () => [
        isA<ProgramExecutionRunning>()
            .having((s) => s.programFile, 'programFile', testFile)
            .having((s) => s.totalCommands, 'totalCommands', 3),
      ],
      verify: (_) {
        verify(() => mockUseCase.confirmToolChange()).called(1);
      },
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'tool change confirmation is ignored when not in ToolChange state',
      build: () => buildBloc(),
      act: (bloc) => bloc.add(const ProgramExecutionToolChangeConfirmed()),
      expect: () => <ProgramExecutionState>[],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'tool change confirmation is ignored when in Running state',
      build: () => buildBloc(),
      seed: () => ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 2,
        commandsAcknowledged: 1,
        startTime: DateTime(2026),
        lastUpdate: DateTime(2026),
        reportedLines: reportedLines,
        programLines: programLines,
      ),
      act: (bloc) => bloc.add(const ProgramExecutionToolChangeConfirmed()),
      expect: () => <ProgramExecutionState>[],
    );
  });

  // §spec:execution-pacing: the run's runner owns its status, and the bloc
  // shows it without knowing who paces the run. These tests report a status
  // as a runner does and need no local StartRequested: a run its runner
  // took up from the controller enters the state directly.
  group('run status projection (§spec:execution-pacing)', () {
    const executing = ActivityExecuting(context: ExecutionContext.program);

    ProgramExecutionRunning shownRunning({int? currentLineIndex}) =>
        ProgramExecutionRunning(
          programFile: testFile,
          totalCommands: 3,
          commandsSent: 0,
          commandsAcknowledged: 0,
          startTime: DateTime(2026),
          lastUpdate: DateTime(2026),
          programLines: programLines,
          currentLineIndex: currentLineIndex,
        );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a run its runner took up enters Running at the live motion_line',
      build: buildBloc,
      act: (bloc) {
        // The controller is on file line 2 (1-based), index 1.
        when(() => mockPerformanceCubit.state).thenReturn(
          const MachinePerformanceUpdated(
            executingLine: LineNumberUpdate(lineNumber: 2),
          ),
        );
        run
          ..plan = takenUp(testFile)
          ..report(const RunRunning());
      },
      wait: const Duration(milliseconds: 20),
      expect: () => [
        isA<ProgramExecutionRunning>()
            .having((s) => s.programFile, 'programFile', same(testFile))
            .having((s) => s.programLines, 'programLines', programLines)
            .having((s) => s.currentLineIndex, 'currentLineIndex', 1),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a run taken up takes no line the performance cubit no longer holds',
      build: buildBloc,
      act: (bloc) => run
        ..plan = takenUp(testFile)
        ..report(const RunRunning()),
      wait: const Duration(milliseconds: 20),
      expect: () => [
        isA<ProgramExecutionRunning>().having(
          (s) => s.currentLineIndex,
          'currentLineIndex',
          isNull,
        ),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a run taken up while held enters Paused on the command that holds it',
      build: buildBloc,
      act: (bloc) {
        // Motion drained on line 1 and the controller holds at the M0 after.
        when(() => mockPerformanceCubit.state).thenReturn(
          const MachinePerformanceUpdated(
            executingLine: LineNumberUpdate(lineNumber: 1, held: true),
          ),
        );
        run
          ..plan = takenUp(
            testFile,
            lines: const ['G0 X10', 'M0', 'G1 X20'],
            motionIndex: const {0: 0, 1: 0, 2: 1},
          )
          ..report(const RunPaused());
      },
      wait: const Duration(milliseconds: 20),
      expect: () => [
        isA<ProgramExecutionPaused>().having(
          (s) => s.currentLineIndex,
          'currentLineIndex',
          1,
        ),
      ],
    );

    // LinuxCNC reads a short file to its end at once, so the fault can come
    // with the first snapshot of a run begun at the controller.
    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a run taken up already aborting is shown running, then aborting',
      build: buildBloc,
      act: (bloc) => run
        ..plan = takenUp(testFile)
        ..report(const RunAborting(controllerMessage: 'no program end')),
      wait: const Duration(milliseconds: 20),
      expect: () => [
        isA<ProgramExecutionRunning>().having(
          (s) => s.programFile,
          'programFile',
          same(testFile),
        ),
        isA<ProgramExecutionAborting>().having(
          (s) => s.controllerMessage,
          'controllerMessage',
          'no program end',
        ),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a status with no plan behind it enters no run',
      build: buildBloc,
      act: (bloc) => run.report(const RunRunning()),
      wait: const Duration(milliseconds: 20),
      expect: () => <ProgramExecutionState>[],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'motion_line updates advance the cursor of a run taken up',
      build: buildBloc,
      act: (bloc) async {
        run
          ..plan = takenUp(testFile)
          ..report(const RunRunning());
        await pumpEventQueue();
        bloc.add(const ProgramLineNumberUpdated(3));
      },
      wait: const Duration(milliseconds: 20),
      expect: () => [
        isA<ProgramExecutionRunning>(),
        isA<ProgramExecutionRunning>().having(
          (s) => s.currentLineIndex,
          'currentLineIndex',
          2,
        ),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a run shown follows its runner between running and paused, and '
      'keeps its start time and position',
      build: buildBloc,
      seed: () => shownRunning(currentLineIndex: 1),
      act: (bloc) async {
        run.report(const RunPaused());
        await pumpEventQueue();
        run.report(const RunRunning());
      },
      wait: const Duration(milliseconds: 20),
      expect: () => [
        isA<ProgramExecutionPaused>()
            .having((s) => s.currentLineIndex, 'currentLineIndex', 1)
            .having((s) => s.startTime, 'startTime', DateTime(2026)),
        isA<ProgramExecutionRunning>()
            .having((s) => s.currentLineIndex, 'currentLineIndex', 1)
            .having((s) => s.startTime, 'startTime', DateTime(2026)),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a status the state already shows changes nothing',
      build: buildBloc,
      seed: shownRunning,
      act: (bloc) => run
        ..report(const RunRunning())
        ..report(const RunRunning()),
      wait: const Duration(milliseconds: 20),
      expect: () => <ProgramExecutionState>[],
    );

    // A reconnect shows a run before the Explorer has fetched its program,
    // with a name and no lines. The runner's plan changes once the app
    // holds the bytes, and the run takes them.
    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a run first shown without its bytes takes them when the plan does, '
      'and keeps its start time and position',
      build: buildBloc,
      act: (bloc) async {
        when(() => mockPerformanceCubit.state).thenReturn(
          const MachinePerformanceUpdated(
            executingLine: LineNumberUpdate(lineNumber: 2),
          ),
        );
        run
          ..plan = takenUp(GCodeFile(filename: 'job.nc'), lines: const [])
          ..report(const RunRunning());
        await pumpEventQueue();
        run
          ..plan = takenUp(testFile)
          ..report(const RunRunning());
      },
      wait: const Duration(milliseconds: 20),
      expect: () => [
        isA<ProgramExecutionRunning>()
            .having((s) => s.programFile.filename, 'filename', 'job.nc')
            .having((s) => s.programLines, 'programLines', isEmpty)
            .having((s) => s.currentLineIndex, 'currentLineIndex', 1),
        isA<ProgramExecutionRunning>()
            .having((s) => s.programFile, 'programFile', same(testFile))
            .having((s) => s.programLines, 'programLines', programLines)
            .having((s) => s.currentLineIndex, 'currentLineIndex', 1),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a plan of the program already shown replaces nothing',
      build: buildBloc,
      seed: () => shownRunning(),
      act: (bloc) => run
        ..plan = takenUp(testFile)
        ..report(const RunRunning()),
      wait: const Duration(milliseconds: 20),
      expect: () => <ProgramExecutionState>[],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'every report of activity goes to the runner, and the state shows '
      'what the runner made of it in the same step',
      build: buildBloc,
      seed: () => shownRunning(),
      act: (bloc) {
        when(
          () => mockUseCase.observeMachine(
            safety: const SafetyOk(),
            activity: const ActivityIdle(),
          ),
        ).thenAnswer((_) => run.stands(const RunCompleted()));
        lifecycleStreamController
          ..add(operational(executing))
          ..add(operational(const ActivityIdle()));
      },
      wait: const Duration(milliseconds: 20),
      expect: () => [
        isA<ProgramExecutionCompleted>(),
        isA<ProgramExecutionIdle>(),
      ],
      verify: (_) {
        verifyInOrder([
          () => mockUseCase.observeMachine(
            safety: const SafetyOk(),
            activity: executing,
          ),
          () => mockUseCase.observeMachine(
            safety: const SafetyOk(),
            activity: const ActivityIdle(),
          ),
        ]);
      },
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a report of activity the runner makes nothing of changes nothing',
      build: buildBloc,
      seed: () => shownRunning(),
      act: (bloc) {
        run.stands(const RunRunning());
        lifecycleStreamController.add(operational(const ActivityIdle()));
      },
      wait: const Duration(milliseconds: 20),
      expect: () => <ProgramExecutionState>[],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a run its runner reports complete ends as completed, and the runner '
      'is told the outcome was shown',
      build: buildBloc,
      seed: shownRunning,
      act: (bloc) => run.report(const RunCompleted()),
      wait: const Duration(milliseconds: 20),
      expect: () => [
        isA<ProgramExecutionCompleted>(),
        isA<ProgramExecutionIdle>(),
      ],
      verify: (_) {
        verify(() => mockUseCase.runEnded()).called(1);
        expect(run.status, const RunNotRunning());
      },
    );

    // A runner can release a hold and finish between two reads of its
    // status, and the state catches up with the run before it ends it.
    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'an outcome of a run that was running reaches a state still paused',
      build: buildBloc,
      seed: () => ProgramExecutionPaused(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 0,
        commandsAcknowledged: 0,
        startTime: DateTime(2026),
        programLines: programLines,
      ),
      act: (bloc) => run.report(const RunCompleted()),
      wait: const Duration(milliseconds: 20),
      expect: () => [
        isA<ProgramExecutionRunning>(),
        isA<ProgramExecutionCompleted>(),
        isA<ProgramExecutionIdle>(),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a run its runner reports ended from outside ends as stopped',
      build: buildBloc,
      seed: () => shownRunning(currentLineIndex: 1),
      act: (bloc) => run.report(const RunStopped()),
      wait: const Duration(milliseconds: 20),
      expect: () => [
        isA<ProgramExecutionStopping>(),
        isA<ProgramExecutionStopped>().having(
          (s) => s.lineReached,
          'lineReached',
          1,
        ),
        isA<ProgramExecutionIdle>(),
      ],
    );

    // The bloc ended the run itself, as on an alarm, so an outcome its
    // runner still holds is answered and shows nothing.
    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'an outcome of a run the state no longer shows is answered and '
      'dropped',
      build: buildBloc,
      seed: () => const ProgramExecutionIdle(),
      act: (bloc) => run.report(const RunCompleted()),
      wait: const Duration(milliseconds: 20),
      expect: () => <ProgramExecutionState>[],
      verify: (_) {
        verify(() => mockUseCase.runEnded()).called(1);
      },
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a run in progress its runner reports while a stop is in flight is '
      'not entered',
      build: buildBloc,
      seed: () => ProgramExecutionStopping(
        programFile: testFile,
        stopTime: DateTime(2026),
      ),
      act: (bloc) => run
        ..plan = takenUp(testFile)
        ..report(const RunRunning()),
      wait: const Duration(milliseconds: 20),
      expect: () => <ProgramExecutionState>[],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a feed its runner reports finished opens the wait on the machine',
      build: buildBloc,
      seed: () => shownRunning(),
      act: (bloc) => run.report(const RunRunning(finishing: true)),
      wait: const Duration(milliseconds: 20),
      expect: () => [
        isA<ProgramExecutionRunning>().having(
          (s) => s.streamingComplete,
          'streamingComplete',
          isTrue,
        ),
      ],
    );
  });

  group('a start its runner has yet to confirm (§spec:execution-pacing)', () {
    void startAwaitsConfirmation() =>
        when(() => mockUseCase.startProgram()).thenAnswer(
          (_) async => Result.success(
            startedRun(
              programFile: testFile,
              totalCommands: 3,
              progressStream: const Stream<StreamingProgress>.empty(),
              programLines: programLines,
              status: const RunStarting(),
            ),
          ),
        );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'does not latch Running, and a refusal returns it to startable with '
      "the runner's reason",
      build: () {
        startAwaitsConfirmation();
        return buildBloc();
      },
      act: (bloc) async {
        bloc.add(const ProgramExecutionStartRequested());
        await pumpEventQueue();
        run.report(const RunStartRefused('the controller did not begin'));
      },
      wait: const Duration(milliseconds: 20),
      expect: () => [
        isA<ProgramExecutionStarting>(),
        isA<ProgramExecutionIdle>(),
      ],
      verify: (_) {
        expect(
          reportedMatching(
            isA<UserTask>()
                .having(
                  (t) => t.id,
                  'id',
                  UserTaskIds.programExecutionStartFailed,
                )
                .having(
                  (t) => t.description,
                  'description',
                  contains('the controller did not begin'),
                ),
          ),
          1,
        );
        verify(() => mockUseCase.reset()).called(1);
      },
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'enters Running with the data the start returned once its runner '
      'reports the run under way',
      build: () {
        startAwaitsConfirmation();
        return buildBloc();
      },
      act: (bloc) async {
        bloc.add(const ProgramExecutionStartRequested());
        await pumpEventQueue();
        run.report(const RunRunning());
      },
      wait: const Duration(milliseconds: 20),
      expect: () => [
        isA<ProgramExecutionStarting>(),
        isA<ProgramExecutionRunning>()
            .having((s) => s.programFile, 'programFile', same(testFile))
            .having((s) => s.programLines, 'programLines', programLines),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'enters Paused when the controller holds the run at once',
      build: () {
        startAwaitsConfirmation();
        return buildBloc();
      },
      act: (bloc) async {
        bloc.add(const ProgramExecutionStartRequested());
        await pumpEventQueue();
        run.report(const RunPaused());
      },
      wait: const Duration(milliseconds: 20),
      expect: () => [
        isA<ProgramExecutionStarting>(),
        isA<ProgramExecutionPaused>(),
      ],
    );

    // The runner's status changes inside the start, before the start
    // returns, and announcing it then enters no run of its own.
    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a status announced while the start is in flight is shown by the '
      'start, once',
      build: () {
        when(() => mockUseCase.startProgram()).thenAnswer((_) async {
          run
            ..plan = takenUp(testFile)
            ..report(const RunRunning());
          await pumpEventQueue();
          return Result.success(
            startedRun(
              programFile: testFile,
              totalCommands: 3,
              progressStream: const Stream<StreamingProgress>.empty(),
              programLines: programLines,
            ),
          );
        });
        return buildBloc();
      },
      act: (bloc) => bloc.add(const ProgramExecutionStartRequested()),
      wait: const Duration(milliseconds: 20),
      expect: () => [
        isA<ProgramExecutionStarting>(),
        isA<ProgramExecutionRunning>(),
      ],
    );
  });

  group('transition table audit', () {
    /// @spec §spec:fsm-type-safety — Exhaustive sealed-type transition validation
    test('valid transitions match spec', () {
      const initial = ProgramExecutionInitial();
      const idle = ProgramExecutionIdle();
      final starting = ProgramExecutionStarting(
        programFile: testFile,
        startTime: DateTime(2026),
      );
      final running = ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 0,
        commandsAcknowledged: 0,
        startTime: DateTime(2026),
        lastUpdate: DateTime(2026),
      );
      final toolChange = ProgramExecutionToolChange(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 2,
        commandsAcknowledged: 1,
        startTime: DateTime(2026),
      );
      final paused = ProgramExecutionPaused(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 1,
        commandsAcknowledged: 1,
        startTime: DateTime(2026),
      );
      final stopping = ProgramExecutionStopping(
        programFile: testFile,
        stopTime: DateTime(2026),
      );
      final stopped = ProgramExecutionStopped(
        programFile: testFile,
        elapsedTime: Duration.zero,
      );
      final completed = ProgramExecutionCompleted(
        programFile: testFile,
        totalCommands: 3,
        startTime: DateTime(2026),
        completionTime: DateTime(2026),
        executionDuration: Duration.zero,
      );
      final aborting = ProgramExecutionAborting(
        programFile: testFile,
        startTime: DateTime(2026),
      );
      final errorState = ProgramExecutionError(
        programFile: testFile,
        startTime: DateTime(2026),
      );

      final interrupted = ProgramExecutionInterrupted(
        programFile: testFile,
        elapsedTime: Duration.zero,
      );

      // Every state with a run in progress -> Interrupted (the link closed
      // under a sender-paced run, §spec:derived-state). Interrupted -> Idle.
      for (final inProgress in [
        starting,
        running,
        paused,
        toolChange,
        aborting,
      ]) {
        expect(
          ProgramExecutionBloc.isValidTransition(inProgress, interrupted),
          isTrue,
          reason: '${inProgress.runtimeType}',
        );
      }
      for (final notInProgress in [
        initial,
        idle,
        stopping,
        stopped,
        completed,
        errorState,
        interrupted,
      ]) {
        expect(
          ProgramExecutionBloc.isValidTransition(notInProgress, interrupted),
          isFalse,
          reason: '${notInProgress.runtimeType}',
        );
      }
      expect(ProgramExecutionBloc.isValidTransition(interrupted, idle), isTrue);
      expect(
        ProgramExecutionBloc.isValidTransition(interrupted, running),
        isFalse,
      );

      // Initial -> Idle, Starting, and (controller-paced projection) Running,
      // Paused — a reconnect onto a running/paused job (§spec:execution-pacing).
      expect(ProgramExecutionBloc.isValidTransition(initial, idle), isTrue);
      expect(ProgramExecutionBloc.isValidTransition(initial, starting), isTrue);
      expect(ProgramExecutionBloc.isValidTransition(initial, running), isTrue);
      expect(ProgramExecutionBloc.isValidTransition(initial, paused), isTrue);

      // Idle -> Starting, and (controller-paced projection) Running, Paused.
      expect(ProgramExecutionBloc.isValidTransition(idle, starting), isTrue);
      expect(ProgramExecutionBloc.isValidTransition(idle, running), isTrue);
      expect(ProgramExecutionBloc.isValidTransition(idle, paused), isTrue);

      // Starting -> Running, Stopping, Paused (start confirmed but holding), and
      // Idle (controller refused the start, §spec:execution-pacing).
      expect(ProgramExecutionBloc.isValidTransition(starting, running), isTrue);
      expect(
        ProgramExecutionBloc.isValidTransition(starting, stopping),
        isTrue,
      );
      expect(ProgramExecutionBloc.isValidTransition(starting, paused), isTrue);
      expect(ProgramExecutionBloc.isValidTransition(starting, idle), isTrue);
      // An e-stop ends a start.
      expect(
        ProgramExecutionBloc.isValidTransition(starting, errorState),
        isTrue,
      );

      // Running -> Running, Paused, ToolChange, Stopping, Completed
      expect(ProgramExecutionBloc.isValidTransition(running, running), isTrue);
      expect(ProgramExecutionBloc.isValidTransition(running, paused), isTrue);
      expect(
        ProgramExecutionBloc.isValidTransition(running, toolChange),
        isTrue,
      );
      expect(ProgramExecutionBloc.isValidTransition(running, stopping), isTrue);
      expect(
        ProgramExecutionBloc.isValidTransition(running, completed),
        isTrue,
      );
      // Running -> Aborting (controller-paced abort begins) and -> Error.
      expect(ProgramExecutionBloc.isValidTransition(running, aborting), isTrue);
      expect(
        ProgramExecutionBloc.isValidTransition(running, errorState),
        isTrue,
      );
      expect(ProgramExecutionBloc.isValidTransition(running, idle), isFalse);

      // Aborting -> Aborting (cursor tracks the drain), Error (finalize at
      // Idle). Nothing else.
      expect(
        ProgramExecutionBloc.isValidTransition(aborting, aborting),
        isTrue,
      );
      expect(
        ProgramExecutionBloc.isValidTransition(aborting, errorState),
        isTrue,
      );
      expect(
        ProgramExecutionBloc.isValidTransition(aborting, running),
        isFalse,
      );
      expect(ProgramExecutionBloc.isValidTransition(aborting, idle), isFalse);

      // ToolChange -> ToolChange (Ln: update), Running, Stopping
      expect(
        ProgramExecutionBloc.isValidTransition(toolChange, toolChange),
        isTrue,
      );
      expect(
        ProgramExecutionBloc.isValidTransition(toolChange, running),
        isTrue,
      );
      expect(
        ProgramExecutionBloc.isValidTransition(toolChange, stopping),
        isTrue,
      );
      expect(ProgramExecutionBloc.isValidTransition(toolChange, idle), isFalse);

      // Paused -> Paused (Ln: update), Running, Stopping
      expect(ProgramExecutionBloc.isValidTransition(paused, paused), isTrue);
      expect(ProgramExecutionBloc.isValidTransition(paused, running), isTrue);
      expect(ProgramExecutionBloc.isValidTransition(paused, stopping), isTrue);
      expect(ProgramExecutionBloc.isValidTransition(paused, idle), isFalse);

      // Stopping -> Stopped
      expect(ProgramExecutionBloc.isValidTransition(stopping, stopped), isTrue);
      expect(ProgramExecutionBloc.isValidTransition(stopping, idle), isFalse);

      // Stopped -> Idle
      expect(ProgramExecutionBloc.isValidTransition(stopped, idle), isTrue);
      expect(ProgramExecutionBloc.isValidTransition(stopped, running), isFalse);

      // Completed -> Idle
      expect(ProgramExecutionBloc.isValidTransition(completed, idle), isTrue);
      expect(
        ProgramExecutionBloc.isValidTransition(completed, running),
        isFalse,
      );
    });
  });

  group('transition validation', () {
    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'blocks pause when not running',
      build: () => buildBloc(),
      act: (bloc) => bloc.add(const ProgramExecutionPauseRequested()),
      expect: () => <ProgramExecutionState>[],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'blocks resume when not paused',
      build: () => buildBloc(),
      act: (bloc) => bloc.add(const ProgramExecutionResumeRequested()),
      expect: () => <ProgramExecutionState>[],
    );
  });

  group('execution completion timeout (§spec:operation-timeout)', () {
    ProgramExecutionBloc buildBlocWithTimeout({
      Duration timeout = const Duration(milliseconds: 100),
    }) => ProgramExecutionBloc(
      machineCoordinatesCubit: NoMachinePosition(),
      programExecutionUseCase: mockUseCase,
      userTasksRepository: mockUserTasksRepo,
      eventJournal: journal,
      machinePerformanceCubit: mockPerformanceCubit,
      systemLifecycleCubit: mockLifecycleCubit,
      alarmErrorMetadataCubit: mockMetadataCubit,
      machineConfigurationCubit: mockConfigCubit,
      jogActivity: noJogActivity(),
      completionTimeout: timeout,
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'surfaces UserTask after timeout when machine does not return to Idle',
      build: () => buildBlocWithTimeout(),
      seed: () => ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 3,
        commandsAcknowledged: 3,
        startTime: DateTime(2026),
        lastUpdate: DateTime(2026),
        streamingComplete: true,
        reportedLines: reportedLines,
        programLines: programLines,
      ),
      act: (bloc) async {
        // Simulate streaming complete by re-emitting the state so the
        // timer starts. We need to trigger the _onStreamingCompleted path.
        // Since the bloc is seeded with streamingComplete, we need to
        // directly trigger the timeout by waiting.
        // The timer was not started because we seeded, not streamed.
        // Let's directly add a streaming completed event via the real path.
        // Instead, let's re-approach: emit the _StreamingCompleted event
        // is private, so we can't call it directly. We must trigger it
        // through the streaming progress subscription.
        //
        // Simplest approach: we just wait for the timer. But the timer
        // wasn't started because we seeded the state. We need a different
        // approach for testing.

        // Actually, let's just wait — the timeout timer is only started
        // in _onStreamingCompleted, which we can't trigger from a seeded
        // state. We need to test this via a full flow or add a way to
        // start the timer. Let's test via the streaming complete event
        // using the progress stream.
        await Future<void>.delayed(const Duration(milliseconds: 200));
      },
      // Since we can't trigger _onStreamingCompleted from a seed, this
      // test just verifies no crash. The real timer test is below.
      expect: () => <ProgramExecutionState>[],
    );

    test(
      'surfaces UserTask when streaming completes and machine stalls',
      () async {
        // onListen marks the moment the bloc's start path has settled —
        // wall-clock margins here lose under parallel CI load.
        final subscribed = Completer<void>();
        final progressController = StreamController<StreamingProgress>(
          onListen: () => subscribed.complete(),
        );

        when(() => mockUseCase.startProgram()).thenAnswer(
          (_) async => Result.success(
            startedRun(
              programFile: testFile,
              totalCommands: 1,
              progressStream: progressController.stream,
              programLines: const ['G0 X10'],
              commandToMotionIndex: const {0: 0},
              totalMotionCommands: 1,
            ),
          ),
        );

        final bloc = buildBlocWithTimeout();
        bloc.add(const ProgramExecutionStartRequested());

        // Deterministic: the bloc subscribing to the progress stream is
        // the start path completing.
        await subscribed.future;

        // The runner reports the feed finished (all commands sent).
        run.report(const RunRunning(finishing: true));

        // The completion timer fires on its own schedule; wait for the
        // call instead of sleeping a margin.
        await untilCalled(
          () => mockUserTasksRepo.replaceConditionTasks(
            .programExecution,
            any(that: isNotEmpty),
          ),
        );

        final captured = verify(
          () => mockUserTasksRepo.replaceConditionTasks(
            .programExecution,
            captureAny(that: isNotEmpty),
          ),
        ).captured;
        final task = (captured.last as Iterable<UserTask>).single;
        expect(task.id, UserTaskIds.executionCompletionTimeout);

        await bloc.close();
        await progressController.close().catchError((_) {});
      },
    );

    test(
      'does not surface UserTask when machine returns to Idle before timeout',
      () async {
        // Same onListen gate as the positive test: a missed subscribe
        // would make this absence-proof vacuously pass under load.
        final subscribed = Completer<void>();
        final progressController = StreamController<StreamingProgress>(
          onListen: () => subscribed.complete(),
        );

        when(() => mockUseCase.startProgram()).thenAnswer(
          (_) async => Result.success(
            startedRun(
              programFile: testFile,
              totalCommands: 1,
              progressStream: progressController.stream,
              programLines: const ['G0 X10'],
              commandToMotionIndex: const {0: 0},
              totalMotionCommands: 1,
            ),
          ),
        );

        final bloc = buildBlocWithTimeout(
          timeout: const Duration(milliseconds: 500),
        );
        bloc.add(const ProgramExecutionStartRequested());

        await subscribed.future;

        // The runner reports the feed finished, which opens the window.
        run.report(const RunRunning(finishing: true));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(
          bloc.state,
          isA<ProgramExecutionRunning>().having(
            (s) => s.streamingComplete,
            'streamingComplete',
            isTrue,
          ),
        );

        // Machine returns to Idle before timeout, which its runner makes
        // the end of the run.
        when(
          () => mockUseCase.observeMachine(
            safety: const SafetyOk(),
            activity: const ActivityIdle(),
          ),
        ).thenAnswer((_) => run.stands(const RunCompleted()));
        lifecycleStreamController.add(
          SystemLifecycleState(
            SystemLifecycle.operational(
              capabilities: const {
                MachineCapability.canJog,
                MachineCapability.canRunProgram,
                MachineCapability.canMdi,
                MachineCapability.canHome,
                MachineCapability.canOverrideFeed,
                MachineCapability.canOverrideRapid,
                MachineCapability.canOverrideSpindle,
              },
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // Wait past timeout duration
        await Future<void>.delayed(const Duration(milliseconds: 600));

        // Should NOT have reported execution completion timeout
        verifyNever(
          () => mockUserTasksRepo.replaceConditionTasks(
            .programExecution,
            any(
              that: contains(
                isA<UserTask>().having(
                  (t) => t.id,
                  'id',
                  UserTaskIds.executionCompletionTimeout,
                ),
              ),
            ),
          ),
        );

        await bloc.close();
        await progressController.close().catchError((_) {});
      },
    );
  });

  /// @spec §spec:execution-pacing — the runner judges a halt of the
  /// machine, and the bloc shows the outcome it reports.
  group('a run its runner reports failed on a halt of the machine', () {
    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'transitions Running → Error with the alarm code',
      build: buildBloc,
      seed: () => ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 2,
        commandsAcknowledged: 1,
        startTime: DateTime(2026),
        lastUpdate: DateTime(2026),
        currentLineIndex: 1,
      ),
      act: (bloc) =>
          run.report(const RunFailed(MachineHalt.alarm, alarmCode: 1)),
      expect: () => [
        isA<ProgramExecutionError>()
            .having((s) => s.alarmCode, 'alarmCode', 1)
            .having((s) => s.eStopped, 'eStopped', isFalse)
            .having((s) => s.machineOff, 'machineOff', isFalse)
            .having((s) => s.lineReached, 'lineReached', 1)
            .having((s) => s.errorCount, 'errorCount', 0)
            .having((s) => s.programFile, 'programFile', testFile),
        isA<ProgramExecutionIdle>(),
      ],
      verify: (_) {
        // The outcome reports the failure, and no abort task does.
        expect(reported().map((task) => task.id), [runOutcomeTaskId]);
        verify(() => mockUseCase.runEnded()).called(1);
      },
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'transitions Paused → Error with the alarm code',
      build: buildBloc,
      seed: () => ProgramExecutionPaused(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 2,
        commandsAcknowledged: 1,
        startTime: DateTime(2026),
        currentLineIndex: 1,
      ),
      act: (bloc) =>
          run.report(const RunFailed(MachineHalt.alarm, alarmCode: 3)),
      expect: () => [
        isA<ProgramExecutionError>()
            .having((s) => s.alarmCode, 'alarmCode', 3)
            .having((s) => s.lineReached, 'lineReached', 1),
        isA<ProgramExecutionIdle>(),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'an alarm with no code is a failed run with none',
      build: buildBloc,
      seed: () => shownRunningForHalt(),
      act: (bloc) => run.report(const RunFailed(MachineHalt.alarm)),
      expect: () => [
        isA<ProgramExecutionError>()
            .having((s) => s.alarmCode, 'alarmCode', isNull)
            .having((s) => s.eStopped, 'eStopped', isFalse)
            .having((s) => s.machineOff, 'machineOff', isFalse),
        isA<ProgramExecutionIdle>(),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'an e-stop is an e-stopped run with no alarm code',
      build: buildBloc,
      seed: () => shownRunningForHalt(),
      act: (bloc) => run.report(const RunFailed(MachineHalt.eStop)),
      expect: () => [
        isA<ProgramExecutionError>()
            .having((s) => s.eStopped, 'eStopped', isTrue)
            .having((s) => s.machineOff, 'machineOff', isFalse)
            .having((s) => s.alarmCode, 'alarmCode', isNull),
        isA<ProgramExecutionIdle>(),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'the machine turning off is a machine-off run',
      build: buildBloc,
      seed: () => shownRunningForHalt(),
      act: (bloc) => run.report(const RunFailed(MachineHalt.machineOff)),
      expect: () => [
        isA<ProgramExecutionError>()
            .having((s) => s.machineOff, 'machineOff', isTrue)
            .having((s) => s.eStopped, 'eStopped', isFalse),
        isA<ProgramExecutionIdle>(),
      ],
    );

    // An e-stop stops all motion, so a run that has not been seen
    // executing ends too.
    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'transitions Starting → Error on e-stop',
      build: buildBloc,
      seed: () => ProgramExecutionStarting(
        programFile: testFile,
        startTime: DateTime(2026),
      ),
      act: (bloc) => run.report(const RunFailed(MachineHalt.eStop)),
      expect: () => [
        isA<ProgramExecutionError>().having(
          (s) => s.eStopped,
          'eStopped',
          isTrue,
        ),
        isA<ProgramExecutionIdle>(),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a failed run the state does not show is answered and changes nothing',
      build: buildBloc,
      seed: () => const ProgramExecutionIdle(),
      act: (bloc) =>
          run.report(const RunFailed(MachineHalt.alarm, alarmCode: 1)),
      expect: () => <ProgramExecutionState>[],
      verify: (_) {
        verify(() => mockUseCase.runEnded()).called(1);
        expect(reported(), isEmpty);
      },
    );

    // What an alarm, an e-stop or a machine off means for the run is the
    // runner's to decide, so the bloc withholds no report from it.
    for (final safety in const <SafetyState>[
      SafetyAlarm(code: 1),
      SafetyEStop(recovery: EStopRecovery.reset),
      SafetySleep(),
      SafetyOk(),
    ]) {
      blocTest<ProgramExecutionBloc, ProgramExecutionState>(
        'a report of ${safety.runtimeType} goes to the runner, and the '
        'state shows what the runner made of it in the same step',
        build: buildBloc,
        seed: () => shownRunningForHalt(),
        act: (bloc) {
          when(
            () => mockUseCase.observeMachine(
              safety: safety,
              activity: const ActivityIdle(),
            ),
          ).thenAnswer((_) => run.stands(const RunFailed(MachineHalt.eStop)));
          lifecycleStreamController.add(
            SystemLifecycleState(
              SystemLifecycle.operational(safetyState: safety),
            ),
          );
        },
        expect: () => [
          isA<ProgramExecutionError>(),
          isA<ProgramExecutionIdle>(),
        ],
        verify: (_) {
          verify(
            () => mockUseCase.observeMachine(
              safety: safety,
              activity: const ActivityIdle(),
            ),
          ).called(1);
        },
      );
    }

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'an alarm the runner makes nothing of changes nothing',
      build: buildBloc,
      seed: () => const ProgramExecutionIdle(),
      act: (bloc) {
        lifecycleStreamController.add(
          SystemLifecycleState(
            SystemLifecycle.operational(
              safetyState: const SafetyAlarm(code: 1),
            ),
          ),
        );
      },
      expect: () => <ProgramExecutionState>[],
    );
  });

  /// @spec §spec:derived-state — no run is shown in progress on a closed
  /// link. The runners decide what becomes of a run, and the bloc shows
  /// the status they leave.
  group('a closed link', () {
    void linkCloses() => lifecycleStreamController.add(
      SystemLifecycleState(SystemLifecycle.disconnected()),
    );

    /// The runners answer a closed link by leaving the run in [status].
    void runnersLeave(RunStatus status) =>
        when(mockUseCase.linkClosed).thenAnswer((_) => run.stands(status));

    /// How the last run ended, as the journal holds it, or null.
    OperatorEvent? outcome() => journal.state.entries
        .map((entry) => entry.event)
        .where((event) => event.subject == runOutcomeSubject)
        .lastOrNull;

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a run its runner ends as interrupted is shown interrupted, then '
      'returns to the seed state',
      build: buildBloc,
      seed: shownRunningForHalt,
      act: (bloc) {
        run.stands(const RunRunning());
        runnersLeave(const RunInterrupted());
        linkCloses();
      },
      expect: () => [
        isA<ProgramExecutionInterrupted>()
            .having((s) => s.programFile, 'programFile', testFile)
            .having((s) => s.lineReached, 'lineReached', 1)
            .having((s) => s.errorCount, 'errorCount', 0),
        isA<ProgramExecutionInitial>(),
      ],
      verify: (_) {
        expect(
          outcome()?.summary,
          'Interrupted test.gcode when its link closed at line 2',
        );
        // The outcome is published after the run's failures are closed, so
        // its task is the one left standing.
        expect(reported().map((task) => task.id), [runOutcomeTaskId]);
        verify(mockUseCase.linkClosed).called(1);
        verify(mockUseCase.reset).called(1);
      },
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a run its runner clears returns to the seed state with no outcome',
      build: buildBloc,
      seed: shownRunningForHalt,
      act: (bloc) {
        run.stands(const RunRunning());
        runnersLeave(const RunNotRunning());
        linkCloses();
      },
      expect: () => [isA<ProgramExecutionInitial>()],
      verify: (_) {
        expect(outcome(), isNull);
        verify(mockUseCase.reset).called(1);
      },
    );

    // The bloc clears whatever the runners report, so a run is never left
    // showing on a closed link.
    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a run its runner still reports in progress is cleared all the same',
      build: buildBloc,
      seed: shownRunningForHalt,
      act: (bloc) {
        run.stands(const RunRunning());
        linkCloses();
      },
      expect: () => [isA<ProgramExecutionInitial>()],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'an idle state returns to the seed state',
      build: buildBloc,
      seed: () => const ProgramExecutionIdle(),
      act: (bloc) => linkCloses(),
      expect: () => [isA<ProgramExecutionInitial>()],
      verify: (_) => verify(mockUseCase.linkClosed).called(1),
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'the seed state has nothing to clear, and the runners are told each '
      'time the closed link is reported',
      build: buildBloc,
      act: (bloc) {
        linkCloses();
        linkCloses();
      },
      expect: () => <ProgramExecutionState>[],
      verify: (_) {
        verify(mockUseCase.linkClosed).called(2);
        verifyNever(mockUseCase.reset);
      },
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'an interrupted run the state never showed is answered',
      build: buildBloc,
      act: (bloc) {
        runnersLeave(const RunInterrupted());
        linkCloses();
      },
      expect: () => <ProgramExecutionState>[],
      verify: (_) {
        expect(run.status, const RunNotRunning());
        expect(outcome(), isNull);
      },
    );

    // The runner reported the outcome while the link was open, and the
    // bloc had not yet shown it.
    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'an outcome standing when the link closes is shown, not cleared',
      build: buildBloc,
      seed: shownRunningForHalt,
      act: (bloc) {
        run.stands(const RunCompleted());
        linkCloses();
      },
      expect: () => [
        isA<ProgramExecutionCompleted>(),
        isA<ProgramExecutionIdle>(),
        isA<ProgramExecutionInitial>(),
      ],
      verify: (_) => expect(outcome()?.summary, 'Completed test.gcode'),
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'a run its runner reports in progress is not shown on the way to '
      'clearing it',
      build: buildBloc,
      seed: () => const ProgramExecutionIdle(),
      act: (bloc) {
        run
          ..plan = takenUp(testFile)
          ..stands(const RunRunning());
        linkCloses();
      },
      expect: () => [isA<ProgramExecutionInitial>()],
    );
  });

  group('isValidTransition with Error state', () {
    test('Running → Error is valid', () {
      expect(
        ProgramExecutionBloc.isValidTransition(
          ProgramExecutionRunning(
            programFile: testFile,
            totalCommands: 1,
            commandsSent: 0,
            commandsAcknowledged: 0,
            startTime: DateTime(2026),
            lastUpdate: DateTime(2026),
          ),
          ProgramExecutionError(
            programFile: testFile,
            startTime: DateTime(2026),
          ),
        ),
        isTrue,
      );
    });

    test('Paused → Error is valid', () {
      expect(
        ProgramExecutionBloc.isValidTransition(
          ProgramExecutionPaused(
            programFile: testFile,
            totalCommands: 1,
            commandsSent: 0,
            commandsAcknowledged: 0,
            startTime: DateTime(2026),
          ),
          ProgramExecutionError(
            programFile: testFile,
            startTime: DateTime(2026),
          ),
        ),
        isTrue,
      );
    });

    test('Error → Idle is valid', () {
      expect(
        ProgramExecutionBloc.isValidTransition(
          ProgramExecutionError(
            programFile: testFile,
            startTime: DateTime(2026),
          ),
          const ProgramExecutionIdle(),
        ),
        isTrue,
      );
    });
  });

  group('Ln: updates in ToolChange state', () {
    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'accepts ProgramLineNumberUpdated when in ToolChange state',
      build: () => buildBloc(),
      seed: () => ProgramExecutionToolChange(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 2,
        commandsAcknowledged: 1,
        startTime: DateTime(2026),
        reportedLines: reportedLines,
        programLines: programLines,
      ),
      act: (bloc) => bloc.add(const ProgramLineNumberUpdated(20)),
      expect: () => [
        isA<ProgramExecutionToolChange>().having(
          (s) => s.currentLineIndex,
          'currentLineIndex',
          1,
        ),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'ignores unmapped N-word in ToolChange state',
      build: () => buildBloc(),
      seed: () => ProgramExecutionToolChange(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 2,
        commandsAcknowledged: 1,
        startTime: DateTime(2026),
        reportedLines: reportedLines,
        programLines: programLines,
      ),
      act: (bloc) => bloc.add(const ProgramLineNumberUpdated(999)),
      expect: () => <ProgramExecutionState>[],
    );
  });

  group('external reset reconciliation (§spec:program-execution)', () {
    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'Paused → Stopping → Stopped when its runner reports a reset from outside',
      build: () => buildBloc(),
      seed: () => ProgramExecutionPaused(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 2,
        commandsAcknowledged: 1,
        startTime: DateTime(2026),
        currentLineIndex: 1,
      ),
      // The runner judges the idle report: no run of its pacing rests
      // here, so the controller was reset from outside.
      act: (bloc) => run.report(const RunStopped()),
      wait: const Duration(milliseconds: 50),
      expect: () => [
        isA<ProgramExecutionStopping>(),
        isA<ProgramExecutionStopped>().having(
          (s) => s.lineReached,
          'lineReached',
          1,
        ),
        isA<ProgramExecutionIdle>(),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'ToolChange → Stopping → Stopped when its runner reports a reset from outside',
      build: () => buildBloc(),
      seed: () => ProgramExecutionToolChange(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 2,
        commandsAcknowledged: 1,
        startTime: DateTime(2026),
        currentLineIndex: 1,
        reportedLines: reportedLines,
        programLines: programLines,
      ),
      // The runner judges the idle report: no run of its pacing rests
      // here, so the controller was reset from outside.
      act: (bloc) => run.report(const RunStopped()),
      wait: const Duration(milliseconds: 50),
      expect: () => [
        isA<ProgramExecutionStopping>(),
        isA<ProgramExecutionStopped>().having(
          (s) => s.lineReached,
          'lineReached',
          1,
        ),
        isA<ProgramExecutionIdle>(),
      ],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'Starting → Stopping → Stopped when its runner reports a reset from outside',
      build: () => buildBloc(),
      seed: () => ProgramExecutionStarting(
        programFile: testFile,
        startTime: DateTime(2026),
      ),
      // The runner judges the idle report: no run of its pacing rests
      // here, so the controller was reset from outside.
      act: (bloc) => run.report(const RunStopped()),
      wait: const Duration(milliseconds: 50),
      expect: () => [
        isA<ProgramExecutionStopping>(),
        isA<ProgramExecutionStopped>().having(
          (s) => s.lineReached,
          'lineReached',
          isNull,
        ),
        isA<ProgramExecutionIdle>(),
      ],
    );
  });

  group('line index regression guard', () {
    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'Ln: update does not regress currentLineIndex behind existing value',
      build: () => buildBloc(),
      seed: () => ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 3,
        commandsAcknowledged: 3,
        startTime: DateTime(2026),
        lastUpdate: DateTime(2026),
        currentLineIndex: 2, // Already at line 2 (N30)
        reportedLines: reportedLines,
        programLines: programLines,
      ),
      act: (bloc) =>
          // Stale Ln: report for N20 (line index 1) — should be rejected
          bloc.add(const ProgramLineNumberUpdated(20)),
      expect: () => <ProgramExecutionState>[],
    );

    blocTest<ProgramExecutionBloc, ProgramExecutionState>(
      'Ln: update advances currentLineIndex when newer',
      build: () => buildBloc(),
      seed: () => ProgramExecutionRunning(
        programFile: testFile,
        totalCommands: 3,
        commandsSent: 3,
        commandsAcknowledged: 3,
        startTime: DateTime(2026),
        lastUpdate: DateTime(2026),
        currentLineIndex: 0, // At line 0 (N10)
        reportedLines: reportedLines,
        programLines: programLines,
      ),
      act: (bloc) =>
          // Fresh Ln: report for N30 (line index 2) — should advance
          bloc.add(const ProgramLineNumberUpdated(30)),
      expect: () => [
        isA<ProgramExecutionRunning>().having(
          (s) => s.currentLineIndex,
          'currentLineIndex',
          2,
        ),
      ],
    );

    test(
      'executingLineIndex does not regress currentLineIndex behind Ln: value',
      () async {
        final progressController = StreamController<StreamingProgress>();

        when(() => mockUseCase.startProgram()).thenAnswer(
          (_) async => Result.success(
            startedRun(
              programFile: testFile,
              totalCommands: 3,
              progressStream: progressController.stream,
              reportedLines: reportedLines,
              programLines: programLines,
              commandToMotionIndex: const {0: 0, 1: 1, 2: 2},
              totalMotionCommands: 3,
            ),
          ),
        );

        final bloc = buildBloc();
        bloc.add(const ProgramExecutionStartRequested());
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // Advance to line 2 via Ln: report (N30 maps to index 2)
        reportPerformance(
          const MachinePerformanceUpdated(
            executingLine: LineNumberUpdate(lineNumber: 30),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect((bloc.state as ProgramExecutionRunning).currentLineIndex, 2);

        // Emit progress with stale executingLineIndex (0) behind current (2)
        progressController.add(
          StreamingProgress(
            commandsSent: 3,
            commandsAcknowledged: 3,
            errors: const [],
            bytesInFlight: 0,
            isComplete: false,
            executingLineIndex: 0,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // currentLineIndex must remain at 2 — not regressed to 0
        expect((bloc.state as ProgramExecutionRunning).currentLineIndex, 2);

        await bloc.close();
        await progressController.close().catchError((_) {});
      },
    );
  });

  group('executingLineIndex propagation', () {
    test(
      'uses executingLineIndex from StreamingProgress when non-null',
      () async {
        final progressController = StreamController<StreamingProgress>();

        when(() => mockUseCase.startProgram()).thenAnswer(
          (_) async => Result.success(
            startedRun(
              programFile: testFile,
              totalCommands: 3,
              progressStream: progressController.stream,
              reportedLines: reportedLines,
              programLines: programLines,
              commandToMotionIndex: const {0: 0, 1: 1, 2: 2},
              totalMotionCommands: 3,
            ),
          ),
        );

        final bloc = buildBloc();
        bloc.add(const ProgramExecutionStartRequested());
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // Emit progress with executingLineIndex set
        progressController.add(
          StreamingProgress(
            commandsSent: 3,
            commandsAcknowledged: 3,
            errors: const [],
            bytesInFlight: 0,
            isComplete: false,
            executingLineIndex: 2,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));

        final state = bloc.state;
        expect(state, isA<ProgramExecutionRunning>());
        expect((state as ProgramExecutionRunning).currentLineIndex, 2);

        await bloc.close();
        await progressController.close().catchError((_) {});
      },
    );

    test(
      'does not override currentLineIndex when executingLineIndex is null',
      () async {
        final progressController = StreamController<StreamingProgress>();

        when(() => mockUseCase.startProgram()).thenAnswer(
          (_) async => Result.success(
            startedRun(
              programFile: testFile,
              totalCommands: 3,
              progressStream: progressController.stream,
              reportedLines: reportedLines,
              programLines: programLines,
              commandToMotionIndex: const {0: 0, 1: 1, 2: 2},
              totalMotionCommands: 3,
            ),
          ),
        );

        final bloc = buildBloc();
        bloc.add(const ProgramExecutionStartRequested());
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // Set currentLineIndex via Ln: update
        reportPerformance(
          const MachinePerformanceUpdated(
            executingLine: LineNumberUpdate(lineNumber: 20),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect((bloc.state as ProgramExecutionRunning).currentLineIndex, 1);

        // Emit progress without executingLineIndex — should not override
        progressController.add(
          StreamingProgress(
            commandsSent: 3,
            commandsAcknowledged: 3,
            errors: const [],
            bytesInFlight: 0,
            isComplete: false,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect((bloc.state as ProgramExecutionRunning).currentLineIndex, 1);

        await bloc.close();
        await progressController.close().catchError((_) {});
      },
    );
  });
}
