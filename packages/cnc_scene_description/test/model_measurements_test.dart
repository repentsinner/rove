import 'dart:math' as math;

import 'package:cnc_machine_domain/cnc_machine_domain.dart' show MachineFront;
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

void main() {
  final bounds = BoundingBox(
    minBounds: vm.Vector3(-10, -20, 5),
    maxBounds: vm.Vector3(30, 40, 55),
  );

  // Looks at the box from the front-right, above it.
  final camera = CameraBasis.lookAt(
    position: vm.Vector3(250, -300, 250),
    target: vm.Vector3(10, 10, 30),
    convention: cncConvention,
  );
  const fov = 0.8;
  final viewport = vm.Vector2(1200, 800);

  const minusY = SignedAxis(SpatialAxis.y, negative: true);
  const plusY = SignedAxis(SpatialAxis.y);

  /// @spec §spec:model-measurements — a ground plane and three dimensions frame a loaded model
  group('modelMeasurements', () {
    final elements = modelMeasurements(bounds, id: 'bonsai', front: minusY);

    test('lays a circular ground patch under the box, centered on it', () {
      final ground = elements.whereType<GroundPlaneElement>().single;

      expect(ground.id, 'bonsai_ground');
      // XY center of the box, at its lowest Z.
      expect(ground.origin, vm.Vector3(10, 10, 5));
      // Twice the footprint's half diagonal: hypot(20, 30) * 2.
      final patch = ground.patch as CircularGroundPatch;
      expect(patch.radius, closeTo(2 * math.sqrt(20 * 20 + 30 * 30), 1e-9));
    });

    test('dimensions width, depth, and height along outer box edges, '
        'for an operator on the -Y side', () {
      final dimensions = {
        for (final d in elements.whereType<DimensionElement>()) d.id: d,
      };
      expect(dimensions.keys, [
        'bonsai_width',
        'bonsai_depth',
        'bonsai_height',
      ]);

      // Width along the front-bottom edge, offset toward the front.
      final width = dimensions['bonsai_width']!;
      expect(width.from, vm.Vector3(-10, -20, 5));
      expect(width.to, vm.Vector3(30, -20, 5));
      expect(width.offsetDirection, vm.Vector3(0, -1, 0));

      // Depth along the right-bottom edge, offset to the right.
      final depth = dimensions['bonsai_depth']!;
      expect(depth.from, vm.Vector3(30, -20, 5));
      expect(depth.to, vm.Vector3(30, 40, 5));
      expect(depth.offsetDirection, vm.Vector3(1, 0, 0));

      // Height along the front-left vertical edge, offset to the left.
      final height = dimensions['bonsai_height']!;
      expect(height.from, vm.Vector3(-10, -20, 5));
      expect(height.to, vm.Vector3(-10, -20, 55));
      expect(height.offsetDirection, vm.Vector3(-1, 0, 0));
    });

    test('follows an operator on the +Y side, whose right is -X', () {
      final dimensions = {
        for (final d in modelMeasurements(
          bounds,
          id: 'b',
          front: plusY,
        ).whereType<DimensionElement>())
          d.id: d,
      };

      // Width along the +Y bottom edge, from the operator's left (+X) to
      // their right (-X), offset toward them.
      final width = dimensions['b_width']!;
      expect(width.from, vm.Vector3(30, 40, 5));
      expect(width.to, vm.Vector3(-10, 40, 5));
      expect(width.offsetDirection, vm.Vector3(0, 1, 0));

      // Depth along the operator's right (-X) bottom edge, front to back.
      final depth = dimensions['b_depth']!;
      expect(depth.from, vm.Vector3(-10, 40, 5));
      expect(depth.to, vm.Vector3(-10, -20, 5));
      expect(depth.offsetDirection, vm.Vector3(-1, 0, 0));

      // Height up the front-left (+Y, +X) edge, offset to their left.
      final height = dimensions['b_height']!;
      expect(height.from, vm.Vector3(30, 40, 5));
      expect(height.to, vm.Vector3(30, 40, 55));
      expect(height.offsetDirection, vm.Vector3(1, 0, 0));
    });

    test('follows an operator on the +X side, whose right is +Y', () {
      final dimensions = {
        for (final d in modelMeasurements(
          bounds,
          id: 'b',
          front: const SignedAxis(SpatialAxis.x),
        ).whereType<DimensionElement>())
          d.id: d,
      };

      final width = dimensions['b_width']!;
      expect(width.from, vm.Vector3(30, -20, 5));
      expect(width.to, vm.Vector3(30, 40, 5));
      expect(dimensions['b_depth']!.offsetDirection, vm.Vector3(0, 1, 0));
    });

    test('rejects a front along the up axis', () {
      expect(
        () => modelMeasurements(
          bounds,
          id: 'b',
          front: const SignedAxis(SpatialAxis.z),
        ),
        throwsArgumentError,
      );
    });

    test('leaves out a dimension along an axis the box has no extent on', () {
      final flat = BoundingBox(
        minBounds: vm.Vector3(0, 0, 0),
        maxBounds: vm.Vector3(10, 20, 0),
      );
      final ids = modelMeasurements(
        flat,
        id: 'm',
        front: minusY,
      ).whereType<DimensionElement>().map((d) => d.id);

      expect(ids, ['m_width', 'm_depth']);
    });

    test('leaves out the ground plane when the box has no footprint', () {
      final post = BoundingBox(
        minBounds: vm.Vector3(1, 1, 0),
        maxBounds: vm.Vector3(1, 1, 10),
      );

      expect(
        modelMeasurements(
          post,
          id: 'm',
          front: minusY,
        ).whereType<GroundPlaneElement>(),
        isEmpty,
      );
    });
  });

  /// @spec §spec:model-measurements — the ground grid is keyed for the theme
  group('GroundPlaneElement.build', () {
    final ground = modelMeasurements(
      bounds,
      id: 'm',
      front: minusY,
    ).whereType<GroundPlaneElement>().single;

    GroundGrid build({double? previous}) => ground.build(
      camera: camera,
      target: vm.Vector3(10, 10, 30),
      verticalFovRadians: fov,
      viewportHeight: viewport.y,
      text: _FixedWidthText().forLabel(.groundLabel),
      previousMinorStep: previous,
    );

    test('draws minor and major lines and labels in the plane', () {
      final grid = build();
      final lines = grid.primitives.whereType<LinePrimitive>().toList();
      final labels = grid.primitives.whereType<BillboardPrimitive>().toList();

      expect(lines, isNotEmpty);
      expect(lines.map((l) => l.key).toSet(), {
        LineCategory.groundMinor,
        LineCategory.groundMajor,
      });
      for (final line in lines) {
        expect(line.start.z, 5);
        expect(line.end.z, 5);
      }
      expect(labels, isNotEmpty);
      for (final label in labels) {
        expect(label.key, LineCategory.groundLabel);
      }
    });

    test('draws each grid line whole, across the patch', () {
      // The renderer fades the grid per pixel, so every line spans its
      // chord of the disc in one primitive.
      final patch = ground.patch as CircularGroundPatch;
      final lines = build().primitives.whereType<LinePrimitive>();

      expect(lines, isNotEmpty);
      for (final line in lines) {
        for (final end in [line.start, line.end]) {
          final reach = vm.Vector2(
            end.x - ground.origin.x,
            end.y - ground.origin.y,
          ).length;
          expect(reach, closeTo(patch.radius, 1e-6));
        }
      }
    });

    test('holds the minor step passed back from the previous frame', () {
      final first = build();

      expect(build(previous: first.minorStep).minorStep, first.minorStep);
    });
  });

  /// @spec §spec:model-measurements — dimensions read in millimeters
  group('DimensionElement.build', () {
    final width = modelMeasurements(
      bounds,
      id: 'm',
      front: minusY,
    ).whereType<DimensionElement>().first;

    test('emits keyed lines and one label of the measured length', () {
      final primitives = width.build(
        camera: camera,
        verticalFovRadians: fov,
        viewportSize: viewport,
        text: _FixedWidthText().forLabel(.dimensionLabel),
      );
      final lines = primitives.whereType<LinePrimitive>();
      final label = primitives.whereType<BillboardPrimitive>().single;

      expect(lines, isNotEmpty);
      expect(lines.length, lessThanOrEqualTo(DimensionElement.maxLines));
      expect(lines.map((l) => l.key).toSet(), {LineCategory.dimension});
      expect(label.key, LineCategory.dimension);
      expect(label.content.value, const LabelText('40 mm', .dimensionLabel));
    });

    test('emits nothing when the edge is behind the camera', () {
      final behind = CameraBasis.lookAt(
        position: vm.Vector3(10, -100, 30),
        target: vm.Vector3(10, -200, 30),
        convention: cncConvention,
      );

      expect(
        width.build(
          camera: behind,
          verticalFovRadians: fov,
          viewportSize: viewport,
          text: _FixedWidthText().forLabel(.dimensionLabel),
        ),
        isEmpty,
      );
    });
  });

  /// @spec §spec:camera-front-bias — the profile's side is the scene's front
  group('MachineFront.axis', () {
    test('maps each side to its signed horizontal axis', () {
      expect(MachineFront.positiveY.axis, const SignedAxis(SpatialAxis.y));
      expect(
        MachineFront.negativeY.axis,
        const SignedAxis(SpatialAxis.y, negative: true),
      );
      expect(MachineFront.positiveX.axis, const SignedAxis(SpatialAxis.x));
      expect(
        MachineFront.negativeX.axis,
        const SignedAxis(SpatialAxis.x, negative: true),
      );
    });
  });
}
