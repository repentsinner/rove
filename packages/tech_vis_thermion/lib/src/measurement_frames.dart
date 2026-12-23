import 'package:tech_vis/tech_vis.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// The transform of [billboard]'s quad for one frame, in the space
/// [convention] declares, at [worldUnitsPerPixel] world units per pixel at
/// its anchor.
///
/// The quad is one unit tall and as wide as the content's aspect ratio,
/// with its origin at the content's bottom-left corner. The transform
/// scales it to the content's pixel height, turns it to face the viewer
/// or into its coplanar plane, moves it by its screen offset, and puts
/// its alignment point on the anchor. Since the alignment lives in the
/// transform, one quad serves a billboard whose alignment changes from
/// frame to frame, such as a dimension's text when it moves onto a
/// leader.
vm.Matrix4 billboardPlacement(
  BillboardPrimitive billboard,
  CameraBasis camera,
  double worldUnitsPerPixel, {
  required CoordinateConvention convention,
}) {
  final content = billboard.content;
  final scale = content.heightPixels * worldUnitsPerPixel;
  final width = content.widthPixels / content.heightPixels * scale;
  final (right, up, normal) = switch (billboard.orientation) {
    CoplanarOrientation(:final normal, :final right) => (
      right,
      convention.cross(normal, right),
      normal,
    ),
    ViewerFacingOrientation() => (camera.right, camera.up, camera.toViewer),
  };
  final offset = billboard.offset;
  final position = offset == null
      ? billboard.anchor
      : billboardOffsetPosition(
          anchor: billboard.anchor,
          direction: offset.direction,
          offsetPixels: offset.pixels,
          worldUnitsPerPixel: worldUnitsPerPixel,
          camera: camera,
        );
  final alignment = billboard.alignment;
  final origin =
      position - right * (alignment.x * width) - up * (alignment.y * scale);
  final scaledRight = right * scale;
  final scaledUp = up * scale;
  return vm.Matrix4.zero()
    ..setColumn(0, vm.Vector4(scaledRight.x, scaledRight.y, scaledRight.z, 0))
    ..setColumn(1, vm.Vector4(scaledUp.x, scaledUp.y, scaledUp.z, 0))
    ..setColumn(2, vm.Vector4(normal.x, normal.y, normal.z, 0))
    ..setColumn(3, vm.Vector4(origin.x, origin.y, origin.z, 1));
}

/// One frame of a dimension, laid onto a fixed pool of
/// [DimensionElement.maxLines] line segments and one label.
///
/// A dimension's line count changes when its text falls back to a leader,
/// so the renderer keeps a segment for every line it can emit and hides
/// the ones a frame leaves empty.
class DimensionFrame {
  const DimensionFrame._(this.segments, this.label);

  /// The frame of a dimension that emitted [primitives].
  factory DimensionFrame.of(List<Primitive> primitives) {
    final lines = primitives.whereType<LinePrimitive>().toList();
    return DimensionFrame._(
      List.unmodifiable([
        for (var i = 0; i < DimensionElement.maxLines; i++)
          i < lines.length ? lines[i] : null,
      ]),
      primitives.whereType<BillboardPrimitive>().firstOrNull,
    );
  }

  /// The line each pool segment draws, or null for a hidden segment.
  final List<LinePrimitive?> segments;

  /// The value text, or null when the dimension emitted nothing.
  final BillboardPrimitive? label;

  /// The transform of pool segment [index]'s unit segment for
  /// this frame, along its line, or null when the segment is hidden.
  vm.Matrix4? segmentTransform(int index) => switch (segments[index]) {
    final line? => lineSegmentTransform(line.start, line.end),
    null => null,
  };
}

/// Rebuilds a ground grid each frame and reports when it needs redrawing.
///
/// A grid's lines and labels lie at fixed world positions for a given
/// step; only their pixel widths depend on the camera, and the line
/// material applies those. So the renderer redraws the grid only when its
/// step or its style changes. The step and the style are the key of the
/// grid drawn (§spec:memoized-derivations).
class GroundGridTracker {
  GroundGridTracker(this.element);

  /// The ground plane the grid draws.
  final GroundPlaneElement element;

  double? _previousStep;
  double? _drawingStep;
  Object? _drawingStyle;

  /// The grid for this frame when its step or [style] differs from the
  /// grid drawn or drawing, else null.
  ///
  /// [style] stands for the palette and label style the grid is drawn in,
  /// and is compared by identity. Each frame passes its step on to the
  /// next, so the step holds near a step boundary. [text] sets the grid
  /// labels. Returns null when [target] is behind the camera.
  GroundGrid? frame({
    required CameraBasis camera,
    required vm.Vector3 target,
    required double verticalFovRadians,
    required double viewportHeight,
    required TextResolver text,
    required Object? style,
  }) {
    // The factory throws for a target on or behind the camera plane.
    final inFront = ScreenSpaceUtils.worldUnitsPerPixelAt(
      target,
      camera,
      verticalFovRadians,
      viewportHeight,
    );
    if (inFront == null) return null;
    final grid = element.build(
      camera: camera,
      target: target,
      verticalFovRadians: verticalFovRadians,
      viewportHeight: viewportHeight,
      text: text,
      previousMinorStep: _previousStep,
    );
    _previousStep = grid.minorStep;
    final drawn =
        grid.minorStep == _drawingStep && identical(style, _drawingStyle);

    return drawn ? null : grid;
  }

  /// Records that [grid] is being drawn in [style], so frames at its step
  /// in that style stop asking for it.
  void drawing(GroundGrid grid, {required Object? style}) {
    _drawingStep = grid.minorStep;
    _drawingStyle = style;
  }
}
