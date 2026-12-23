import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// The navigation cube of the CNC scene for an operator on the [front]
/// side: Top is +Z, Front faces the operator (§spec:camera-front-bias),
/// and Right is up × front. A top view shows FRONT along the bottom edge
/// of TOP.
NavigationCube navigationCubeFacing(SignedAxis front) =>
    NavigationCube(convention: cncConvention, front: front);

/// One frame of the viewport overlays, in viewport pixels.
class ViewportOverlayFrame {
  const ViewportOverlayFrame({required this.cubeRect, required this.cubeFaces});

  /// The navigation cube's rectangle.
  final ViewportRect cubeRect;

  /// The cube's faces turned toward the viewer, least direct first.
  final List<NavigationCubeFaceView> cubeFaces;
}

/// Pixels down from the viewport's top edge that controls drawn over the
/// top of the 3D view occupy, or 0 when none are shown. The navigation
/// cube sits below them.
class ViewportTopInset extends ValueNotifier<double> {
  ViewportTopInset() : super(0);
}

/// Hands [inset] to the 3D view below it.
///
/// Reading the inset never subscribes the reader: the overlays repaint from
/// the notifier itself, and [ViewportTopInsetReporter] sets it during
/// layout, where a rebuild may not be scheduled.
class ViewportTopInsetScope extends InheritedWidget {
  const ViewportTopInsetScope({
    super.key,
    required this.inset,
    required super.child,
  });

  /// The inset handed down.
  final ViewportTopInset inset;

  /// The nearest scope's inset, or null outside one.
  static ViewportTopInset? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ViewportTopInsetScope>()?.inset;

  @override
  bool updateShouldNotify(ViewportTopInsetScope oldWidget) =>
      inset != oldWidget.inset;
}

/// Sets [inset] to where its child ends, [top] pixels below the viewport's
/// top edge, after each layout, or to 0 while the child is empty.
class ViewportTopInsetReporter extends SingleChildRenderObjectWidget {
  const ViewportTopInsetReporter({
    super.key,
    required this.inset,
    required this.top,
    super.child,
  });

  /// The inset to set.
  final ViewportTopInset inset;

  /// Distance from the viewport's top edge to the child's.
  final double top;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderTopInsetReporter(inset, top);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderTopInsetReporter)
      ..inset = inset
      ..top = top;
  }
}

class _RenderTopInsetReporter extends RenderProxyBox {
  _RenderTopInsetReporter(this.inset, this.top);

  ViewportTopInset inset;
  double top;

  @override
  void performLayout() {
    super.performLayout();
    // Only the overlays' painter listens, so setting this during layout
    // schedules a paint and never a build or another layout.
    inset.value = size.height > 0 ? top + size.height : 0;
  }
}

/// Lays out the navigation cube for each frame.
class ViewportOverlayModel {
  NavigationCube? _cube;

  /// The overlays for [view] in a viewport of [viewportSize] pixels, each
  /// at the style's default placement, with the cube's Front toward
  /// [front]. The cube keeps its default distance below [topInset].
  ViewportOverlayFrame frame(
    ViewCamera view,
    vm.Vector2 viewportSize, {
    required SignedAxis front,
    double topInset = 0,
  }) {
    final cube = _cube?.front == front
        ? _cube!
        : _cube = navigationCubeFacing(front);
    final placement = ViewportOverlayPlacement.of(
      ViewportOverlayKind.navigationCube,
    );
    final cubeRect = ViewportOverlayPlacement.of(
      ViewportOverlayKind.navigationCube,
      offsetYPixels: placement.offsetYPixels + topInset,
    ).rect(viewportSize);
    return ViewportOverlayFrame(
      cubeRect: cubeRect,
      cubeFaces: cube.visibleFaces(view.camera, cubeRect),
    );
  }
}

/// The navigation cube, painted over the 3D view.
///
/// Repaints whenever [view] changes, which the visualizer sets each frame
/// from the camera the renderer drew with, and whenever [front] changes.
/// Passes pointer input through.
class ViewportOverlays extends StatefulWidget {
  const ViewportOverlays({
    super.key,
    required this.view,
    required this.front,
    required this.theme,
    this.topInset,
  });

  /// The camera of the latest frame.
  final ValueListenable<ViewCamera?> view;

  /// The operator's side, which the cube's Front faces.
  final ValueListenable<SignedAxis> front;

  /// Theme the overlay colors come from.
  final CncSceneTheme theme;

  /// Space the controls over the top of the view take, which the cube
  /// stays below. Null leaves the cube at its default placement.
  final ValueListenable<double>? topInset;

  @override
  State<ViewportOverlays> createState() => _ViewportOverlaysState();
}

class _ViewportOverlaysState extends State<ViewportOverlays> {
  final _model = ViewportOverlayModel();

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: SizedBox.expand(
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Frosts the view behind the cube the way the DRO's backdrop
          // does, clipped to the cube so the rest of the view stays sharp.
          ClipPath(
            clipper: _CubeOutlineClipper(
              view: widget.view,
              front: widget.front,
              topInset: widget.topInset,
              model: _model,
            ),
            child: BackdropFilter(
              filter: ImageFilter.blur(
                sigmaX: viewportBackdropBlurSigma,
                sigmaY: viewportBackdropBlurSigma,
              ),
              child: const SizedBox.expand(),
            ),
          ),
          CustomPaint(
            painter: _ViewportOverlayPainter(
              view: widget.view,
              front: widget.front,
              topInset: widget.topInset,
              model: _model,
              line: _color(LineCategory.overlay),
              label: _color(LineCategory.overlayLabel),
              fill: _color(LineCategory.overlayFill),
            ),
          ),
        ],
      ),
    ),
  );

  Color _color(LineCategory category) {
    final c = widget.theme.colorOf(category);
    return Color.from(alpha: c.a, red: c.r, green: c.g, blue: c.b);
  }
}

/// Blur radius, in logical pixels, of the frosted backdrop behind the
/// controls drawn over the 3D view: the DRO and the navigation cube.
const double viewportBackdropBlurSigma = 2.5;

/// Clips to the outline of the cube's visible faces, recomputed each frame
/// as the camera moves.
class _CubeOutlineClipper extends CustomClipper<Path> {
  _CubeOutlineClipper({
    required this.view,
    required this.front,
    required this.topInset,
    required this.model,
  }) : super(reclip: Listenable.merge([view, front, topInset]));

  final ValueListenable<ViewCamera?> view;
  final ValueListenable<SignedAxis> front;
  final ValueListenable<double>? topInset;
  final ViewportOverlayModel model;

  @override
  Path getClip(Size size) {
    final camera = view.value;
    if (camera == null || size.isEmpty) return Path();
    final frame = model.frame(
      camera,
      vm.Vector2(size.width, size.height),
      front: front.value,
      topInset: topInset?.value ?? 0,
    );
    // The faces' union, not the faces side by side: separate face clips
    // would leave anti-aliased seams of unblurred view along shared edges.
    return frame.cubeFaces.fold(
      Path(),
      (outline, face) => Path.combine(
        PathOperation.union,
        outline,
        Path()
          ..addPolygon([for (final c in face.corners) Offset(c.x, c.y)], true),
      ),
    );
  }

  @override
  bool shouldReclip(_CubeOutlineClipper oldClipper) =>
      oldClipper.view != view ||
      oldClipper.front != front ||
      oldClipper.topInset != topInset;
}

/// Fraction of a cube face's width its label spans at most.
const double _cubeLabelFill = 0.7;

/// Font size of a cube face's label before it is mapped onto the face.
const double _cubeLabelFontSize = 14;

/// Width of the cube's edges, in pixels.
const double _overlayLineWidth = 1.5;

class _ViewportOverlayPainter extends CustomPainter {
  _ViewportOverlayPainter({
    required this.view,
    required this.front,
    required this.topInset,
    required this.model,
    required this.line,
    required this.label,
    required this.fill,
  }) : super(repaint: Listenable.merge([view, front, topInset]));

  final ValueListenable<ViewCamera?> view;
  final ValueListenable<SignedAxis> front;
  final ValueListenable<double>? topInset;
  final ViewportOverlayModel model;
  final Color line;
  final Color label;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    final camera = view.value;
    if (camera == null || size.isEmpty) return;
    final frame = model.frame(
      camera,
      vm.Vector2(size.width, size.height),
      front: front.value,
      topInset: topInset?.value ?? 0,
    );
    final stroke = Paint()
      ..color = line
      ..strokeWidth = _overlayLineWidth
      ..style = PaintingStyle.stroke;
    for (final face in frame.cubeFaces) {
      _paintFace(canvas, face, stroke);
    }
  }

  /// Fill [face], outline it, and map its label onto it.
  void _paintFace(Canvas canvas, NavigationCubeFaceView face, Paint stroke) {
    final [bottomLeft, bottomRight, topRight, topLeft] = [
      for (final c in face.corners) Offset(c.x, c.y),
    ];
    final outline = Path()
      ..moveTo(bottomLeft.dx, bottomLeft.dy)
      ..lineTo(bottomRight.dx, bottomRight.dy)
      ..lineTo(topRight.dx, topRight.dy)
      ..lineTo(topLeft.dx, topLeft.dy)
      ..close();
    canvas
      ..drawPath(outline, Paint()..color = fill)
      ..drawPath(outline, stroke);

    // Lay the label out in a square label space, y down, centered, then
    // map the square onto the face's parallelogram.
    final text = _layout(face.face.label, _cubeLabelFontSize);
    final side = text.width / _cubeLabelFill;
    final across = (bottomRight - bottomLeft) / side;
    final down = (bottomLeft - topLeft) / side;
    final transform = Float64List.fromList([
      ...[across.dx, across.dy, 0, 0],
      ...[down.dx, down.dy, 0, 0],
      ...[0, 0, 1, 0],
      ...[topLeft.dx, topLeft.dy, 0, 1],
    ]);
    canvas
      ..save()
      ..transform(transform);
    text.paint(
      canvas,
      Offset((side - text.width) / 2, (side - text.height) / 2),
    );
    canvas.restore();
    text.dispose();
  }

  TextPainter _layout(String text, double fontSize) => TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        color: label,
        fontSize: fontSize,
        fontWeight: FontWeight.w600,
        height: 1,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();

  @override
  bool shouldRepaint(_ViewportOverlayPainter oldDelegate) =>
      oldDelegate.view != view ||
      oldDelegate.front != front ||
      oldDelegate.topInset != topInset ||
      oldDelegate.line != line ||
      oldDelegate.label != label ||
      oldDelegate.fill != fill;
}
