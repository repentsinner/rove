import 'package:tech_vis/tech_vis.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// Per-frame context the renderer reads before drawing a frame.
///
/// Carries the lens and the viewport the camera frames for. The renderer
/// projects through them and sizes every screen-space element by them,
/// and holds neither, so framing and sizing read one lens. An app that
/// needs more per frame extends it.
class FrameContext {
  /// Viewport size in logical pixels, width then height.
  final vm.Vector2 viewportSize;
  final double devicePixelRatio;

  /// Vertical field of view of the camera's lens, in radians.
  final double verticalFovRadians;

  const FrameContext({
    required this.viewportSize,
    required this.devicePixelRatio,
    required this.verticalFovRadians,
  });
}

/// The camera a frame draws with, in the scene's coordinate convention.
///
/// Viewport overlays, such as the navigation cube, read it so they turn
/// with the scene the renderer draws.
class ViewCamera {
  const ViewCamera({required this.camera, required this.target});

  /// The camera's position and axes.
  final CameraBasis camera;

  /// The point the camera orbits and looks at.
  final vm.Vector3 target;
}
