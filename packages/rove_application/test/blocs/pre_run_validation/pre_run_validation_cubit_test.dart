import 'dart:async';

import 'package:cnc_machine_domain/testing.dart';
import 'package:gcode_core/gcode_core.dart';
// Domain types from cnc_machine_domain used via barrel imports above.
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../../support/sender_paced_link.dart';

// -- Mocks --

class MockGCodeProcessingService extends Mock
    implements GCodeProcessingService {}

class MockSystemLifecycleCubit extends Mock implements SystemLifecycleCubit {}

class MockMachineConfigurationCubit extends Mock
    implements MachineConfigurationCubit {}

class MockProgramExecutionBloc extends Mock implements ProgramExecutionBloc {}

class MockEnvelopeViolationChecker extends Mock
    implements EnvelopeViolationChecker {}

class MockMachineCoordinatesCubit extends Mock
    implements MachineCoordinatesCubit {}

class MockCheckModeValidationService extends Mock
    implements CheckModeValidationService {}

class MockUserTasksRepository extends Mock implements UserTasksRepository {}

class MockInterpreterValidationService extends Mock
    implements InterpreterValidationService {}

class MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

class FakeGCodeFile extends Fake implements GCodeFile {
  @override
  final String content;

  @override
  final String? path;

  /// A program held with no checksum, which validates without comparing.
  @override
  String? get checksum => null;

  /// The validation tasks name the program.
  @override
  String get filename => 'job.ngc';

  FakeGCodeFile({this.content = 'G0 X10\nG1 Y20', this.path = 'job.ngc'});
}

class FakeGCodePath extends Fake implements GCodePath {
  @override
  final BoundingBox bounds = BoundingBox(
    minBounds: vm.Vector3(-200, -200, -50),
    maxBounds: vm.Vector3(-10, -10, 0),
  );

  /// A shape in work coordinates alone, so no start position is read.
  @override
  final bool dependsOnStartPosition = false;

  @override
  final Map<AxisFrame, Map<Axis, AxisRange>> frameBounds = const {};
}

// -- Helpers --

const _disconnectedLifecycle = SystemLifecycleState(
  SystemLifecycleDisconnected(),
);

/// A link that is open while the controller initializes: its configuration
/// gives an envelope, and no program may run yet.
const _initializingLifecycle = SystemLifecycleState(
  SystemLifecycleInitializing(),
);

SystemLifecycleState _operationalIdle() => SystemLifecycleState(
  SystemLifecycleOperational(
    capabilities: const {
      MachineCapability.canJog,
      MachineCapability.canRunProgram,
      MachineCapability.canMdi,
      MachineCapability.canHome,
    },
  ),
);

final _noViolations = EnvelopeViolationReport(violations: []);

EnvelopeViolationReport _withViolations() => EnvelopeViolationReport(
  violations: [
    SegmentViolation(
      segmentIndex: 0,
      lineNumber: 1,
      violatedAxes: {Axis.x},
      overageAmounts: {Axis.x: 5.0},
    ),
  ],
);

ControllerProgramValidator? _checkMode(CheckModeValidationService? service) =>
    service == null ? null : CheckModeProgramValidator(service);

ControllerProgramValidator? _interpreter(
  InterpreterValidationService? service,
) => service == null ? null : InterpreterProgramValidator(service);

/// The key of [file]'s parse on load, which starts in the power-on modes.
GCodeParseKey _loadKey(GCodeFile file) => GCodeParseKey(
  program: file,
  startDistanceMode: const GCodeModalState().distanceMode,
  startUnits: const GCodeModalState().units,
);

void main() {
  late MockGCodeProcessingService mockGCodeService;
  late MockSystemLifecycleCubit mockLifecycleCubit;
  late MockMachineConfigurationCubit mockConfigCubit;
  late MockMachineCoordinatesCubit mockCoordinatesCubit;
  late MockProgramExecutionBloc mockExecutionBloc;
  late MockEnvelopeViolationChecker mockEnvelopeChecker;
  late MockCheckModeValidationService mockCheckModeService;
  late MockInterpreterValidationService mockInterpreterService;
  late MockCommunicationRepository mockCommunicationRepository;

  late StreamController<GCodeProcessingEvent> gcodeEventController;
  late StreamController<SystemLifecycleState> lifecycleController;
  late StreamController<MachineConfigurationState> configController;
  late StreamController<ProgramExecutionState> executionController;

  late FakeGCodePath fakePath;
  late FakeGCodeFile fakeFile;

  setUpAll(() {
    registerFallbackValue(FakeGCodePath());
    registerFallbackValue(
      WorkEnvelope(
        bounds: BoundingBox(
          minBounds: vm.Vector3(-300, -300, -100),
          maxBounds: vm.Vector3(0, 0, 0),
        ),
      ),
    );
    registerFallbackValue(Point.xyz(0, 0, 0));
  });

  setUp(() {
    mockGCodeService = MockGCodeProcessingService();
    mockLifecycleCubit = MockSystemLifecycleCubit();
    mockConfigCubit = MockMachineConfigurationCubit();
    mockCoordinatesCubit = MockMachineCoordinatesCubit();
    mockExecutionBloc = MockProgramExecutionBloc();
    mockEnvelopeChecker = MockEnvelopeViolationChecker();
    mockCheckModeService = MockCheckModeValidationService();
    mockInterpreterService = MockInterpreterValidationService();
    mockCommunicationRepository = MockCommunicationRepository();

    gcodeEventController = StreamController<GCodeProcessingEvent>.broadcast();
    lifecycleController = StreamController<SystemLifecycleState>.broadcast();
    configController = StreamController<MachineConfigurationState>.broadcast();
    executionController = StreamController<ProgramExecutionState>.broadcast();

    fakePath = FakeGCodePath();
    fakeFile = FakeGCodeFile();

    // Default stubs
    when(
      () => mockGCodeService.events,
    ).thenAnswer((_) => gcodeEventController.stream);
    when(() => mockGCodeService.hasValidFile).thenReturn(false);
    when(() => mockGCodeService.currentFile).thenReturn(null);
    when(() => mockGCodeService.currentParsedData).thenReturn(null);

    when(
      () => mockLifecycleCubit.stream,
    ).thenAnswer((_) => lifecycleController.stream);
    when(() => mockLifecycleCubit.state).thenReturn(_initializingLifecycle);

    when(
      () => mockConfigCubit.stream,
    ).thenAnswer((_) => configController.stream);
    when(
      () => mockConfigCubit.state,
    ).thenReturn(const MachineConfigurationInitial());

    when(
      () => mockCoordinatesCubit.stream,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => mockCoordinatesCubit.state,
    ).thenReturn(const MachineCoordinatesInitial());

    when(
      () => mockExecutionBloc.stream,
    ).thenAnswer((_) => executionController.stream);
    when(
      () => mockExecutionBloc.state,
    ).thenReturn(const ProgramExecutionInitial());

    when(() => mockCheckModeService.cancel()).thenAnswer((_) async {});
  });

  tearDown(() {
    gcodeEventController.close();
    lifecycleController.close();
    configController.close();
    executionController.close();
  });

  PreRunValidationCubit buildCubit({
    CheckModeValidationService? checkModeService,
    InterpreterValidationService? interpreterValidationService,
    CommunicationRepository? communicationRepository,
    UserTasksRepository? userTasksRepository,
    ConnectionStateProvider? link,
  }) {
    return PreRunValidationCubit(
      gCodeProcessingService: mockGCodeService,
      systemLifecycleCubit: mockLifecycleCubit,
      machineConfigCubit: mockConfigCubit,
      machineCoordinatesCubit: mockCoordinatesCubit,
      programExecutionBloc: mockExecutionBloc,
      envelopeChecker: mockEnvelopeChecker,
      controllerValidators: {
        ProgramPacing.sender: ?_checkMode(checkModeService),
        ProgramPacing.controller: ?_interpreter(interpreterValidationService),
      },
      communicationRepository: communicationRepository ?? SenderPacedLink(),
      userTasksRepository: userTasksRepository,
      link: link,
    );
  }

  /// Stub configuration cubit to have a valid config with axis travel.
  void stubConfigAvailable() {
    final config = MachineConfiguration(
      settings: {
        130: const ConfigurationEntry(index: 130, value: '300.0'),
        131: const ConfigurationEntry(index: 131, value: '300.0'),
        132: const ConfigurationEntry(index: 132, value: '100.0'),
      },
    );
    when(
      () => mockConfigCubit.state,
    ).thenReturn(MachineConfigurationUpdated(configuration: config));
  }

  /// Stub gcode service as having a loaded file with parsed data.
  void stubFileLoaded() {
    when(() => mockGCodeService.hasValidFile).thenReturn(true);
    when(() => mockGCodeService.currentFile).thenReturn(fakeFile);
    when(() => mockGCodeService.currentParsedData).thenReturn(fakePath);
    when(
      () => mockGCodeService.currentParseKey,
    ).thenAnswer((_) => _loadKey(fakeFile));
  }

  /// Stub envelope checker to return no violations.
  void stubNoViolations() {
    when(
      () => mockEnvelopeChecker.check(
        path: any(named: 'path'),
        envelope: any(named: 'envelope'),
        wco: any(named: 'wco'),
      ),
    ).thenReturn(_noViolations);
  }

  /// Stub envelope checker to return violations.
  void stubViolations() {
    when(
      () => mockEnvelopeChecker.check(
        path: any(named: 'path'),
        envelope: any(named: 'envelope'),
        wco: any(named: 'wco'),
      ),
    ).thenReturn(_withViolations());
  }

  group('PreRunValidationCubit', () {
    test('initial state is idle', () {
      final cubit = buildCubit();
      expect(cubit.state, isA<PreRunValidationIdle>());
      cubit.close();
    });

    test('file loaded triggers Stage 1 when config available', () async {
      stubConfigAvailable();
      stubNoViolations();

      final cubit = buildCubit();
      final states = <PreRunValidationState>[];
      final sub = cubit.stream.listen(states.add);

      // Simulate file load
      stubFileLoaded();
      gcodeEventController.add(
        GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
      );
      await Future<void>.delayed(Duration.zero);

      expect(states, isNotEmpty);
      // Should have transitioned through Running(envelope) then Completed
      expect(
        states.any((s) => s is PreRunValidationRunning),
        isTrue,
        reason: 'Should have emitted a running state for Stage 1',
      );
      expect(states.last, isA<PreRunValidationCompleted>());

      verify(
        () => mockEnvelopeChecker.check(
          path: any(named: 'path'),
          envelope: any(named: 'envelope'),
          wco: any(named: 'wco'),
        ),
      ).called(1);

      await sub.cancel();
      await cubit.close();
    });

    test('file loaded stays idle when no config', () async {
      // Config is MachineConfigurationInitial (no config)
      final cubit = buildCubit();
      final states = <PreRunValidationState>[];
      final sub = cubit.stream.listen(states.add);

      stubFileLoaded();
      gcodeEventController.add(
        GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
      );
      await Future<void>.delayed(Duration.zero);

      // Should remain idle because no config
      expect(
        states.whereType<PreRunValidationRunning>(),
        isEmpty,
        reason: 'Should not run validation without config',
      );

      await sub.cancel();
      await cubit.close();
    });

    test(
      'Stage 1 envelope violation emits completed with blocking errors',
      () async {
        stubConfigAvailable();
        stubViolations();

        final cubit = buildCubit();
        final states = <PreRunValidationState>[];
        final sub = cubit.stream.listen(states.add);

        stubFileLoaded();
        gcodeEventController.add(
          GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
        );
        await Future<void>.delayed(Duration.zero);

        final completed = states.whereType<PreRunValidationCompleted>().last;
        expect(completed.report.hasBlockingErrors, isTrue);
        expect(completed.report.errors.length, 1);
        expect(completed.report.errors.first.stage, ValidationStage.envelope);

        await sub.cancel();
        await cubit.close();
      },
    );

    test('Stage 1 passes, Stage 2 triggers when connected+idle', () async {
      stubConfigAvailable();
      stubNoViolations();
      stubFileLoaded();

      // Machine is connected and idle
      when(() => mockLifecycleCubit.state).thenReturn(_operationalIdle());

      final checkReport = CheckModeReport(results: []);
      when(
        () => mockCheckModeService.validate(any()),
      ).thenAnswer((_) async => checkReport);

      final cubit = buildCubit(checkModeService: mockCheckModeService);
      final states = <PreRunValidationState>[];
      final sub = cubit.stream.listen(states.add);

      gcodeEventController.add(
        GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
      );

      // Allow async Stage 2 to complete
      await Future<void>.delayed(const Duration(milliseconds: 50));

      verify(() => mockCheckModeService.validate(any())).called(1);

      // Final state should be completed
      expect(states.last, isA<PreRunValidationCompleted>());

      await sub.cancel();
      await cubit.close();
    });

    test('Stage 2 parser errors classified correctly', () async {
      stubConfigAvailable();
      stubNoViolations();
      stubFileLoaded();
      when(() => mockLifecycleCubit.state).thenReturn(_operationalIdle());

      // Return a check report with an error (error 22 = blocking)
      final checkReport = CheckModeReport(
        results: [
          const CheckModeLineResult(lineIndex: 0, ok: true),
          const CheckModeLineResult(lineIndex: 1, ok: false, errorCode: 22),
        ],
      );
      when(
        () => mockCheckModeService.validate(any()),
      ).thenAnswer((_) async => checkReport);

      final cubit = buildCubit(checkModeService: mockCheckModeService);
      final states = <PreRunValidationState>[];
      final sub = cubit.stream.listen(states.add);

      gcodeEventController.add(
        GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final completed = states.whereType<PreRunValidationCompleted>().last;
      final parserErrors = completed.report.errors
          .where((e) => e.stage == .parser)
          .toList();
      expect(parserErrors, hasLength(1));
      expect(parserErrors.first.errorCode, 22);
      expect(parserErrors.first.severity, ValidationSeverity.blocking);

      await sub.cancel();
      await cubit.close();
    });

    /// @spec §spec:pre-run-validation — a controller with no work envelope
    /// is still asked whether it accepts the program
    group('with no travel limits', () {
      void stubNoEnvelope() => when(() => mockConfigCubit.state).thenReturn(
        MachineConfigurationUpdated(
          configuration: MachineConfiguration(
            settings: {22: const ConfigurationEntry(index: 22, value: '0')},
          ),
        ),
      );

      Future<PreRunValidationCubit> loadWith(CheckModeReport report) async {
        stubNoEnvelope();
        stubFileLoaded();
        when(() => mockLifecycleCubit.state).thenReturn(_operationalIdle());
        when(
          () => mockCheckModeService.validate(any()),
        ).thenAnswer((_) async => report);
        final cubit = buildCubit(checkModeService: mockCheckModeService);
        gcodeEventController.add(
          GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return cubit;
      }

      test('reports the controller\'s findings', () async {
        final cubit = await loadWith(
          CheckModeReport(
            results: const [
              CheckModeLineResult(lineIndex: 0, ok: true),
              CheckModeLineResult(lineIndex: 1, ok: false, errorCode: 22),
            ],
          ),
        );

        verify(() => mockCheckModeService.validate(any())).called(1);
        final state = cubit.state;
        expect(state, isA<PreRunValidationCompleted>());
        expect(
          (state as PreRunValidationCompleted).report.errors.map(
            (e) => (e.stage, e.errorCode),
          ),
          [(ValidationStage.parser, 22)],
        );
        expect(state.startBlocked, isTrue);

        await cubit.close();
      });

      test('leaves a program the controller accepts not validated, since '
          'no envelope was checked', () async {
        final cubit = await loadWith(
          CheckModeReport(
            results: const [CheckModeLineResult(lineIndex: 0, ok: true)],
          ),
        );

        verify(() => mockCheckModeService.validate(any())).called(1);
        expect(cubit.state, PreRunValidationIdle(program: fakeFile));

        await cubit.close();
      });
    });

    /// @spec §spec:pre-run-validation — a refused line ends the run, so a
    /// check-mode finding of any code holds the start
    test('a check-mode finding of any code blocks the start', () async {
      stubConfigAvailable();
      stubNoViolations();
      stubFileLoaded();
      when(() => mockLifecycleCubit.state).thenReturn(_operationalIdle());
      when(() => mockCheckModeService.validate(any())).thenAnswer(
        (_) async => CheckModeReport(
          results: const [
            CheckModeLineResult(lineIndex: 0, ok: true),
            CheckModeLineResult(lineIndex: 1, ok: false, errorCode: 25),
          ],
        ),
      );

      final cubit = buildCubit(checkModeService: mockCheckModeService);
      gcodeEventController.add(
        GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(cubit.state, isA<PreRunValidationCompleted>());
      expect(cubit.state.startBlocked, isTrue);
      expect(cubit.state.canOverride, isTrue);

      await cubit.close();
    });

    test('Stage 1 and Stage 2 reports merged', () async {
      stubConfigAvailable();
      stubFileLoaded();
      when(() => mockLifecycleCubit.state).thenReturn(_operationalIdle());

      // Stage 1: no violations
      stubNoViolations();

      // Stage 2: one warning error (error 20)
      final checkReport = CheckModeReport(
        results: [
          const CheckModeLineResult(lineIndex: 0, ok: false, errorCode: 20),
        ],
      );
      when(
        () => mockCheckModeService.validate(any()),
      ).thenAnswer((_) async => checkReport);

      final cubit = buildCubit(checkModeService: mockCheckModeService);
      final states = <PreRunValidationState>[];
      final sub = cubit.stream.listen(states.add);

      gcodeEventController.add(
        GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final completed = states.whereType<PreRunValidationCompleted>().last;
      // Stage 1 produced 0 errors, Stage 2 produced 1 error
      expect(completed.report.errors, hasLength(1));
      expect(completed.report.errors.first.stage, ValidationStage.parser);

      await sub.cancel();
      await cubit.close();
    });

    test('job start cancels validation', () async {
      stubConfigAvailable();
      stubNoViolations();
      stubFileLoaded();

      // Don't make machine connected so Stage 2 won't run yet
      final cubit = buildCubit(checkModeService: mockCheckModeService);

      gcodeEventController.add(
        GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
      );
      await Future<void>.delayed(Duration.zero);

      // Now simulate job start
      executionController.add(
        ProgramExecutionStarting(
          programFile: fakeFile,
          startTime: DateTime.now(),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      // cancel() should have been called (even though Stage 2 wasn't in progress,
      // the code path is exercised — it's a no-op if not running)
      // The key behavior: no crash, validation state is preserved.
      await cubit.close();
    });

    test('a start that cancels Stage 2 after the work offset moved settles '
        'on a Stage 1 report computed for that offset', () async {
      stubConfigAvailable();
      stubNoViolations();
      stubFileLoaded();
      when(() => mockLifecycleCubit.state).thenReturn(_operationalIdle());
      final validating = Completer<CheckModeReport>();
      when(
        () => mockCheckModeService.validate(any()),
      ).thenAnswer((_) => validating.future);

      final cubit = buildCubit(checkModeService: mockCheckModeService);
      gcodeEventController.add(
        GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
      );
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state, isA<PreRunValidationRunning>());

      // The work offset has moved, and the start is delivered before the
      // coordinates cubit's notification.
      when(() => mockCoordinatesCubit.state).thenReturn(
        MachineCoordinatesUpdated(
          workPosition: null,
          machinePosition: null,
          workCoordinateOffsets: Point.xyz(-10, 0, 0),
        ),
      );
      executionController.add(
        ProgramExecutionStarting(
          programFile: fakeFile,
          startTime: DateTime.now(),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      final settled = cubit.state;
      expect(settled, isA<PreRunValidationCompleted>());
      expect(
        (settled as PreRunValidationCompleted).envelopeClassification,
        isNotNull,
        reason: 'the verdict is a Stage 1 report computed for the new offset',
      );
      verify(
        () => mockEnvelopeChecker.check(
          path: any(named: 'path'),
          envelope: any(named: 'envelope'),
          wco: Point.xyz(-10, 0, 0),
        ),
      ).called(1);

      await cubit.close();
    });

    test('file cleared resets to idle', () async {
      stubConfigAvailable();
      stubNoViolations();
      stubFileLoaded();

      final cubit = buildCubit();
      final states = <PreRunValidationState>[];
      final sub = cubit.stream.listen(states.add);

      // Load file -> run Stage 1
      gcodeEventController.add(
        GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
      );
      await Future<void>.delayed(Duration.zero);

      // Clear file
      gcodeEventController.add(GCodeProcessingCleared(fakeFile));
      await Future<void>.delayed(Duration.zero);

      expect(states.last, isA<PreRunValidationIdle>());

      await sub.cancel();
      await cubit.close();
    });

    test('config becoming available triggers Stage 1', () async {
      // Start without config, file already loaded
      stubFileLoaded();
      stubNoViolations();

      final cubit = buildCubit();
      final states = <PreRunValidationState>[];
      final sub = cubit.stream.listen(states.add);

      // File loads but no config -> stays idle
      gcodeEventController.add(
        GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
      );
      await Future<void>.delayed(Duration.zero);

      // Config becomes available
      stubConfigAvailable();
      configController.add(
        const MachineConfigurationInitial(),
      ); // trigger stream
      await Future<void>.delayed(Duration.zero);

      // Should have run Stage 1
      expect(states.any((s) => s is PreRunValidationRunning), isTrue);

      await sub.cancel();
      await cubit.close();
    });

    test('connected+idle triggers Stage 2 after Stage 1 passed', () async {
      stubConfigAvailable();
      stubNoViolations();
      stubFileLoaded();

      // Start disconnected
      final cubit = buildCubit(checkModeService: mockCheckModeService);
      final states = <PreRunValidationState>[];
      final sub = cubit.stream.listen(states.add);

      // File loads -> Stage 1 runs, passes. Machine disconnected, no Stage 2.
      gcodeEventController.add(
        GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
      );
      await Future<void>.delayed(Duration.zero);

      // Stage 1 completed
      expect(states.whereType<PreRunValidationCompleted>(), isNotEmpty);

      // Now machine becomes connected+idle
      when(() => mockLifecycleCubit.state).thenReturn(_operationalIdle());
      final checkReport = CheckModeReport(results: []);
      when(
        () => mockCheckModeService.validate(any()),
      ).thenAnswer((_) async => checkReport);

      lifecycleController.add(_operationalIdle());
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Stage 2 should have been triggered
      verify(() => mockCheckModeService.validate(any())).called(1);

      await sub.cancel();
      await cubit.close();
    });

    test('a settled Stage 2 does not run again while idle', () async {
      stubConfigAvailable();
      stubNoViolations();
      stubFileLoaded();
      when(() => mockLifecycleCubit.state).thenReturn(_operationalIdle());
      when(
        () => mockCheckModeService.validate(any()),
      ).thenAnswer((_) async => CheckModeReport(results: []));

      final cubit = buildCubit(checkModeService: mockCheckModeService);
      gcodeEventController.add(
        GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
      );
      await Future<void>.delayed(Duration.zero);

      // Lifecycle and configuration emissions that change no validation
      // input: the machine stays connected and idle with the same envelope.
      lifecycleController.add(
        SystemLifecycleState(_operationalIdle().lifecycle, mpgMode: true),
      );
      await Future<void>.delayed(Duration.zero);
      configController.add(mockConfigCubit.state);
      await Future<void>.delayed(Duration.zero);

      verify(() => mockCheckModeService.validate(any())).called(1);

      await cubit.close();
    });

    /// @spec §spec:controller-interpreter-validation — a controller-level
    /// verdict reads the controller's settings
    test('a setting that leaves the envelope as it was runs Stage 2 '
        'again', () async {
      stubConfigAvailable();
      stubNoViolations();
      stubFileLoaded();
      when(() => mockLifecycleCubit.state).thenReturn(_operationalIdle());
      when(
        () => mockCheckModeService.validate(any()),
      ).thenAnswer((_) async => CheckModeReport(results: []));

      final cubit = buildCubit(checkModeService: mockCheckModeService);
      gcodeEventController.add(
        GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
      );
      await Future<void>.delayed(Duration.zero);
      verify(() => mockCheckModeService.validate(any())).called(1);

      // The tool change mode decides how the controller takes M6, and
      // moves no axis.
      final configuration =
          (mockConfigCubit.state as MachineConfigurationUpdated).configuration;
      final changed = MachineConfigurationUpdated(
        configuration: configuration.withSetting(
          const ConfigurationEntry(index: 341, value: '1'),
        ),
      );
      when(() => mockConfigCubit.state).thenReturn(changed);
      configController.add(changed);
      await Future<void>.delayed(Duration.zero);

      verify(() => mockCheckModeService.validate(any())).called(1);
      expect(cubit.state, isA<PreRunValidationCompleted>());

      await cubit.close();
    });

    // The envelope also follows $21, $22, $23, and $27, so a change to
    // any of them reruns the envelope check (§spec:pre-run-validation).
    test(
      'a homing setting that moves the envelope reruns the envelope check',
      () async {
        stubConfigAvailable();
        stubNoViolations();
        stubFileLoaded();

        final cubit = buildCubit();
        gcodeEventController.add(
          GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
        );
        await Future<void>.delayed(Duration.zero);

        // Force-origin with X homing negative puts X on the other side of 0.
        final moved = MachineConfiguration(
          settings: {
            130: const ConfigurationEntry(index: 130, value: '300.0'),
            131: const ConfigurationEntry(index: 131, value: '300.0'),
            132: const ConfigurationEntry(index: 132, value: '100.0'),
            22: const ConfigurationEntry(index: 22, value: '9'),
            23: const ConfigurationEntry(index: 23, value: '1'),
          },
        );
        final movedState = MachineConfigurationUpdated(configuration: moved);
        when(() => mockConfigCubit.state).thenReturn(movedState);
        configController.add(movedState);
        await Future<void>.delayed(Duration.zero);

        verify(
          () => mockEnvelopeChecker.check(
            path: any(named: 'path'),
            envelope: any(named: 'envelope'),
            wco: any(named: 'wco'),
          ),
        ).called(2);

        await cubit.close();
      },
    );

    test('a closed link discards every report in one emission', () async {
      stubConfigAvailable();
      stubNoViolations();
      stubFileLoaded();
      when(() => mockLifecycleCubit.state).thenReturn(_operationalIdle());
      when(() => mockCheckModeService.validate(any())).thenAnswer(
        (_) async => CheckModeReport(
          results: [
            const CheckModeLineResult(lineIndex: 0, ok: false, errorCode: 22),
          ],
        ),
      );

      final cubit = buildCubit(checkModeService: mockCheckModeService);
      gcodeEventController.add(
        GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        (cubit.state as PreRunValidationCompleted).report.hasBlockingErrors,
        isTrue,
      );

      final states = <PreRunValidationState>[];
      final sub = cubit.stream.listen(states.add);

      // The lifecycle reports the closed link before the configuration
      // clears, and reports it again afterwards.
      when(() => mockLifecycleCubit.state).thenReturn(_disconnectedLifecycle);
      lifecycleController.add(_disconnectedLifecycle);
      await Future<void>.delayed(Duration.zero);
      when(
        () => mockConfigCubit.state,
      ).thenReturn(const MachineConfigurationInitial());
      configController.add(const MachineConfigurationInitial());
      await Future<void>.delayed(Duration.zero);
      lifecycleController.add(_disconnectedLifecycle);
      await Future<void>.delayed(Duration.zero);

      expect(states, [isA<PreRunValidationIdle>()]);

      await sub.cancel();
      await cubit.close();
    });

    // A closed link gives no envelope, whatever the configuration cubit
    // holds and whichever notification arrives first.
    for (final lifecycleFirst in [true, false]) {
      test(
        'a closed link leaves no envelope to check against while the '
        'configuration remains (lifecycle '
        '${lifecycleFirst ? 'notifies first' : 'not yet notified'})',
        () async {
          stubConfigAvailable();
          stubNoViolations();
          stubFileLoaded();
          final coordinatesController =
              StreamController<MachineCoordinatesState>.broadcast();
          addTearDown(coordinatesController.close);
          when(
            () => mockCoordinatesCubit.stream,
          ).thenAnswer((_) => coordinatesController.stream);

          final cubit = buildCubit();
          gcodeEventController.add(
            GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
          );
          await Future<void>.delayed(Duration.zero);
          expect(cubit.state, isA<PreRunValidationCompleted>());

          when(
            () => mockLifecycleCubit.state,
          ).thenReturn(_disconnectedLifecycle);
          if (lifecycleFirst) {
            lifecycleController.add(_disconnectedLifecycle);
            await Future<void>.delayed(Duration.zero);
          }
          final moved = MachineCoordinatesUpdated(
            workPosition: null,
            machinePosition: null,
            workCoordinateOffsets: Point.xyz(-10, 0, 0),
          );
          when(() => mockCoordinatesCubit.state).thenReturn(moved);
          coordinatesController.add(moved);
          await Future<void>.delayed(Duration.zero);

          expect(cubit.state, isA<PreRunValidationIdle>());
          verify(
            () => mockEnvelopeChecker.check(
              path: any(named: 'path'),
              envelope: any(named: 'envelope'),
              wco: any(named: 'wco'),
            ),
          ).called(1);

          await cubit.close();
        },
      );
    }

    test(
      'a closed link ends idle when the configuration clears first',
      () async {
        stubConfigAvailable();
        stubNoViolations();
        stubFileLoaded();

        final cubit = buildCubit();
        gcodeEventController.add(
          GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
        );
        await Future<void>.delayed(Duration.zero);
        final states = <PreRunValidationState>[];
        final sub = cubit.stream.listen(states.add);

        when(
          () => mockConfigCubit.state,
        ).thenReturn(const MachineConfigurationInitial());
        configController.add(const MachineConfigurationInitial());
        await Future<void>.delayed(Duration.zero);
        when(() => mockLifecycleCubit.state).thenReturn(_disconnectedLifecycle);
        lifecycleController.add(_disconnectedLifecycle);
        await Future<void>.delayed(Duration.zero);

        expect(states, [isA<PreRunValidationIdle>()]);

        await sub.cancel();
        await cubit.close();
      },
    );

    test('a repeated empty configuration does not run Stage 1', () async {
      stubFileLoaded();
      stubNoViolations();

      final cubit = buildCubit();
      final states = <PreRunValidationState>[];
      final sub = cubit.stream.listen(states.add);

      configController.add(const MachineConfigurationInitial());
      configController.add(const MachineConfigurationInitial());
      await Future<void>.delayed(Duration.zero);

      expect(states, isEmpty);
      verifyNever(
        () => mockEnvelopeChecker.check(
          path: any(named: 'path'),
          envelope: any(named: 'envelope'),
          wco: any(named: 'wco'),
        ),
      );

      await sub.cancel();
      await cubit.close();
    });

    test('a cancelled Stage 2 run drops its late result', () async {
      stubConfigAvailable();
      stubNoViolations();
      stubFileLoaded();
      when(() => mockLifecycleCubit.state).thenReturn(_operationalIdle());
      final verdict = Completer<CheckModeReport>();
      when(
        () => mockCheckModeService.validate(any()),
      ).thenAnswer((_) => verdict.future);

      final cubit = buildCubit(checkModeService: mockCheckModeService);
      gcodeEventController.add(
        GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
      );
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state, isA<PreRunValidationRunning>());

      // The file clears while the controller is still validating it.
      gcodeEventController.add(GCodeProcessingCleared(fakeFile));
      await Future<void>.delayed(Duration.zero);
      verdict.complete(
        CheckModeReport(
          results: [
            const CheckModeLineResult(lineIndex: 0, ok: false, errorCode: 22),
          ],
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state, isA<PreRunValidationIdle>());

      await cubit.close();
    });

    test('Stage 2 exception emits completed with Stage 1 report', () async {
      stubConfigAvailable();
      stubNoViolations();
      stubFileLoaded();
      when(() => mockLifecycleCubit.state).thenReturn(_operationalIdle());

      when(
        () => mockCheckModeService.validate(any()),
      ).thenThrow(Exception('connection lost'));

      final cubit = buildCubit(checkModeService: mockCheckModeService);
      final states = <PreRunValidationState>[];
      final sub = cubit.stream.listen(states.add);

      gcodeEventController.add(
        GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Should still emit completed (with Stage 1 report only)
      expect(states.last, isA<PreRunValidationCompleted>());

      await sub.cancel();
      await cubit.close();
    });

    test('no Stage 2 when checkModeService is null', () async {
      stubConfigAvailable();
      stubNoViolations();
      stubFileLoaded();
      when(() => mockLifecycleCubit.state).thenReturn(_operationalIdle());

      // Build without check mode service
      final cubit = buildCubit();
      final states = <PreRunValidationState>[];
      final sub = cubit.stream.listen(states.add);

      gcodeEventController.add(
        GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
      );
      await Future<void>.delayed(Duration.zero);

      // Should complete with Stage 1 only
      expect(states.last, isA<PreRunValidationCompleted>());
      // No Stage 2 running state with parser stage
      expect(
        states.whereType<PreRunValidationRunning>().where(
          (s) => s.activeStage == .parser,
        ),
        isEmpty,
      );

      await sub.cancel();
      await cubit.close();
    });

    // -- Stage 2: LinuxCNC interpreter validation
    // (§spec:controller-interpreter-validation) --

    test('LinuxCNC routes Stage 2 to the interpreter service', () async {
      stubConfigAvailable();
      stubNoViolations();
      stubFileLoaded();
      when(() => mockLifecycleCubit.state).thenReturn(_operationalIdle());
      when(
        () => mockCommunicationRepository.getConnectionBackend(),
      ).thenAnswer((_) async => ControllerBackend.linuxCnc);
      when(
        () => mockInterpreterService.validate(
          any(),
          contentSha256: any(named: 'contentSha256'),
        ),
      ).thenAnswer((_) async => InterpreterValidationResult.valid);

      final cubit = buildCubit(
        interpreterValidationService: mockInterpreterService,
        communicationRepository: mockCommunicationRepository,
      );
      final states = <PreRunValidationState>[];
      final sub = cubit.stream.listen(states.add);

      gcodeEventController.add(
        GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // The resident controller path is validated through the interpreter.
      verify(
        () => mockInterpreterService.validate('job.ngc', contentSha256: null),
      ).called(1);
      expect(
        states.whereType<PreRunValidationRunning>().any(
          (s) => s.activeStage == .interpreter,
        ),
        isTrue,
        reason: 'Should emit a running state for the interpreter stage',
      );
      expect(states.last, isA<PreRunValidationCompleted>());
      final completed = states.whereType<PreRunValidationCompleted>().last;
      expect(completed.report.hasBlockingErrors, isFalse);

      await sub.cancel();
      await cubit.close();
    });

    // §spec:backend-seam: no layer above the seam assumes a backend.
    test('asks no controller while the link reports no backend, and asks '
        'once it does', () async {
      stubConfigAvailable();
      stubNoViolations();
      stubFileLoaded();
      when(() => mockLifecycleCubit.state).thenReturn(_operationalIdle());
      ControllerBackend? backend;
      when(
        () => mockCommunicationRepository.getConnectionBackend(),
      ).thenAnswer((_) async => backend);
      when(
        () => mockCheckModeService.validate(any()),
      ).thenAnswer((_) async => CheckModeReport(results: const []));

      final cubit = buildCubit(
        checkModeService: mockCheckModeService,
        communicationRepository: mockCommunicationRepository,
      );
      gcodeEventController.add(
        GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      verifyNever(() => mockCheckModeService.validate(any()));
      expect(cubit.state, isA<PreRunValidationCompleted>());

      backend = ControllerBackend.grblHal;
      lifecycleController.add(_operationalIdle());
      await Future<void>.delayed(const Duration(milliseconds: 50));

      verify(() => mockCheckModeService.validate(any())).called(1);

      await cubit.close();
    });

    test('a controller with no Stage 2 validator settles on the Stage 1 '
        'report', () async {
      // The production wiring has an interpreter validator and no check-mode
      // validator. A grblHAL connection then has nothing to run at Stage 2,
      // and validation has to finish rather than stay running.
      stubConfigAvailable();
      stubNoViolations();
      stubFileLoaded();
      when(() => mockLifecycleCubit.state).thenReturn(_operationalIdle());
      when(
        () => mockCommunicationRepository.getConnectionBackend(),
      ).thenAnswer((_) async => ControllerBackend.grblHal);

      final cubit = buildCubit(
        interpreterValidationService: mockInterpreterService,
        communicationRepository: mockCommunicationRepository,
      );
      final states = <PreRunValidationState>[];
      final sub = cubit.stream.listen(states.add);

      gcodeEventController.add(
        GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      verifyNever(
        () => mockInterpreterService.validate(
          any(),
          contentSha256: any(named: 'contentSha256'),
        ),
      );
      expect(states.last, isA<PreRunValidationCompleted>());

      await sub.cancel();
      await cubit.close();
    });

    test('interpreter fault blocks Start, citing the line', () async {
      stubConfigAvailable();
      stubNoViolations();
      stubFileLoaded();
      when(() => mockLifecycleCubit.state).thenReturn(_operationalIdle());
      when(
        () => mockCommunicationRepository.getConnectionBackend(),
      ).thenAnswer((_) async => ControllerBackend.linuxCnc);
      when(
        () => mockInterpreterService.validate(
          any(),
          contentSha256: any(named: 'contentSha256'),
        ),
      ).thenAnswer(
        (_) async => const InterpreterValidationResult(
          ok: false,
          errorText: 'Tool 5 not in tool table',
          lineText: 'T5 M6',
          lineNumber: 2,
        ),
      );

      final cubit = buildCubit(
        interpreterValidationService: mockInterpreterService,
        communicationRepository: mockCommunicationRepository,
      );
      final states = <PreRunValidationState>[];
      final sub = cubit.stream.listen(states.add);

      gcodeEventController.add(
        GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final completed = states.whereType<PreRunValidationCompleted>().last;
      expect(completed.report.hasBlockingErrors, isTrue);
      final interp = completed.report.errors
          .where((e) => e.stage == .interpreter)
          .toList();
      expect(interp, hasLength(1));
      // 1-based interpreter line 2 maps to 0-based index 1.
      expect(interp.single.lineIndex, 1);
      expect(interp.single.severity, ValidationSeverity.blocking);
      expect(interp.single.description, contains('Tool 5 not in tool table'));
      expect(interp.single.description, contains('line 2'));

      await sub.cancel();
      await cubit.close();
    });

    test('interpreter transport failure does not block Start', () async {
      stubConfigAvailable();
      stubNoViolations();
      stubFileLoaded();
      when(() => mockLifecycleCubit.state).thenReturn(_operationalIdle());
      when(
        () => mockCommunicationRepository.getConnectionBackend(),
      ).thenAnswer((_) async => ControllerBackend.linuxCnc);
      when(
        () => mockInterpreterService.validate(
          any(),
          contentSha256: any(named: 'contentSha256'),
        ),
      ).thenThrow(const InterpreterValidationException('bridge unreachable'));

      final cubit = buildCubit(
        interpreterValidationService: mockInterpreterService,
        communicationRepository: mockCommunicationRepository,
      );
      final states = <PreRunValidationState>[];
      final sub = cubit.stream.listen(states.add);

      gcodeEventController.add(
        GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // An inconclusive check settles on the Stage 1 report — no block.
      final completed = states.whereType<PreRunValidationCompleted>().last;
      expect(completed.report.hasBlockingErrors, isFalse);

      await sub.cancel();
      await cubit.close();
    });

    /// @spec §spec:controller-interpreter-validation — a controller whose
    /// validation service predates the request key gives no verdict, and
    /// the operator is told while that is the link's last outcome.
    group('an outdated validation service', () {
      late MockUserTasksRepository tasks;
      late FakeConnectionStateProvider link;
      late PreRunValidationCubit cubit;
      late List<PreRunValidationState> states;
      late StreamSubscription<PreRunValidationState> sub;

      /// The ids of the validation tasks last handed over.
      List<String> handedOver() => [
        for (final task
            in verify(
                  () => tasks.replaceConditionTasks(
                    UserTaskSource.programValidation,
                    captureAny(),
                    session: any(named: 'session'),
                  ),
                ).captured.last
                as List<UserTask>)
          task.id,
      ];

      void stubValidation(Exception failure) => when(
        () => mockInterpreterService.validate(
          any(),
          contentSha256: any(named: 'contentSha256'),
        ),
      ).thenThrow(failure);

      Future<void> load() async {
        gcodeEventController.add(
          GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      setUp(() {
        registerFallbackValue(<UserTask>[]);
        registerFallbackValue(UserTaskSource.programValidation);
        tasks = MockUserTasksRepository();
        link = FakeConnectionStateProvider.opened();
        stubConfigAvailable();
        stubNoViolations();
        stubFileLoaded();
        when(() => mockLifecycleCubit.state).thenReturn(_operationalIdle());
        when(
          () => mockCommunicationRepository.getConnectionBackend(),
        ).thenAnswer((_) async => ControllerBackend.linuxCnc);
        cubit = buildCubit(
          interpreterValidationService: mockInterpreterService,
          communicationRepository: mockCommunicationRepository,
          userTasksRepository: tasks,
          link: link,
        );
        states = [];
        sub = cubit.stream.listen(states.add);
      });

      tearDown(() async {
        await sub.cancel();
        await cubit.close();
        await link.close();
      });

      test('shows the update task and does not block Start', () async {
        stubValidation(
          const InterpreterValidationOutdatedException('no request key'),
        );

        await load();

        expect(handedOver(), contains(UserTaskIds.validationServiceOutdated));
        final completed = states.whereType<PreRunValidationCompleted>().last;
        expect(completed.report.hasBlockingErrors, isFalse);
      });

      test(
        'is not asked again for the same program on the same link',
        () async {
          stubValidation(
            const InterpreterValidationOutdatedException('no request key'),
          );
          await load();

          lifecycleController.add(_operationalIdle());
          await Future<void>.delayed(const Duration(milliseconds: 50));

          verify(
            () => mockInterpreterService.validate(
              any(),
              contentSha256: any(named: 'contentSha256'),
            ),
          ).called(1);
        },
      );

      test('the task goes when the link closes', () async {
        stubValidation(
          const InterpreterValidationOutdatedException('no request key'),
        );
        await load();

        link.emit(const CncDisconnected());
        final disconnected = SystemLifecycleState(
          SystemLifecycle.disconnected(),
        );
        when(() => mockLifecycleCubit.state).thenReturn(disconnected);
        lifecycleController.add(disconnected);
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(
          handedOver(),
          isNot(contains(UserTaskIds.validationServiceOutdated)),
        );
      });

      test('any other failure shows no update task', () async {
        stubValidation(const InterpreterValidationException('unreachable'));

        await load();

        expect(
          handedOver(),
          isNot(contains(UserTaskIds.validationServiceOutdated)),
        );
      });
    });

    /// @spec §spec:work-envelope-protection — PreRunValidationCubit includes envelope classification
    test(
      'Stage 1 includes ToolpathEnvelopeClassification in completed state',
      () async {
        stubConfigAvailable();
        stubNoViolations();

        final cubit = buildCubit();
        final states = <PreRunValidationState>[];
        final sub = cubit.stream.listen(states.add);

        stubFileLoaded();
        gcodeEventController.add(
          GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
        );
        await Future<void>.delayed(Duration.zero);

        final completed = states.whereType<PreRunValidationCompleted>().last;
        expect(completed.envelopeClassification, isNotNull);
        expect(completed.envelopeClassification!.status, EnvelopeStatus.valid);

        await sub.cancel();
        await cubit.close();
      },
    );

    /// @spec §spec:pre-run-validation — a character no line may carry is
    /// found in Stage 1, needs no controller, and no override lifts it
    group('a character in code that no line may carry', () {
      const program = '(Ø6 mm)\nG0 X10\nG1 Y20°\n';

      test('is found in Stage 1, holds Stage 2 back, and cannot be '
          'overridden', () async {
        stubConfigAvailable();
        stubNoViolations();
        fakeFile = FakeGCodeFile(content: program);
        stubFileLoaded();
        when(() => mockLifecycleCubit.state).thenReturn(_operationalIdle());
        when(
          () => mockCheckModeService.validate(any()),
        ).thenAnswer((_) async => CheckModeReport(results: []));

        final cubit = buildCubit(checkModeService: mockCheckModeService);
        gcodeEventController.add(
          GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));

        final state = cubit.state;
        expect(state, isA<PreRunValidationCompleted>());
        final finding = (state as PreRunValidationCompleted).report.errors
            .singleWhere((e) => e.stage == ValidationStage.characters);
        expect(finding.lineIndex, 2);
        expect(finding.column, 6);
        expect(state.startBlocked, isTrue);
        expect(state.canOverride, isFalse);
        verifyNever(() => mockCheckModeService.validate(any()));

        cubit.setOverride(true);

        expect(cubit.state.overridden, isFalse);
        expect(cubit.state.startBlocked, isTrue);

        await cubit.close();
      });

      test('is reported with no controller connected', () async {
        fakeFile = FakeGCodeFile(content: program);
        stubFileLoaded();

        final cubit = buildCubit();
        gcodeEventController.add(
          GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
        );
        await Future<void>.delayed(Duration.zero);

        expect(cubit.state.startBlocked, isTrue);
        expect(
          (cubit.state as PreRunValidationCompleted).report.errors.single.stage,
          ValidationStage.characters,
        );

        await cubit.close();
      });

      test(
        'leaves an envelope finding overridable when there is none',
        () async {
          stubConfigAvailable();
          stubViolations();
          stubFileLoaded();

          final cubit = buildCubit();
          gcodeEventController.add(
            GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
          );
          await Future<void>.delayed(Duration.zero);
          cubit.setOverride(true);

          expect(cubit.state.canOverride, isTrue);
          expect(cubit.state.startBlocked, isFalse);

          await cubit.close();
        },
      );
    });

    group('transition table audit', () {
      /// @spec §spec:fsm-type-safety — Exhaustive sealed-type transition validation
      test('valid transitions from Idle', () {
        const idle = PreRunValidationIdle();
        final running = PreRunValidationRunning(
          program: _auditProgram,
          activeStage: .envelope,
        );
        final completed = PreRunValidationCompleted(
          program: _auditProgram,
          report: ValidationReport.empty,
        );

        expect(PreRunValidationCubit.isValidTransition(idle, running), isTrue);
        expect(PreRunValidationCubit.isValidTransition(idle, idle), isTrue);
        expect(
          PreRunValidationCubit.isValidTransition(idle, completed),
          isFalse,
        );
      });

      test('reading a program may begin from every state', () {
        const reading = PreRunValidationReading();
        final states = <PreRunValidationState>[
          const PreRunValidationIdle(),
          reading,
          PreRunValidationUnreadable(_auditProgram),
          PreRunValidationRunning(
            program: _auditProgram,
            activeStage: .envelope,
          ),
          PreRunValidationCompleted(
            program: _auditProgram,
            report: ValidationReport.empty,
          ),
        ];

        for (final source in states) {
          expect(
            PreRunValidationCubit.isValidTransition(source, reading),
            isTrue,
            reason: '${source.runtimeType}',
          );
        }
      });

      test('valid transitions from Reading', () {
        const reading = PreRunValidationReading();

        expect(
          PreRunValidationCubit.isValidTransition(
            reading,
            const PreRunValidationIdle(),
          ),
          isTrue,
        );
        expect(
          PreRunValidationCubit.isValidTransition(
            reading,
            PreRunValidationRunning(
              program: _auditProgram,
              activeStage: .envelope,
            ),
          ),
          isTrue,
        );
      });

      test('valid transitions from Running', () {
        const idle = PreRunValidationIdle();
        final running = PreRunValidationRunning(
          program: _auditProgram,
          activeStage: .envelope,
        );
        final running2 = PreRunValidationRunning(
          program: _auditProgram,
          activeStage: .parser,
        );
        final completed = PreRunValidationCompleted(
          program: _auditProgram,
          report: ValidationReport.empty,
        );

        expect(
          PreRunValidationCubit.isValidTransition(running, completed),
          isTrue,
        );
        expect(
          PreRunValidationCubit.isValidTransition(running, running2),
          isTrue,
        );
        expect(PreRunValidationCubit.isValidTransition(running, idle), isTrue);
      });

      test('valid transitions from Completed', () {
        const idle = PreRunValidationIdle();
        final running = PreRunValidationRunning(
          program: _auditProgram,
          activeStage: .envelope,
        );
        final completed = PreRunValidationCompleted(
          program: _auditProgram,
          report: ValidationReport.empty,
        );
        final completed2 = PreRunValidationCompleted(
          program: _auditProgram,
          report: ValidationReport(errors: []),
        );

        expect(
          PreRunValidationCubit.isValidTransition(completed, running),
          isTrue,
        );
        expect(
          PreRunValidationCubit.isValidTransition(completed, idle),
          isTrue,
        );
        expect(
          PreRunValidationCubit.isValidTransition(completed, completed2),
          isTrue,
        );
      });

      test('exhaustive source-state mapping — every state is a source', () {
        const idle = PreRunValidationIdle();
        final running = PreRunValidationRunning(
          program: _auditProgram,
          activeStage: .envelope,
        );
        final completed = PreRunValidationCompleted(
          program: _auditProgram,
          report: ValidationReport.empty,
        );

        final allStates = <PreRunValidationState>[
          idle,
          const PreRunValidationReading(),
          PreRunValidationUnreadable(_auditProgram),
          running,
          completed,
        ];

        for (final source in allStates) {
          final hasValidTarget = allStates.any(
            (target) => PreRunValidationCubit.isValidTransition(source, target),
          );
          expect(
            hasValidTarget,
            isTrue,
            reason: '${source.runtimeType} must have at least one valid target',
          );
        }
      });
    });
  });
}

final _auditProgram = GCodeFile(filename: 'audit.nc', content: 'G0 X0');
