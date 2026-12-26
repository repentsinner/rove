import 'dart:async';

import 'package:gcode_core/gcode_core.dart';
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

class MockCheckModeValidationService extends Mock
    implements CheckModeValidationService {}

class MockMachineCoordinatesCubit extends Mock
    implements MachineCoordinatesCubit {}

class MockUserTasksRepository extends Mock implements UserTasksRepository {}

class FakeGCodeFile extends Fake implements GCodeFile {
  @override
  final String content;

  @override
  final String filename;

  FakeGCodeFile({this.content = 'G0 X10\nG1 Y20', this.filename = 'test.nc'});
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

ControllerProgramValidator? _checkMode(CheckModeValidationService? service) =>
    service == null ? null : CheckModeProgramValidator(service);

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
  late MockUserTasksRepository mockUserTasksRepo;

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
    registerFallbackValue(UserTaskSource.programValidation);
    registerFallbackValue(<UserTask>[]);
    registerFallbackValue(
      UserTask(
        id: 'fallback',
        type: UserTaskType.error,
        source: UserTaskSource.programExecution,
        title: 'fallback',
        description: 'fallback',
        defaultAction: dismissAction,
      ),
    );
  });

  setUp(() {
    mockGCodeService = MockGCodeProcessingService();
    mockLifecycleCubit = MockSystemLifecycleCubit();
    mockConfigCubit = MockMachineConfigurationCubit();
    mockCoordinatesCubit = MockMachineCoordinatesCubit();
    mockExecutionBloc = MockProgramExecutionBloc();
    mockEnvelopeChecker = MockEnvelopeViolationChecker();
    mockCheckModeService = MockCheckModeValidationService();
    mockUserTasksRepo = MockUserTasksRepository();

    gcodeEventController = StreamController<GCodeProcessingEvent>.broadcast();
    lifecycleController = StreamController<SystemLifecycleState>.broadcast();
    configController = StreamController<MachineConfigurationState>.broadcast();
    executionController = StreamController<ProgramExecutionState>.broadcast();

    fakePath = FakeGCodePath();
    fakeFile = FakeGCodeFile();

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
      },
      userTasksRepository: mockUserTasksRepo,
      communicationRepository: SenderPacedLink(),
    );
  }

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

  void stubFileLoaded() {
    when(() => mockGCodeService.hasValidFile).thenReturn(true);
    when(() => mockGCodeService.currentFile).thenReturn(fakeFile);
    when(() => mockGCodeService.currentParsedData).thenReturn(fakePath);
    when(
      () => mockGCodeService.currentParseKey,
    ).thenAnswer((_) => _loadKey(fakeFile));
  }

  void stubViolations() {
    when(
      () => mockEnvelopeChecker.check(
        path: any(named: 'path'),
        envelope: any(named: 'envelope'),
        wco: any(named: 'wco'),
      ),
    ).thenReturn(
      EnvelopeViolationReport(
        violations: [
          SegmentViolation(
            segmentIndex: 0,
            lineNumber: 1,
            violatedAxes: {Axis.x},
            overageAmounts: {Axis.x: 5.0},
          ),
        ],
      ),
    );
  }

  void stubNoViolations() {
    when(
      () => mockEnvelopeChecker.check(
        path: any(named: 'path'),
        envelope: any(named: 'envelope'),
        wco: any(named: 'wco'),
      ),
    ).thenReturn(EnvelopeViolationReport(violations: []));
  }

  /// The validation tasks the cubit last handed to the repository.
  List<UserTask> handedOver() => List.of(
    verify(
          () => mockUserTasksRepo.replaceConditionTasks(
            .programValidation,
            captureAny(),
            session: any(named: 'session'),
          ),
        ).captured.last
        as Iterable<UserTask>,
  );

  /// The ids of the envelope and parser tasks last handed over.
  Iterable<String> findingTaskIds() => handedOver()
      .map((task) => task.id)
      .where(
        const {
          UserTaskIds.validationEnvelopeViolation,
          UserTaskIds.validationParserError,
        }.contains,
      );

  group('Validation results → UserTasks', () {
    test(
      'reports envelope violation UserTask on Stage 1 blocking errors',
      () async {
        stubConfigAvailable();
        stubViolations();

        final cubit = buildCubit();

        stubFileLoaded();
        gcodeEventController.add(
          GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
        );
        await Future<void>.delayed(Duration.zero);

        expect(
          handedOver(),
          contains(
            isA<UserTask>()
                .having(
                  (t) => t.id,
                  'id',
                  UserTaskIds.validationEnvelopeViolation,
                )
                .having((t) => t.type, 'type', UserTaskType.error),
          ),
        );

        await cubit.close();
      },
    );

    test('clears validation UserTasks when validation passes', () async {
      stubConfigAvailable();
      stubNoViolations();

      final cubit = buildCubit();

      stubFileLoaded();
      gcodeEventController.add(
        GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
      );
      await Future<void>.delayed(Duration.zero);

      expect(findingTaskIds(), isEmpty);

      await cubit.close();
    });

    test('reports parser error UserTask on Stage 2 blocking errors', () async {
      stubConfigAvailable();
      stubNoViolations();

      when(() => mockLifecycleCubit.state).thenReturn(_operationalIdle());

      when(() => mockCheckModeService.validate(any())).thenAnswer(
        (_) async => CheckModeReport(
          results: [
            const CheckModeLineResult(lineIndex: 0, ok: false, errorCode: 22),
          ],
        ),
      );

      final cubit = buildCubit(checkModeService: mockCheckModeService);

      stubFileLoaded();
      gcodeEventController.add(
        GCodeProcessingCompleted(fakePath, key: _loadKey(fakeFile)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(
        handedOver(),
        contains(
          isA<UserTask>()
              .having((t) => t.id, 'id', UserTaskIds.validationParserError)
              .having((t) => t.type, 'type', UserTaskType.error),
        ),
      );

      await cubit.close();
    });

    test('clears validation UserTasks on file clear', () async {
      final cubit = buildCubit();

      gcodeEventController.add(GCodeProcessingCleared(fakeFile));
      await Future<void>.delayed(Duration.zero);

      expect(findingTaskIds(), isEmpty);

      await cubit.close();
    });
  });
}
