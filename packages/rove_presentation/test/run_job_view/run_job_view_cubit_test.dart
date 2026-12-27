import 'dart:async';

import 'package:gcode_core/gcode_core.dart'
    show Axis, DistanceMode, Point, UnitMode;
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:test/test.dart';

// ── Mocks ────────────────────────────────────────────────────────────

class MockFileManagementBloc extends Mock implements FileManagementBloc {
  final _controller = StreamController<FileManagementState>.broadcast();

  @override
  Stream<FileManagementState> get stream => _controller.stream;

  void emitState(FileManagementState newState) {
    when(() => state).thenReturn(newState);
    _controller.add(newState);
  }

  Future<void> dispose() async => _controller.close();
}

class _MockSceneManager extends Mock implements SceneManager {}

class MockProgramRunBloc extends Mock implements ProgramRunBloc {
  final _controller = StreamController<ProgramRunState>.broadcast();

  @override
  Stream<ProgramRunState> get stream => _controller.stream;

  @override
  Stream<StartRefusal?> get startRefusalChanges => const Stream.empty();

  // A run this test drives counts as one the app watched whole.
  @override
  bool get runObservedWhole => true;

  void emitState(ProgramRunState newState) {
    when(() => state).thenReturn(newState);
    _controller.add(newState);
  }

  Future<void> dispose() async => _controller.close();
}

class MockSystemLifecycleCubit extends Mock implements SystemLifecycleCubit {
  final _controller = StreamController<SystemLifecycleState>.broadcast();

  @override
  Stream<SystemLifecycleState> get stream => _controller.stream;

  void emitState(SystemLifecycleState newState) {
    when(() => state).thenReturn(newState);
    _controller.add(newState);
  }

  Future<void> dispose() async => _controller.close();
}

class MockMachineConfigurationCubit extends Mock
    implements MachineConfigurationCubit {
  final _controller = StreamController<MachineConfigurationState>.broadcast();

  @override
  Stream<MachineConfigurationState> get stream => _controller.stream;

  void emitState(MachineConfigurationState newState) {
    when(() => state).thenReturn(newState);
    _controller.add(newState);
  }

  Future<void> dispose() async => _controller.close();
}

class MockFileRepository extends Mock implements FileRepository {
  final _controller = StreamController<GCodeFile?>.broadcast();

  @override
  Stream<GCodeFile?> getSelectedFileStream() => _controller.stream;

  void select(GCodeFile? file) {
    when(() => selectedFile).thenReturn(file);
    _controller.add(file);
  }

  Future<void> dispose() async => _controller.close();
}

class MockProgramExecutionUseCase extends Mock
    implements ProgramExecutionUseCase {}

class MockUserTasksRepository extends Mock implements UserTasksRepository {}

class MockMachinePerformanceCubit extends Mock
    implements MachinePerformanceCubit {}

class MockAlarmErrorMetadataCubit extends Mock
    implements AlarmErrorMetadataCubit {}

// ── Helpers ──────────────────────────────────────────────────────────

SystemLifecycleState _operational() => SystemLifecycleState(
  SystemLifecycle.operational(
    capabilities: const {
      MachineCapability.canRunProgram,
      MachineCapability.canJog,
    },
  ),
);

SystemLifecycleState _disconnected() =>
    SystemLifecycleState(SystemLifecycle.disconnected());

GCodeFile _testFile() => GCodeFile(filename: 'test.nc', sizeBytes: 1024);

/// A file with real motion so the physics estimator yields a non-zero time.
GCodeFile _motionFile() => GCodeFile.fromContent(
  filename: 'motion.nc',
  content: 'G21 G90\nG0 X0 Y0\nG1 X100 Y0 F600\nG1 X100 Y100 F600\n',
);

/// A run of [program] with nothing sent yet.
ProgramRunning _running(GCodeFile program) => ProgramRunning(
  programFile: program,
  totalCommands: program.lineCount,
  commandsSent: 0,
  commandsAcknowledged: 0,
  startTime: DateTime(2026),
  lastUpdate: DateTime(2026),
);

MachineConfigurationState _configWithRates() => MachineConfigurationUpdated(
  configuration: MachineConfiguration(),
  definition: MachineDefinition(
    axisMaxRates: {Axis.x: 5000.0, Axis.y: 5000.0, Axis.z: 800.0},
  ),
);

// ── Tests ────────────────────────────────────────────────────────────

void main() {
  late MockFileManagementBloc fileBloc;
  late MockProgramRunBloc execBloc;
  late MockSystemLifecycleCubit lifecycle;
  late MockMachineConfigurationCubit config;
  late FakeLinkMotionRecord link;
  late JogActivity jogActivity;
  late MockFileRepository files;
  late PreRunValidationGate gate;
  late MockUserTasksRepository tasks;
  late EventJournal journal;

  /// The tasks the bloc published for the operator to review, oldest first.
  List<UserTask> reported() => [
    for (final entry in journal.state.entries) ?entry.event.attention,
  ];

  /// How many of the published tasks [matcher] matches.
  int reportedMatching(Matcher matcher) =>
      reported().where((task) => matcher.matches(task, {})).length;

  /// Publishes [state] to the start gate, as the validation cubit does
  /// with each state it emits.
  void verdict(PreRunValidationState state) => gate.state = state;

  setUp(() {
    gate = PreRunValidationGate();
    tasks = MockUserTasksRepository();
    journal = EventJournal();
    addTearDown(journal.close);
    link = FakeLinkMotionRecord();
    jogActivity = JogActivity(link);
    fileBloc = MockFileManagementBloc();
    execBloc = MockProgramRunBloc();
    lifecycle = MockSystemLifecycleCubit();
    config = MockMachineConfigurationCubit();
    files = MockFileRepository();

    when(() => fileBloc.state).thenReturn(FileManagementState());
    when(() => execBloc.state).thenReturn(const ProgramRunIdle());
    when(() => lifecycle.state).thenReturn(_disconnected());
    when(() => config.state).thenReturn(const MachineConfigurationInitial());
  });

  tearDown(() async {
    await fileBloc.dispose();
    await execBloc.dispose();
    await lifecycle.dispose();
    await config.dispose();
    await files.dispose();
  });

  /// Builds the execution bloc that owns the run time profile, over the
  /// same configuration cubit the panel reads.
  ProgramRunBloc ownerBloc({
    Future<Result<StartProgramResult, ProgramError>> Function()? startProgram,
  }) {
    final useCase = MockProgramExecutionUseCase();
    when(() => useCase.runStatus).thenReturn(const RunNotRunning());
    when(
      () => useCase.runStatusChanges,
    ).thenAnswer((_) => const Stream.empty());
    if (startProgram != null) {
      when(() => useCase.startProgram()).thenAnswer((_) => startProgram());
    }
    when(() => useCase.selectedProgram).thenAnswer((_) => files.selectedFile);
    when(
      () => useCase.selectedProgramChanges,
    ).thenAnswer((_) => files.getSelectedFileStream());
    final performance = MockMachinePerformanceCubit();
    when(() => performance.state).thenReturn(const MachinePerformanceInitial());
    when(() => performance.stream).thenAnswer((_) => const Stream.empty());
    final metadata = MockAlarmErrorMetadataCubit();
    when(() => metadata.state).thenReturn(const AlarmErrorMetadataInitial());
    final bloc = ProgramRunBloc(
      machineCoordinatesCubit: NoMachinePosition(),
      programExecutionUseCase: useCase,
      userTasksRepository: tasks,
      eventJournal: journal,
      machinePerformanceCubit: performance,
      systemLifecycleCubit: lifecycle,
      alarmErrorMetadataCubit: metadata,
      machineConfigurationCubit: config,
      preRunValidationGate: gate,
      jogActivity: jogActivity,
    );
    addTearDown(bloc.close);
    return bloc;
  }

  RunJobViewCubit createCubit({
    ProgramRunBloc? executionBloc,
    SceneManager? scene,
    Stream<void> Function()? progressTicks,
    Stream<void>? programParses,
  }) => RunJobViewCubit(
    fileManagementBloc: fileBloc,
    programRunBloc: executionBloc ?? execBloc,
    systemLifecycleCubit: lifecycle,
    machineConfigurationCubit: config,
    sceneManager: scene,
    progressTicks: progressTicks,
    programParses: programParses,
  );

  group('RunJobViewCubit', () {
    // @spec §spec:derived-state — the run's progress follows the cursor
    // along the move it executes, as the scene reads it from the machine
    // position, so the panel advances through a long move between line
    // reports. It reads that on a slow tick while a run executes.
    group('progress along the active move', () {
      late _MockSceneManager scene;
      late StreamController<void> ticks;
      var listened = 0;

      setUp(() {
        scene = _MockSceneManager();
        when(() => scene.toolpathProgress).thenReturn(noToolpathProgress);
        ticks = StreamController<void>.broadcast(onListen: () => listened++);
        addTearDown(ticks.close);
        listened = 0;
        when(() => lifecycle.state).thenReturn(_operational());
      });

      test('a tick while a run executes reads the move progress', () async {
        final cubit = createCubit(
          scene: scene,
          progressTicks: () => ticks.stream,
        );
        addTearDown(cubit.close);
        execBloc.emitState(_running(_testFile()));
        await pumpEventQueue();
        when(
          () => scene.toolpathProgress,
        ).thenReturn((cursor: 0.42, windowEnd: null));

        ticks.add(null);
        await pumpEventQueue();

        expect(cubit.state.moveProgress, 0.42);
      });

      // The line-based progress counts lines, not moves, so it can stand
      // ahead of the move's progress: reading it until the scene has the
      // run would show Progress going backwards.
      test('before the scene reads the move, the progress counts the moves '
          'before the active one', () async {
        final cubit = createCubit(
          scene: scene,
          progressTicks: () => ticks.stream,
        );
        addTearDown(cubit.close);

        // Line 5 of 8 holds the second of three moves.
        execBloc.emitState(
          ProgramRunning(
            programFile: _testFile(),
            totalCommands: 8,
            commandsSent: 0,
            commandsAcknowledged: 0,
            currentLineIndex: 5,
            programLines: List.filled(8, 'G1'),
            commandToMotionIndex: const {
              0: -1, 1: -1, 2: -1, 3: -1, 4: 0, 5: 1, 6: 2, 7: 2, //
            },
            totalMotionCommands: 3,
            startTime: DateTime(2026),
            lastUpdate: DateTime(2026),
          ),
        );
        await pumpEventQueue();

        expect(cubit.state.moveProgress, closeTo(1 / 3, 1e-9));
      });

      test('before the first move, the progress is zero', () async {
        final cubit = createCubit(
          scene: scene,
          progressTicks: () => ticks.stream,
        );
        addTearDown(cubit.close);

        execBloc.emitState(
          ProgramRunning(
            programFile: _testFile(),
            totalCommands: 8,
            commandsSent: 0,
            commandsAcknowledged: 0,
            currentLineIndex: 2,
            programLines: List.filled(8, 'G1'),
            commandToMotionIndex: const {0: -1, 1: -1, 2: -1, 3: 0},
            totalMotionCommands: 1,
            startTime: DateTime(2026),
            lastUpdate: DateTime(2026),
          ),
        );
        await pumpEventQueue();

        expect(cubit.state.moveProgress, 0);
      });

      test('no run, no tick and no move progress', () async {
        final cubit = createCubit(
          scene: scene,
          progressTicks: () => ticks.stream,
        );
        addTearDown(cubit.close);
        await pumpEventQueue();

        expect(listened, 0);
        expect(cubit.state.moveProgress, isNull);
      });
    });

    /// @spec §spec:jogging — the Run button is disabled while a jog is
    /// active, and enabled again when the machine shows rest
    test('the start control is disabled during a jog and enabled again '
        'after it', () async {
      when(() => lifecycle.state).thenReturn(_operational());
      final cubit = createCubit(executionBloc: ownerBloc());
      addTearDown(cubit.close);
      expect(cubit.state.canStart, isTrue);

      // The jogging bloc's claim, from its decision until the line is sent.
      final send = Completer<void>();
      final sending = jogActivity.whileSending(() => send.future);
      expect(cubit.state.canStart, isFalse);

      // The line is on the wire: the record shows the jog in motion.
      link.jogInMotion = true;
      send.complete();
      await sending;
      expect(cubit.state.canStart, isFalse);

      link.jogInMotion = false;
      expect(cubit.state.canStart, isTrue);
    });

    /// @spec §spec:pre-run-validation — the Run button follows the one
    /// start decision: it waits for the verdict on the selected program
    test('the start control is disabled until the verdict is for the '
        'selected program', () async {
      final previous = _testFile();
      final selected = _motionFile();
      when(() => lifecycle.state).thenReturn(_operational());
      verdict(
        PreRunValidationCompleted(
          program: previous,
          report: ValidationReport.empty,
        ),
      );
      final cubit = createCubit(executionBloc: ownerBloc());
      addTearDown(cubit.close);

      files.select(selected);
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.canStart, isFalse);

      verdict(const PreRunValidationReading());
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.canStart, isFalse);

      verdict(
        PreRunValidationCompleted(
          program: selected,
          report: ValidationReport.empty,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.canStart, isTrue);
    });

    /// @spec §spec:state-management — the start control reads the verdict
    /// of the bloc that refuses the request
    group('the start control reads the execution bloc\'s start gate', () {
      final blocking = ValidationReport(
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

      test('it is disabled while validation blocks the start, and enabled '
          'once the operator overrides', () async {
        final program = _motionFile();
        when(() => lifecycle.state).thenReturn(_operational());
        final bloc = ownerBloc();
        final cubit = createCubit(executionBloc: bloc);
        addTearDown(cubit.close);
        files.select(program);

        verdict(PreRunValidationCompleted(program: program, report: blocking));
        await Future<void>.delayed(Duration.zero);

        expect(bloc.startRefusal, StartRefusal.validationBlocked);
        expect(cubit.state.startRefusal, StartRefusal.validationBlocked);

        verdict(
          PreRunValidationCompleted(
            program: program,
            report: blocking,
            overridden: true,
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(cubit.state.canStart, isTrue);
      });

      test('it is disabled while the verdict\'s inputs are no longer the '
          'current ones', () async {
        final program = _motionFile();
        when(() => lifecycle.state).thenReturn(_operational());
        final cubit = createCubit(executionBloc: ownerBloc());
        addTearDown(cubit.close);
        files.select(program);
        ValidationInputs inputsAt(Point machine) => (
          program: program,
          startModes: (
            distance: DistanceMode.absolute,
            units: UnitMode.millimeters,
          ),
          start: (machine: machine, atRest: true),
          wco: null,
          envelope: null,
        );
        final verdictFor = PreRunValidationCompleted(
          program: program,
          report: ValidationReport.empty,
        );
        gate
          ..readInputs = (() => inputsAt(Point.xyz(0, 0, 0)))
          ..publish(verdictFor, inputs: inputsAt(Point.xyz(0, 0, 0)));
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.canStart, isTrue);

        // The program was read again: the verdict names the previous read.
        final reread = _motionFile();
        gate.readInputs = () => (
          program: reread,
          startModes: inputsAt(Point.xyz(0, 0, 0)).startModes,
          start: inputsAt(Point.xyz(0, 0, 0)).start,
          wco: null,
          envelope: null,
        );
        files.select(reread);
        await Future<void>.delayed(Duration.zero);

        expect(cubit.state.startRefusal, StartRefusal.programNotValidated);
      });

      /// @spec §spec:machine-state-abstraction — the lifecycle withholds
      /// the run capability under inch reports, and the start gate refuses
      /// by name
      test('it is disabled while the controller reports inches, with its '
          'configuration loaded, and a request does not start', () async {
        // The controller reports it can run a program, and the lifecycle
        // withholds that for the inch reports alone.
        when(() => lifecycle.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(
              capabilities: const {MachineCapability.canMdi},
            ),
            withheldCapabilities: const {MachineCapability.canRunProgram},
          ),
        );
        when(() => config.currentConfiguration).thenReturn(
          MachineConfiguration(
            settings: {13: const ConfigurationEntry(index: 13, value: '1')},
          ),
        );
        final bloc = ownerBloc();
        final cubit = createCubit(executionBloc: bloc);
        addTearDown(cubit.close);

        expect(bloc.startRefusal, StartRefusal.inchReports);
        expect(cubit.state.startRefusal, StartRefusal.inchReports);

        bloc.add(const ProgramRunStartRequested());
        await Future<void>.delayed(Duration.zero);

        expect(bloc.state, isA<ProgramRunInitial>());
        expect(
          reportedMatching(
            equals(UserTaskFactory.programExecutionInchReports()),
          ),
          1,
        );
      });

      /// @spec §spec:state-management — the bloc publishes each change of
      /// its verdict, a start past the gate included
      test('it is disabled while a start awaits its program, and enabled '
          'again when that start fails', () async {
        when(() => lifecycle.state).thenReturn(_operational());
        final starting = Completer<Result<StartProgramResult, ProgramError>>();
        final bloc = ownerBloc(startProgram: () => starting.future);
        final cubit = createCubit(executionBloc: bloc);
        addTearDown(cubit.close);
        expect(cubit.state.canStart, isTrue);

        bloc.add(const ProgramRunStartRequested());
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.startRefusal, StartRefusal.notIdle);

        starting.complete(
          const Result.failure(
            ProgramError(
              type: ProgramErrorType.noFileSelected,
              message: 'No file selected for execution',
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(bloc.state, isA<ProgramRunInitial>());
        expect(cubit.state.canStart, isTrue);
      });

      /// @spec §spec:pre-run-validation — a verdict names its program only
      /// for the inputs it read
      test('it follows an input of the verdict that changes with no '
          'verdict published', () async {
        final program = _motionFile();
        when(() => lifecycle.state).thenReturn(_operational());
        final cubit = createCubit(executionBloc: ownerBloc());
        addTearDown(cubit.close);
        files.select(program);
        var read = program;
        ValidationInputs inputs() => (
          program: read,
          startModes: (
            distance: DistanceMode.absolute,
            units: UnitMode.millimeters,
          ),
          start: null,
          wco: null,
          envelope: null,
        );
        gate
          ..readInputs = inputs
          ..publish(
            PreRunValidationCompleted(
              program: program,
              report: ValidationReport.empty,
            ),
            inputs: inputs(),
          );
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.canStart, isTrue);

        // An input the verdict read is no longer the current one.
        read = _motionFile();
        gate.inputsMayHaveChanged();
        expect(cubit.state.startRefusal, StartRefusal.programNotValidated);

        read = program;
        gate.inputsMayHaveChanged();
        expect(cubit.state.canStart, isTrue);
      });

      test('it is offered over the last run\'s outcome', () async {
        when(() => lifecycle.state).thenReturn(_operational());
        final bloc = ownerBloc();
        final cubit = createCubit(executionBloc: bloc);
        addTearDown(cubit.close);
        expect(cubit.state.canStart, isTrue);

        final now = DateTime(2026);
        bloc.emit(
          ProgramRunCompleted(
            programFile: _testFile(),
            totalCommands: 1,
            startTime: now,
            completionTime: now,
            executionDuration: Duration.zero,
          ),
        );
        await Future<void>.delayed(Duration.zero);

        // A start over the outcome ends it (§spec:derived-state).
        expect(cubit.state.canStart, isTrue);
      });
    });

    test('initial state has no file, no run, not operational', () {
      final cubit = createCubit(executionBloc: ownerBloc());
      addTearDown(cubit.close);

      expect(cubit.state.selectedFile, isNull);
      expect(cubit.state.programRunState, isA<ProgramRunInitial>());
      expect(cubit.state.capabilities, isEmpty);
      expect(cubit.state.canStart, isFalse);
    });

    test('reflects selected file from FileManagementBloc', () async {
      final cubit = createCubit();
      addTearDown(cubit.close);

      fileBloc.emitState(FileManagementState(selectedFile: _testFile()));
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.selectedFile?.filename, equals('test.nc'));
    });

    test('reflects execution state from ProgramRunBloc', () async {
      when(() => lifecycle.state).thenReturn(_operational());
      final cubit = createCubit();
      addTearDown(cubit.close);

      execBloc.emitState(
        ProgramRunning(
          programFile: _testFile(),
          startTime: DateTime.now(),
          lastUpdate: DateTime.now(),
          totalCommands: 100,
          commandsSent: 50,
          commandsAcknowledged: 45,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.programRunState, isA<ProgramRunning>());
    });

    test(
      'opens the start when lifecycle is operational with capability',
      () async {
        final cubit = createCubit(executionBloc: ownerBloc());
        addTearDown(cubit.close);

        lifecycle.emitState(_operational());
        await Future<void>.delayed(Duration.zero);

        expect(cubit.state.capabilities, _operational().lifecycle.capabilities);
        expect(cubit.state.canStart, isTrue);
      },
    );

    test('closes the start when disconnected', () async {
      when(() => lifecycle.state).thenReturn(_operational());
      final cubit = createCubit(executionBloc: ownerBloc());
      addTearDown(cubit.close);

      expect(cubit.state.canStart, isTrue);

      lifecycle.emitState(_disconnected());
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.canStart, isFalse);
      expect(cubit.state.capabilities, isEmpty);
    });

    test('populates estimatedTotalTime on file load, before start', () async {
      when(() => config.state).thenReturn(_configWithRates());
      final cubit = createCubit(executionBloc: ownerBloc());
      addTearDown(cubit.close);

      expect(cubit.state.estimatedTotalTime, isNull);

      fileBloc.emitState(FileManagementState(selectedFile: _motionFile()));
      await Future<void>.delayed(Duration.zero);

      // No run has started, so the estimate does not wait for Start.
      expect(cubit.state.programRunState, isA<ProgramRunInitial>());
      expect(cubit.state.estimatedTotalTime, isNotNull);
      expect(cubit.state.estimatedTotalTime, greaterThan(Duration.zero));
    });

    test(
      'estimatedTotalTime is null until a machine definition arrives',
      () async {
        final cubit = createCubit(executionBloc: ownerBloc());
        addTearDown(cubit.close);

        fileBloc.emitState(FileManagementState(selectedFile: _motionFile()));
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.estimatedTotalTime, isNull);

        config.emitState(_configWithRates());
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.estimatedTotalTime, isNotNull);
      },
    );

    test('clears estimatedTotalTime when file deselected', () async {
      when(() => config.state).thenReturn(_configWithRates());
      when(
        () => fileBloc.state,
      ).thenReturn(FileManagementState(selectedFile: _motionFile()));
      final cubit = createCubit(executionBloc: ownerBloc());
      addTearDown(cubit.close);

      expect(cubit.state.estimatedTotalTime, isNotNull);

      fileBloc.emitState(FileManagementState());
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.estimatedTotalTime, isNull);
    });

    test(
      'reselecting the same file after a deselect restores its estimate',
      () async {
        when(() => config.state).thenReturn(_configWithRates());
        final file = _motionFile();
        final cubit = createCubit(executionBloc: ownerBloc());
        addTearDown(cubit.close);

        fileBloc.emitState(FileManagementState(selectedFile: file));
        await Future<void>.delayed(Duration.zero);
        final estimate = cubit.state.estimatedTotalTime;
        expect(estimate, isNotNull);

        fileBloc.emitState(FileManagementState());
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.estimatedTotalTime, isNull);

        fileBloc.emitState(FileManagementState(selectedFile: file));
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.estimatedTotalTime, equals(estimate));
      },
    );

    test('a definition change recomputes the estimate', () async {
      when(() => config.state).thenReturn(_configWithRates());
      // The G0 runs at the machine's rapid rate, so the definition moves it.
      final file = GCodeFile.fromContent(
        filename: 'rapid.nc',
        content: 'G21 G90\nG0 X100 Y0\nG1 X100 Y100 F600\n',
      );
      final cubit = createCubit(executionBloc: ownerBloc());
      addTearDown(cubit.close);

      fileBloc.emitState(FileManagementState(selectedFile: file));
      await Future<void>.delayed(Duration.zero);
      final fast = cubit.state.estimatedTotalTime;
      expect(fast, isNotNull);

      config.emitState(
        MachineConfigurationUpdated(
          configuration: MachineConfiguration(),
          definition: MachineDefinition(
            axisMaxRates: {Axis.x: 50.0, Axis.y: 50.0, Axis.z: 50.0},
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.estimatedTotalTime, isNotNull);
      expect(cubit.state.estimatedTotalTime, isNot(equals(fast)));
    });

    /// @spec §spec:execution-time-estimation — a run shown before the
    /// machine definition is known takes its estimate when the definition
    /// arrives (§spec:memoized-derivations)
    test('a run without a machine definition takes its estimate when the '
        'definition arrives', () async {
      final program = _motionFile();
      final bloc = ownerBloc();
      final cubit = createCubit(executionBloc: bloc);
      addTearDown(cubit.close);

      // A run projected on reconnect: no selection, no definition yet.
      bloc.emit(_running(program));
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.estimatedTotalTime, isNull);

      config.emitState(_configWithRates());
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.programRunState, isA<ProgramRunning>());
      expect(cubit.state.estimatedTotalTime, greaterThan(Duration.zero));
    });

    test(
      'the estimate follows a parse that ends after the selection',
      () async {
        final program = _motionFile();
        final parses = StreamController<void>.broadcast();
        addTearDown(parses.close);
        final cubit = createCubit(programParses: parses.stream);
        addTearDown(cubit.close);
        fileBloc.emitState(FileManagementState(selectedFile: program));
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.estimatedTotalTime, isNull);

        when(() => execBloc.timeProfileFor(program)).thenReturn(
          const ExecutionTimeProfile(
            cumulativeTimeAtLine: [Duration(seconds: 4)],
            totalTime: Duration(seconds: 4),
          ),
        );
        parses.add(null);
        await Future<void>.delayed(Duration.zero);

        expect(cubit.state.estimatedTotalTime, const Duration(seconds: 4));
      },
    );

    test('a run shows the estimate of the program it runs, with another '
        'program selected', () async {
      when(() => config.state).thenReturn(_configWithRates());
      final selected = _motionFile();
      // One 100 mm move at 600 mm/min: half the selected program's cut.
      final run = GCodeFile.fromContent(
        filename: 'run.nc',
        content: 'G21 G90\nG1 X100 Y0 F600\n',
      );
      final bloc = ownerBloc();
      final cubit = createCubit(executionBloc: bloc);
      addTearDown(cubit.close);

      fileBloc.emitState(FileManagementState(selectedFile: selected));
      await Future<void>.delayed(Duration.zero);
      final selectedEstimate = cubit.state.estimatedTotalTime;

      bloc.emit(_running(run));
      await Future<void>.delayed(Duration.zero);

      expect(
        cubit.state.estimatedTotalTime,
        bloc.timeProfileFor(run)?.totalTime,
      );
      expect(cubit.state.estimatedTotalTime, isNot(selectedEstimate));
    });

    test('clears selected file when file deselected', () async {
      when(
        () => fileBloc.state,
      ).thenReturn(FileManagementState(selectedFile: _testFile()));
      final cubit = createCubit();
      addTearDown(cubit.close);

      expect(cubit.state.selectedFile, isNotNull);

      fileBloc.emitState(FileManagementState());
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.selectedFile, isNull);
    });
  });
}
