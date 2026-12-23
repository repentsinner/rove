import 'package:camera_rig/camera_rig.dart' show Lens;
import 'package:cnc_machine_domain/cnc_machine_domain.dart' show MachineFront;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart' show FramingTarget;
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'mock_blocs.dart';

class MockCameraDirectorService extends Mock implements CameraDirectorService {}

class MockSceneManager extends Mock implements SceneManager {}

class MockCncSceneRendererBackend extends Mock
    implements CncSceneRendererBackend {}

class MockCncSceneTheme extends Mock implements CncSceneTheme {}

class _FakeFrameContext extends Fake implements FrameContext {}

/// The services and blocs the [Visualizer] reads, mocked so it renders a
/// stand-in for the 3D view and records the calls it makes.
class VisualizerHarness {
  VisualizerHarness() {
    registerFallbackValue(_FakeFrameContext());

    registerFallbackValue(const FramingTarget());
    when(() => camera.frame(any())).thenAnswer((_) => cameraPose);
    when(() => sceneManager.framingTarget).thenAnswer((_) => framingTarget);
    when(() => camera.lens).thenAnswer((_) => cameraLens);
    when(() => camera.viewport).thenAnswer((_) => cameraViewport);

    when(() => backend.initialize()).thenAnswer((_) async => true);
    when(() => backend.isInitialized).thenReturn(true);

    // The navigation cube faces the operator and draws in the theme's colors.
    when(() => sceneManager.machineFront).thenReturn(MachineFront.positiveY);
    registerFallbackValue(LineCategory.overlay);
    when(() => theme.colorOf(any())).thenReturn(const SceneColor(1, 1, 1, 1));
  }

  final camera = MockCameraDirectorService();
  final sceneManager = MockSceneManager();
  final backend = MockCncSceneRendererBackend();
  final theme = MockCncSceneTheme();
  final performance = MockPerformanceMonitoringBloc();

  /// Key of the stand-in for the 3D view that [buildView] returns.
  static const viewKey = Key('renderer-view');

  /// Builds the stand-in for the 3D view, as the shell supplies the bound
  /// renderer's view. It is opaque to hit tests, as the renderer's texture
  /// is, so gestures reach the Visualizer's detectors.
  Widget buildView() => const ColoredBox(
    key: viewKey,
    color: Color(0x00000000),
    child: SizedBox.expand(),
  );

  /// What [SceneManager.framingTarget] publishes; reassign to move it.
  FramingTarget framingTarget = FramingTarget(subject: vm.Vector3(1, 2, 3));

  /// What [CameraDirectorService.frame] returns; reassign to move the
  /// camera.
  CameraPose cameraPose = cameraAt(azimuthDegrees: 45);

  /// The lens [CameraDirectorService.lens] reports; reassign to change it.
  Lens cameraLens = const Lens(verticalFieldOfView: 0.7);

  /// The viewport [CameraDirectorService.viewport] reports.
  final cameraViewport = vm.Vector2(640, 480);

  static CameraPose cameraAt({required double azimuthDegrees}) => CameraPose(
    eye: vm.Vector3(100, 100, 100),
    target: vm.Vector3.zero(),
    yaw: vm.radians(azimuthDegrees),
    pitch: vm.radians(30),
    distance: 173.2,
    right: vm.Vector3(1, 0, 0),
    up: vm.Vector3(0, 0, 1),
  );

  /// [child] under the providers the [Visualizer] reads, with [theme] in
  /// place of the harness's own.
  Widget wrap(Widget child, {CncSceneTheme? theme}) => MultiProvider(
    providers: [
      Provider<CncSceneTheme>.value(value: theme ?? this.theme),
      RepositoryProvider<CameraDirectorService>.value(value: camera),
      RepositoryProvider<SceneManager>.value(value: sceneManager),
      RepositoryProvider<CncSceneRendererBackend>.value(value: backend),
      BlocProvider<PerformanceMonitoringBloc>.value(value: performance),
    ],
    child: child,
  );
}
