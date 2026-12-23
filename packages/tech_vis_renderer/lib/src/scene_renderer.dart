import 'package:vector_math/vector_math_64.dart' as vm;

import 'frame_context.dart';
import 'scene_element.dart';
import 'scene_style.dart';

/// Renderer of a scene of `tech_vis` primitives, in any engine.
///
/// Consumes scene categories and draws them. The interface carries no
/// Flutter types and no engine types, so the layers above it stay
/// framework-free. The rendered view is a widget the implementation
/// builds itself, which the composition root takes from it and gives to
/// the app.
abstract class SceneRenderer {
  /// Initialize the renderer.
  Future<bool> initialize();

  /// Update a single category's scene elements in the renderer.
  Future<void> updateCategory(String name, SceneCategory? category);

  /// Set camera position and target, in the scene's coordinates.
  void setCameraState({
    required vm.Vector3 position,
    required vm.Vector3 target,
  });

  /// Prepare the frame for rendering (billboard placement, material
  /// params).
  void prepareFrame(FrameContext context);

  /// Redraws the label of the callout [calloutId] with [text], in place.
  ///
  /// Applies to a callout whose label is live text: its texture lasts the
  /// callout's lifetime and its pixels are redrawn. At most one redraw
  /// runs at a time, and newer text replaces any text waiting for it. Text
  /// set before the callout is built is drawn once it is
  /// (§spec:live-label-textures).
  void updateCalloutText(String calloutId, String text);

  /// Draw every category built from now on with the colors and line
  /// styles [resolver] gives each primitive's key.
  void setStyleResolver(SceneStyleResolver resolver);

  /// Release resources.
  void dispose();

  /// Whether the renderer has been initialized.
  bool get isInitialized;

  /// The camera of the latest frame, or null before the first camera
  /// state arrives.
  ViewCamera? get viewCamera;

  /// Moves the line segments of the named category to [endpoints], each a
  /// start and end point, without rebuilding them.
  ///
  /// [endpoints] has the count and order of the segments the category was
  /// last built with. A count that differs is logged and ignored
  /// (§spec:frame-budget). The renderer keeps [endpoints], so the caller
  /// passes a list it no longer changes.
  ///
  /// Applies to a category the renderer builds from separately placed
  /// segments, the one that holds a [MovableSegmentsElement]. A renderer
  /// logs and ignores any other category.
  void updateLineEndpoints(
    String name,
    List<(vm.Vector3, vm.Vector3)> endpoints,
  );

  /// Draws the lines of the named category at [opacity] of their theme
  /// strength, from 0 to 1, without rebuilding them.
  ///
  /// Updates material parameters on the existing geometry only
  /// (§spec:frame-budget). Applies to the categories [updateLineEndpoints]
  /// applies to; a renderer logs and ignores any other.
  void setCategoryOpacity(String name, double opacity);

  /// Places the category named [name] in world space with [transform], a
  /// rigid transform in the scene's coordinate convention. A category given
  /// none sits at the identity.
  ///
  /// Moves existing geometry without rebuilding it or uploading its vertex
  /// buffers again, and holds for the category's later builds. Billboards,
  /// markers and callouts in the category keep their pixel size and face
  /// the camera (§spec:reference-frame-transforms).
  void setCategoryTransform(String name, vm.Matrix4 transform);

  /// Dims the lines of the category named [name] behind [cursor], and
  /// highlights those from [cursor] up to [windowEnd], read against the
  /// progress each line carries. The highlighted lines glow in
  /// [windowGlow], or in white when it is null.
  ///
  /// A null [cursor] or [windowEnd] turns that part off. Updates material
  /// parameters on the existing geometry only (§spec:frame-budget), and
  /// holds for the category's later builds. Lines that carry no progress
  /// are left as they are.
  void setCategoryProgress(
    String name,
    double? cursor, {
    double? windowEnd,
    SceneColor? windowGlow,
  });

  /// Replace the named category with [category], which differs from the
  /// last one pushed only in per-vertex line color.
  ///
  /// Rewrites the vertex colors of the existing line geometry in place.
  /// Rebuilds the category as [updateCategory] does when its line layout no
  /// longer matches, or when its [ProgramLinesElement] holds a program other
  /// than the one built.
  Future<void> recolorCategory(String name, SceneCategory category);
}
