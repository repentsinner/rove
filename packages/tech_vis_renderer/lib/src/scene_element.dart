import 'package:tech_vis/tech_vis.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'scene_renderer.dart' show SceneRenderer;

/// One element of a scene category.
///
/// Most elements are `tech_vis` primitives. A callout, a ground plane,
/// and a dimension are camera-dependent, so the renderer rebuilds their
/// primitives every frame from the element. A model is an asset file the
/// renderer loads. Program lines are built off the drawing isolate, and
/// movable segments are placed one by one so they move in place.
sealed class SceneElement {
  const SceneElement();
}

/// A `tech_vis` [Primitive], keyed by the app's opaque key.
final class PrimitiveElement extends SceneElement {
  const PrimitiveElement(this.primitive, {this.id});

  final Primitive primitive;

  /// Identity for logs and tests, such as `poi_marker_toolChange_0_L5`.
  /// The renderer draws a primitive the same with or without one.
  final String? id;
}

/// A triangle mesh drawn in a material the app makes from [shading], for
/// a surface no fixed material draws, such as a ray-cast impostor.
///
/// The renderer hands [shading] to the app's shaded-mesh material factory
/// and draws [mesh], in its category's coordinates as a mesh primitive
/// is, in the instance the factory returns.
final class ShadedMeshElement extends SceneElement {
  const ShadedMeshElement({
    required this.id,
    required this.mesh,
    required this.shading,
  });

  /// Identity for logs and tests.
  final String id;

  final TriangleMesh mesh;

  /// What the app's factory makes the material from. The renderer does not
  /// read it.
  final Object shading;
}

/// A leader-line callout from [anchor] to a viewer-facing [label].
///
/// Each frame the renderer computes the leader with
/// `computeCalloutLeaderGeometry` and draws the lines of
/// `createCalloutLeaderLines` and the billboard of `createCalloutLabel`.
final class CalloutElement extends SceneElement {
  const CalloutElement({
    required this.id,
    required this.anchor,
    required this.label,
    required this.key,
    required this.leaderStyle,
    Object? chromeKey,
    this.quadrant = CalloutQuadrant.topRight,
    this.opacity = 1.0,
  }) : chromeKey = chromeKey ?? key;

  /// Stable identity, which pairs the label with its leader lines.
  final String id;

  /// World point the leader starts from, in the scene's coordinates.
  final vm.Vector3 anchor;

  /// Label content, sized by the app's text resolver.
  final BillboardContent label;

  /// Key the renderer resolves the callout's label colors from.
  final Object? key;

  /// Key the renderer resolves the color of the leader and the label's
  /// border from. Defaults to [key], so it is null only when [key] is.
  final Object? chromeKey;

  /// Direction the leader leaves the anchor in.
  final CalloutQuadrant quadrant;

  /// Pixel lengths and width of the leader.
  final LeaderLineStyle leaderStyle;

  /// Opacity from 0 to 1.
  final double opacity;
}

/// A glTF model loaded from [assetPath] and placed at [position].
///
/// The renderer measures the loaded model's bounds and outlines them with
/// a box and a coplanar edge-tab label naming the file, keyed by [key].
/// It lays a ground plane under the bounds and dimensions them, read from
/// the operator's [front].
final class ModelElement extends SceneElement {
  const ModelElement({
    required this.id,
    required this.assetPath,
    required this.position,
    required this.key,
    required this.front,
    this.scale = 1.0,
  });

  final String id;
  final String assetPath;

  /// Model origin in the scene's coordinates.
  final vm.Vector3 position;

  /// Key of the model's bounding box and label.
  final Object? key;

  /// Horizontal axis pointing toward the operator, which the dimensions
  /// read from.
  final SignedAxis front;

  final double scale;
}

/// An adaptive ground grid on [patch], in the plane across [convention]'s
/// up axis through [origin].
///
/// The grid's step follows the camera, so the renderer rebuilds it every
/// frame with [build] and redraws it when its step changes.
final class GroundPlaneElement extends SceneElement {
  const GroundPlaneElement({
    required this.id,
    required this.origin,
    required this.patch,
    required this.convention,
    required this.format,
    required this.worldUnits,
    required this.minorKey,
    required this.majorKey,
    required this.labelKey,
    required this.fillKey,
  });

  /// Stable identity of the grid.
  final String id;

  /// Center of the patch, in the scene's coordinates.
  final vm.Vector3 origin;

  /// Area the grid covers and fades out across.
  final GroundPatch patch;

  /// Coordinate convention of the scene, which names its up axis.
  final CoordinateConvention convention;

  /// Display format of the grid's labels.
  final DisplayFormat format;

  /// Unit of the scene's world coordinates.
  final UnitSystem worldUnits;

  /// Keys of the grid's minor lines, major lines and labels.
  final Object? minorKey;
  final Object? majorKey;
  final Object? labelKey;

  /// Key of the fill under the grid, whose color carries the fill's
  /// opacity.
  final Object? fillKey;

  /// The grid for a [camera] looking at [target], its labels set by
  /// [text].
  ///
  /// Pass the previous frame's [GroundGrid.minorStep] as
  /// [previousMinorStep], so the step holds near a step boundary.
  ///
  /// Each line arrives whole and at full opacity, in one primitive across
  /// the patch. The renderer fades the lines per pixel with
  /// [GroundGrid.fade]; the labels carry the fade at their anchors.
  GroundGrid build({
    required CameraBasis camera,
    required vm.Vector3 target,
    required double verticalFovRadians,
    required double viewportHeight,
    required TextResolver text,
    double? previousMinorStep,
  }) => GroundPlaneFactory.create(
    convention: convention,
    patch: patch,
    format: format,
    worldUnits: worldUnits,
    camera: camera,
    target: target,
    verticalFovRadians: verticalFovRadians,
    viewportHeight: viewportHeight,
    resolveText: text,
    minorKey: minorKey,
    majorKey: majorKey,
    labelKey: labelKey,
    origin: origin,
    previousMinorStep: previousMinorStep,
  );
}

/// A linear dimension from [from] to [to], its dimension line offset
/// toward [offsetDirection].
///
/// A dimension is sized in screen pixels, so the renderer rebuilds it
/// every frame with [build].
final class DimensionElement extends SceneElement {
  const DimensionElement({
    required this.id,
    required this.from,
    required this.to,
    required this.drafting,
    required this.format,
    required this.worldUnits,
    required this.key,
    this.offsetDirection,
  });

  /// Most lines one dimension emits: two witness lines, a dimension line
  /// in two segments when inlined text breaks it, four arrowhead barbs,
  /// and the two leader lines of a referencing fallback.
  static const maxLines = 10;

  /// Stable identity of the dimension.
  final String id;

  /// Measured points, in the scene's coordinates.
  final vm.Vector3 from;
  final vm.Vector3 to;

  /// Side the dimension line sits on, or null for screen up.
  final vm.Vector3? offsetDirection;

  /// Drafting convention the dimension is drawn under.
  final DraftingConvention drafting;

  /// Display format of the dimension's value.
  final DisplayFormat format;

  /// Unit of the scene's world coordinates.
  final UnitSystem worldUnits;

  /// Key of the dimension's lines and value text.
  final Object? key;

  /// The dimension's lines and value text, the value set by [text]. Empty
  /// when a point the dimension needs is behind the camera.
  List<Primitive> build({
    required CameraBasis camera,
    required double verticalFovRadians,
    required vm.Vector2 viewportSize,
    required TextResolver text,
  }) => SmartDimensionFactory.create(
    from: from,
    to: to,
    drafting: drafting,
    format: format,
    worldUnits: worldUnits,
    camera: camera,
    verticalFovRadians: verticalFovRadians,
    viewportSize: viewportSize,
    resolveText: text,
    key: key,
    offsetDirection: offsetDirection,
  );
}

/// A program of lines, built where the renderer builds geometry off its
/// drawing isolate (§spec:off-isolate-geometry).
///
/// The renderer sends a program there once per category and keeps its
/// prepared form. A later build of a program equal to the one held sends
/// only the inputs, so an implementation defines `==` to compare its
/// content. Prepared forms, inputs and lines cross between isolates of one
/// group, so a program holds only sendable data, such as its text.
abstract interface class LineProgram<P, I> {
  /// Returns the program prepared for building, such as its parse. Runs once
  /// per program, on the building isolate.
  P prepare();

  /// Returns the program's lines for [inputs], built from [prepared]. Runs
  /// on the building isolate.
  List<LinePrimitive> build(P prepared, I inputs);
}

/// Lines the renderer builds from a [program] and its [inputs] off its
/// drawing isolate, then packs there.
///
/// A category holds at most one. A recolor that changes only [inputs]
/// sends them alone, and writes the colors into the built geometry while
/// the line layout still fits it.
abstract base class ProgramLinesElement<P, I> extends SceneElement {
  const ProgramLinesElement();

  /// The program the lines are built from.
  LineProgram<P, I> get program;

  /// What the lines are built with besides the program, such as their
  /// style. Crosses to the building isolate with every build and recolor.
  I get inputs;
}

/// Line segments the renderer places one by one, so their endpoints and
/// opacity update in place, with no rebuild.
///
/// A category holds at most one. [SceneRenderer.updateLineEndpoints] and
/// [SceneRenderer.setCategoryOpacity] apply to the category that holds it.
final class MovableSegmentsElement extends SceneElement {
  const MovableSegmentsElement({
    required this.segments,
    required this.key,
    this.opacity = 1.0,
  });

  /// The segments where they are built, in the order an endpoint update
  /// gives their endpoints.
  final List<MovableSegment> segments;

  /// Key the renderer resolves the segments' color and line style from.
  final Object? key;

  /// Opacity from 0 to 1 the segments are built at.
  final double opacity;
}

/// One segment of a [MovableSegmentsElement], from [start] to [end] in the
/// scene's coordinates.
final class MovableSegment {
  const MovableSegment({
    required this.id,
    required this.start,
    required this.end,
  });

  /// Identity for logs and tests, such as `route_home_seg_0`. The renderer
  /// draws a segment the same whatever its id.
  final String id;

  final vm.Vector3 start;
  final vm.Vector3 end;
}

/// A named category of scene elements.
class SceneCategory {
  final String name;
  final List<SceneElement> elements;

  /// Whether the category stands above its origin, along the scene's up
  /// axis, over the rest of the scene, as a tool stands over the work it
  /// cuts.
  ///
  /// A renderer that orders translucent geometry as wholes draws such a
  /// category's translucent parts after the rest while the camera is above
  /// the origin, and before the rest while it is below.
  final bool standsAboveOrigin;

  const SceneCategory({
    required this.name,
    required this.elements,
    this.standsAboveOrigin = false,
  });
}
