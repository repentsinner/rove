import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

class MockGCodeProcessingService extends Mock
    implements GCodeProcessingService {
  @override
  Stream<GCodeProcessingEvent> get events => const Stream.empty();
  @override
  bool get hasValidFile => false;
}

// Create mocks for SceneManager dependencies using bloc_test MockCubit
// which properly handles the stream getter on BlocBase
class MockRouteManagementCubit extends MockCubit<RouteManagementState>
    implements RouteManagementCubit {
  @override
  Stream<void> get routesRebuilt => const Stream.empty();
}

class MockMachineConfigurationCubit extends MockCubit<MachineConfigurationState>
    implements MachineConfigurationCubit {}

class MockMachineCoordinatesCubit extends MockCubit<MachineCoordinatesState>
    implements MachineCoordinatesCubit {}

class MockSystemLifecycleCubit extends MockCubit<SystemLifecycleState>
    implements SystemLifecycleCubit {}

class MockCameraDirectorService extends Mock implements CameraDirectorService {}

class MockProgramExecutionBloc
    extends MockBloc<ProgramExecutionEvent, ProgramExecutionState>
    implements ProgramExecutionBloc {}

void main() {
  group('SceneManager Integration Tests', () {
    late MockRouteManagementCubit mockRouteManagementCubit;
    late MockMachineConfigurationCubit mockMachineConfigurationCubit;
    late MockMachineCoordinatesCubit mockMachineCoordinatesCubit;
    late MockSystemLifecycleCubit mockSystemLifecycleCubit;
    late MockCameraDirectorService mockCameraDirectorService;
    late MockProgramExecutionBloc mockProgramExecutionBloc;

    setUp(() {
      mockRouteManagementCubit = MockRouteManagementCubit();
      mockMachineConfigurationCubit = MockMachineConfigurationCubit();
      mockMachineCoordinatesCubit = MockMachineCoordinatesCubit();
      mockSystemLifecycleCubit = MockSystemLifecycleCubit();
      when(
        () => mockSystemLifecycleCubit.state,
      ).thenReturn(SystemLifecycleState(SystemLifecycle.disconnected()));
      mockCameraDirectorService = MockCameraDirectorService();
      mockProgramExecutionBloc = MockProgramExecutionBloc();
    });

    test('scene manager initializes with empty scene', () async {
      final sceneManager = SceneManager(
        cubitSceneContributors(
          routes: mockRouteManagementCubit,
          configuration: mockMachineConfigurationCubit,
          coordinates: mockMachineCoordinatesCubit,
          lifecycle: mockSystemLifecycleCubit,
          execution: mockProgramExecutionBloc,
        ),
        CubitSceneSnapshots(
          coordinates: mockMachineCoordinatesCubit,
          routes: mockRouteManagementCubit,
          lifecycle: mockSystemLifecycleCubit,
          execution: mockProgramExecutionBloc,
          performance: _PerformanceCubit(),
        ),
        mockCameraDirectorService,
        MockGCodeProcessingService(),
        const _FixedWidthLabelText(),
      );

      // SceneManager now auto-initializes in constructor
      expect(sceneManager.initialized, true);
    });

    test('scene manager handles machine position updates', () async {
      final sceneManager = SceneManager(
        cubitSceneContributors(
          routes: mockRouteManagementCubit,
          configuration: mockMachineConfigurationCubit,
          coordinates: mockMachineCoordinatesCubit,
          lifecycle: mockSystemLifecycleCubit,
          execution: mockProgramExecutionBloc,
        ),
        CubitSceneSnapshots(
          coordinates: mockMachineCoordinatesCubit,
          routes: mockRouteManagementCubit,
          lifecycle: mockSystemLifecycleCubit,
          execution: mockProgramExecutionBloc,
          performance: _PerformanceCubit(),
        ),
        mockCameraDirectorService,
        MockGCodeProcessingService(),
        const _FixedWidthLabelText(),
      );

      // Update machine position using Point
      final machinePosition = Point.create(x: 10, y: 20, z: 5);
      sceneManager.updateMachinePosition(machinePosition);

      // Verify machine position is stored
      expect(sceneManager.currentMachinePosition, isNotNull);
      expect(sceneManager.currentMachinePosition!.x, equals(10));
      expect(sceneManager.currentMachinePosition!.y, equals(20));
      expect(sceneManager.currentMachinePosition!.z, equals(5));
    });
  });
}

/// Sets text at a fixed width per character, enough for the scene manager
/// to compose its labels.
class _FixedWidthLabelText implements LabelTextResolver {
  const _FixedWidthLabelText();

  @override
  BillboardContent resolve(TextRequest request, LabelType type) =>
      BillboardContent(
        value: LabelText(request.text, type),
        widthPixels: request.text.length * request.heightPixels / 2,
        heightPixels: request.heightPixels,
      );

  @override
  BillboardContent label(
    String text,
    LabelType type, {
    Iterable<String> liveTexts = const [],
  }) =>
      resolve(TextRequest(text: text, heightPixels: _labelHeightPixels), type);

  /// Height every [label] is set at, in pixels.
  static const _labelHeightPixels = 16.0;
}

/// A performance cubit the scene's snapshots hold. The scene reads its
/// overrides only for a run whose time profile is known, which these
/// tests do not give, so it answers nothing.
class _PerformanceCubit extends Mock implements MachinePerformanceCubit {}
