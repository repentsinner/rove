import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// Sets text at a fixed advance per character, so sizes are predictable.
class _FixedWidthText implements LabelTextResolver {
  @override
  BillboardContent resolve(TextRequest request, LabelType type) =>
      BillboardContent(
        value: LabelText(request.text, type),
        widthPixels: request.text.length * request.heightPixels * 0.6,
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

/// The twelve edges of the box from [lo] to [hi], each as its two
/// corners: every pair of corners that differ along one axis alone.
Set<(String, String)> _edgesOf(vm.Vector3 lo, vm.Vector3 hi) {
  final corners = [
    for (final x in [lo.x, hi.x])
      for (final y in [lo.y, hi.y])
        for (final z in [lo.z, hi.z]) vm.Vector3(x, y, z),
  ];
  return {
    for (var i = 0; i < corners.length; i++)
      for (var j = i + 1; j < corners.length; j++)
        if ([
              for (var axis = 0; axis < 3; axis++)
                if (corners[i][axis] != corners[j][axis]) axis,
            ].length ==
            1)
          (corners[i].toString(), corners[j].toString()),
  };
}

/// Checks that [primitives] are the outline of the box from [lo] to [hi]
/// and the file label [modelAnnotations] composes for [model], set by a
/// [_FixedWidthText] resolver and anchored at [labelAnchor].
void _expectAnnotations(
  List<Primitive> primitives, {
  required ModelElement model,
  required vm.Vector3 lo,
  required vm.Vector3 hi,
  required String fileName,
  required vm.Vector3 labelAnchor,
}) {
  // Twelve edges, then the label, and no faces.
  expect(primitives, hasLength(13));
  final lines = primitives.take(12).toList();
  expect(lines, everyElement(isA<LinePrimitive>()));
  expect(primitives.whereType<QuadPrimitive>(), isEmpty);
  for (final line in lines.cast<LinePrimitive>()) {
    expect(line.key, model.key);
    expect(line.widthPixels, CncLayoutConstants.jobEnvelopeEdgeWidth);
    expect(line.widthPixels, 0.5);
    expect(line.opacity, 1.0);
  }
  expect({
    for (final line in lines.cast<LinePrimitive>())
      (line.start.toString(), line.end.toString()),
  }, _edgesOf(lo, hi));

  final label = primitives.last as BillboardPrimitive;
  expect(label.content.value, LabelText(fileName, LabelType.modelLabel));
  expect(label.content.heightPixels, 20);
  expect(label.content.widthPixels, fileName.length * 20 * 0.6);
  expect(label.key, model.key);
  expect(label.opacity, 1.0);
  expect(label.anchor, labelAnchor);
  expect(label.alignment, vm.Vector2(0, 1));
  expect(label.offset, isNull);
  final orientation = label.orientation as CoplanarOrientation;
  expect(orientation.normal, vm.Vector3(0, 0, 1));
  expect(orientation.right, vm.Vector3(1, 0, 0));
}

/// Pins the box and file label composed for a loaded model.
///
/// The bounds are the model's world bounds: its placement (position and
/// scale) is already applied to them.
void main() {
  /// @spec §spec:model-bounds — characterizes the box and file label composed today
  group('modelAnnotations characterization', () {
    test('outlines and labels the default idle model', () {
      final model = ModelElement(
        id: 'default_background_model',
        assetPath: 'assets/models/bonsai.glb',
        position: vm.Vector3.zero(),
        key: LineCategory.jobEnvelope,
        front: const SignedAxis(SpatialAxis.y, negative: true),
      );
      // Close to the bounds Filament reports for assets/models/bonsai.glb
      // at the origin and unit scale.
      final lo = vm.Vector3(-37.5, -59, -2);
      final hi = vm.Vector3(50.5, 190, 238.5);

      _expectAnnotations(
        modelAnnotations(
          model,
          BoundingBox(minBounds: lo, maxBounds: hi),
          _FixedWidthText(),
        ),
        model: model,
        lo: lo,
        hi: hi,
        fileName: 'bonsai.glb',
        // Top face, front (−Y) edge, left (−X) end.
        labelAnchor: vm.Vector3(-37.5, -59, 238.5),
      );
    });

    test('labels a translated, scaled model at the -Y edge whatever its '
        'front', () {
      final model = ModelElement(
        id: 'part',
        assetPath: 'models/parts/bracket.glb',
        position: vm.Vector3(300, 200, -50),
        scale: 2,
        key: LineCategory.jobEnvelope,
        front: const SignedAxis(SpatialAxis.x),
      );
      final lo = vm.Vector3(280, 190, -50);
      final hi = vm.Vector3(340, 230, 10);

      _expectAnnotations(
        modelAnnotations(
          model,
          BoundingBox(minBounds: lo, maxBounds: hi),
          _FixedWidthText(),
        ),
        model: model,
        lo: lo,
        hi: hi,
        fileName: 'bracket.glb',
        labelAnchor: vm.Vector3(280, 190, 10),
      );
    });

    test('outlines a flat model with four zero-length edges', () {
      final model = ModelElement(
        id: 'sheet',
        assetPath: 'sheet.glb',
        position: vm.Vector3.zero(),
        key: LineCategory.jobEnvelope,
        front: const SignedAxis(SpatialAxis.y, negative: true),
      );
      final lo = vm.Vector3(0, 0, 5);
      final hi = vm.Vector3(100, 60, 5);
      final primitives = modelAnnotations(
        model,
        BoundingBox(minBounds: lo, maxBounds: hi),
        _FixedWidthText(),
      );

      // Each rectangle edge is drawn twice, at the low and high Z, which
      // coincide, and each vertical edge collapses to a point.
      expect(primitives.whereType<LinePrimitive>(), hasLength(12));
      expect(
        primitives.whereType<LinePrimitive>().where((l) => l.start == l.end),
        hasLength(4),
      );
      final label = primitives.whereType<BillboardPrimitive>().single;
      expect(label.content.value, const LabelText('sheet.glb', .modelLabel));
      expect(label.anchor, vm.Vector3(0, 0, 5));
      expect(label.alignment, vm.Vector2(0, 1));
    });
  });
}
