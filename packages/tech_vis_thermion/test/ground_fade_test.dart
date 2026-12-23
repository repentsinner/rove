import 'package:tech_vis/tech_vis.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart'
    show GroundPlaneElement;
import 'package:tech_vis_thermion/tech_vis_thermion.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

const _convention = CoordinateConvention(
  up: SpatialAxis.z,
  handedness: Handedness.right,
);
final _space = FilamentSpace(_convention);

/// Within [tolerance] of [expected], component by component.
Matcher _near(vm.Vector3 expected, [double tolerance = 1e-9]) =>
    predicate<vm.Vector3>(
      (v) => (v - expected).length < tolerance,
      'within $tolerance of $expected',
    );

BillboardContent _text(TextRequest request) => BillboardContent(
  value: request.text,
  widthPixels: request.text.length * request.heightPixels * 0.6,
  heightPixels: request.heightPixels,
);

GroundPlaneElement _ground({
  required vm.Vector3 origin,
  required GroundPatch patch,
}) => GroundPlaneElement(
  id: 'g',
  origin: origin,
  patch: patch,
  convention: _convention,
  format: DisplayFormat.metric,
  worldUnits: UnitSystem.metric,
  minorKey: 'minor',
  majorKey: 'major',
  labelKey: 'label',
  fillKey: 'fill',
);

void main() {
  /// @spec §spec:model-measurements — the ground grid fades per pixel around its patch center
  group('GroundFadeParameters', () {
    test('centers a disc\'s fade on its origin in Filament space', () {
      final fade = GroundFadeParameters.ofElement(
        _ground(
          origin: vm.Vector3(10, 20, 5),
          patch: const CircularGroundPatch(radius: 80),
        ),
        _space,
      );

      // Z-up (x, y, z) is Filament (x, z, -y).
      expect(fade.center, _near(vm.Vector3(10, 5, -20)));
      expect(fade.radius, 80);
      // The ground plane is XY, Filament XZ.
      expect(fade.u, _near(vm.Vector3(1, 0, 0)));
      expect(fade.v, _near(vm.Vector3(0, 0, -1)));
    });

    test('is the fade tech_vis reports for the element\'s grid', () {
      final ground = _ground(
        origin: vm.Vector3(10, 20, 5),
        patch: const CircularGroundPatch(radius: 80),
      );
      final grid = ground.build(
        camera: CameraBasis.lookAt(
          position: vm.Vector3(10, -100, 100),
          target: vm.Vector3(10, 20, 5),
          convention: _convention,
        ),
        target: vm.Vector3(10, 20, 5),
        verticalFovRadians: 0.8,
        viewportHeight: 600,
        text: _text,
      );

      expect(
        GroundFadeParameters.ofElement(ground, _space).values,
        GroundFadeParameters.of(grid.fade, _space).values,
      );
    });

    test('reaches a rectangle\'s longer half extent', () {
      final fade = GroundFadeParameters.ofElement(
        _ground(
          origin: vm.Vector3.zero(),
          patch: const RectangularGroundPatch(halfExtentU: 30, halfExtentV: 50),
        ),
        _space,
      );

      expect(fade.radius, 50);
    });

    test('softens the half of the patch beyond its center toward the '
        'horizon', () {
      final fade = GroundFadeParameters.ofElement(
        _ground(
          origin: vm.Vector3.zero(),
          patch: const CircularGroundPatch(radius: 80),
        ),
        _space,
      );

      expect(fade.horizonStart, 0);
      expect(fade.horizonEnd, 1);
    });
  });

  /// @spec §spec:model-measurements — a faint fill under the grid, over its patch
  group('groundFillCorners', () {
    test('spans a disc\'s square bounds in the plane through its origin', () {
      final corners = groundFillCorners(
        _ground(
          origin: vm.Vector3(10, 20, 5),
          patch: const CircularGroundPatch(radius: 80),
        ),
        _convention,
      );

      expect(corners, [
        _near(vm.Vector3(-70, -60, 5)),
        _near(vm.Vector3(90, -60, 5)),
        _near(vm.Vector3(90, 100, 5)),
        _near(vm.Vector3(-70, 100, 5)),
      ]);
    });

    test('spans a rectangle\'s half extents along X and Y', () {
      final corners = groundFillCorners(
        _ground(
          origin: vm.Vector3.zero(),
          patch: const RectangularGroundPatch(halfExtentU: 30, halfExtentV: 50),
        ),
        _convention,
      );

      expect(corners, [
        _near(vm.Vector3(-30, -50, 0)),
        _near(vm.Vector3(30, -50, 0)),
        _near(vm.Vector3(30, 50, 0)),
        _near(vm.Vector3(-30, 50, 0)),
      ]);
    });
  });
}
