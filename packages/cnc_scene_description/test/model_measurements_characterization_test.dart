import 'dart:math' as math;

import 'package:cnc_machine_domain/cnc_machine_domain.dart' show MachineFront;
import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// Checks that [element] is the ground plane [cncGroundPlane] gives [id]
/// on a disc of [radius] centered on [origin].
void _expectGround(
  SceneElement element, {
  required String id,
  required vm.Vector3 origin,
  required double radius,
}) {
  expect(element, isA<GroundPlaneElement>());
  final ground = element as GroundPlaneElement;
  expect(ground.id, id);
  expect(ground.origin, origin);
  expect(ground.patch, isA<CircularGroundPatch>());
  expect((ground.patch as CircularGroundPatch).radius, closeTo(radius, 1e-9));
  expect(ground.convention, cncConvention);
  expect(ground.format, cncDisplayFormat);
  expect(ground.worldUnits, cncWorldUnits);
  expect(ground.minorKey, LineCategory.groundMinor);
  expect(ground.majorKey, LineCategory.groundMajor);
  expect(ground.labelKey, LineCategory.groundLabel);
  expect(ground.fillKey, LineCategory.groundFill);
}

/// Checks that [element] is the dimension [cncDimension] gives [id] from
/// [from] to [to], offset toward [offset].
void _expectDimension(
  SceneElement element, {
  required String id,
  required vm.Vector3 from,
  required vm.Vector3 to,
  required vm.Vector3 offset,
}) {
  expect(element, isA<DimensionElement>());
  final dimension = element as DimensionElement;
  expect(dimension.id, id);
  expect(dimension.from, from);
  expect(dimension.to, to);
  expect(dimension.offsetDirection, offset);
  expect(dimension.drafting, cncDrafting);
  expect(dimension.format, cncDisplayFormat);
  expect(dimension.worldUnits, cncWorldUnits);
  expect(dimension.key, LineCategory.dimension);
}

/// Pins the measurements composed for a loaded model.
///
/// The bounds are the model's world bounds: its placement (position and
/// scale) is already applied to them.
void main() {
  /// @spec §spec:model-measurements — characterizes the ground plane and dimensions composed today
  group('modelMeasurements characterization', () {
    test('frames the default idle model from the standard front', () {
      // Close to the bounds Filament reports for assets/models/bonsai.glb
      // at the origin and unit scale.
      final bounds = BoundingBox(
        minBounds: vm.Vector3(-37.5, -59, -2),
        maxBounds: vm.Vector3(50.5, 190, 238.5),
      );

      final elements = modelMeasurements(
        bounds,
        id: 'default_background_model',
        front: MachineFront.standard.axis,
      );

      expect(elements, hasLength(4));
      _expectGround(
        elements[0],
        id: 'default_background_model_ground',
        origin: vm.Vector3(6.5, 65.5, -2),
        radius: 2 * math.sqrt(44 * 44 + 124.5 * 124.5),
      );
      _expectDimension(
        elements[1],
        id: 'default_background_model_width',
        from: vm.Vector3(-37.5, -59, -2),
        to: vm.Vector3(50.5, -59, -2),
        offset: vm.Vector3(0, -1, 0),
      );
      _expectDimension(
        elements[2],
        id: 'default_background_model_depth',
        from: vm.Vector3(50.5, -59, -2),
        to: vm.Vector3(50.5, 190, -2),
        offset: vm.Vector3(1, 0, 0),
      );
      _expectDimension(
        elements[3],
        id: 'default_background_model_height',
        from: vm.Vector3(-37.5, -59, -2),
        to: vm.Vector3(-37.5, -59, 238.5),
        offset: vm.Vector3(-1, 0, 0),
      );
    });

    test('frames a translated, scaled model from the +X front', () {
      // A model at (300, 200, -50), scale 2, whose own bounds run from
      // (-10, -5, 0) to (20, 15, 30).
      final bounds = BoundingBox(
        minBounds: vm.Vector3(280, 190, -50),
        maxBounds: vm.Vector3(340, 230, 10),
      );

      final elements = modelMeasurements(
        bounds,
        id: 'part',
        front: MachineFront.positiveX.axis,
      );

      expect(elements, hasLength(4));
      _expectGround(
        elements[0],
        id: 'part_ground',
        origin: vm.Vector3(310, 210, -50),
        radius: 2 * math.sqrt(30 * 30 + 20 * 20),
      );
      _expectDimension(
        elements[1],
        id: 'part_width',
        from: vm.Vector3(340, 190, -50),
        to: vm.Vector3(340, 230, -50),
        offset: vm.Vector3(1, 0, 0),
      );
      _expectDimension(
        elements[2],
        id: 'part_depth',
        from: vm.Vector3(340, 230, -50),
        to: vm.Vector3(280, 230, -50),
        offset: vm.Vector3(0, 1, 0),
      );
      _expectDimension(
        elements[3],
        id: 'part_height',
        from: vm.Vector3(340, 190, -50),
        to: vm.Vector3(340, 190, 10),
        offset: vm.Vector3(0, -1, 0),
      );
    });

    test('frames a flat model with a ground plane and two dimensions', () {
      final bounds = BoundingBox(
        minBounds: vm.Vector3(0, 0, 5),
        maxBounds: vm.Vector3(100, 60, 5),
      );

      final elements = modelMeasurements(
        bounds,
        id: 'sheet',
        front: MachineFront.standard.axis,
      );

      expect(elements, hasLength(3));
      _expectGround(
        elements[0],
        id: 'sheet_ground',
        origin: vm.Vector3(50, 30, 5),
        radius: 2 * math.sqrt(50 * 50 + 30 * 30),
      );
      _expectDimension(
        elements[1],
        id: 'sheet_width',
        from: vm.Vector3(0, 0, 5),
        to: vm.Vector3(100, 0, 5),
        offset: vm.Vector3(0, -1, 0),
      );
      _expectDimension(
        elements[2],
        id: 'sheet_depth',
        from: vm.Vector3(100, 0, 5),
        to: vm.Vector3(100, 60, 5),
        offset: vm.Vector3(1, 0, 0),
      );
    });
  });
}
