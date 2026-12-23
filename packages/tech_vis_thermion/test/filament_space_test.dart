import 'package:tech_vis/tech_vis.dart';
import 'package:tech_vis_thermion/tech_vis_thermion.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// A right-handed Z-up convention.
const _zUp = CoordinateConvention(
  up: SpatialAxis.z,
  handedness: Handedness.right,
);

void main() {
  /// @spec §spec:coordinate-system — Z-up converts to Filament Y-up at the render boundary
  group('FilamentSpace of a Z-up convention', () {
    final space = FilamentSpace(_zUp);

    test('maps Z-up (x, y, z) to Filament (x, z, -y)', () {
      expect(space.point(vm.Vector3(10, 20, 30)), vm.Vector3(10, 30, -20));
    });

    test('maps Z-up up to Filament up', () {
      expect(space.point(vm.Vector3(0, 0, 1)), vm.Vector3(0, 1, 0));
    });

    test('the components match the vector conversion', () {
      final zUp = vm.Vector3(10, 20, 30);
      final (x, y, z) = space.components(zUp);

      expect(vm.Vector3(x, y, z), space.point(zUp));
    });

    test('converts back to Z-up', () {
      final zUp = vm.Vector3(1, -2, 3);
      expect(space.fromFilament(space.point(zUp)), zUp);
    });

    test('a converted transform places geometry where its Z-up result '
        'converts to', () {
      final zUp = vm.Matrix4.translation(vm.Vector3(5, 6, 7))
        ..rotateZ(0.3)
        ..scaleByDouble(2, 2, 2, 1);
      final local = vm.Vector3(1, 2, 3);

      final viaFilament = space.transform(zUp).transformed3(local);
      final viaZUp = space.point(zUp.transformed3(local));

      expect((viaFilament - viaZUp).length, closeTo(0, 1e-12));
    });

    test('a converted placement moves Filament geometry where its Z-up '
        'result lands', () {
      final zUp = vm.Matrix4.translation(vm.Vector3(10, 20, 30))
        ..rotateZ(0.5)
        ..rotateX(0.25);
      final local = vm.Vector3(1, 2, 3);

      final viaFilament = space.placement(zUp).transformed3(space.point(local));
      final viaZUp = space.point(zUp.transformed3(local));

      expect((viaFilament - viaZUp).length, closeTo(0, 1e-12));
    });

    test('keeps handedness, so a Z-up cross product converts intact', () {
      final a = vm.Vector3(1, 2, 3);
      final b = vm.Vector3(-2, 0.5, 4);
      final converted = space.point(a).cross(space.point(b));
      expect((converted - space.point(a.cross(b))).length, closeTo(0, 1e-12));
    });
  });

  /// @spec §spec:coordinate-system — the mapping follows the declared convention
  group('FilamentSpace of a convention', () {
    for (final up in SpatialAxis.values) {
      final convention = CoordinateConvention(
        up: up,
        handedness: Handedness.right,
      );

      test('maps $convention up to Filament up', () {
        expect(
          FilamentSpace(convention).point(up.unitVector),
          vm.Vector3(0, 1, 0),
        );
      });

      test('maps $convention by a rotation', () {
        final transform = FilamentSpace(
          convention,
        ).transform(vm.Matrix4.identity());
        expect(transform.determinant(), closeTo(1, 1e-12));
      });

      test('converts $convention points back', () {
        final space = FilamentSpace(convention);
        final point = vm.Vector3(1, -2, 3);
        expect(space.fromFilament(space.point(point)), point);
      });

      test('a $convention placement moves Filament geometry where its '
          'result lands', () {
        final space = FilamentSpace(convention);
        final transform = vm.Matrix4.translation(vm.Vector3(10, 20, 30))
          ..rotateZ(0.5)
          ..rotateX(0.25);
        final local = vm.Vector3(1, 2, 3);

        final viaFilament = space
            .placement(transform)
            .transformed3(space.point(local));
        final viaDeclared = space.point(transform.transformed3(local));

        expect((viaFilament - viaDeclared).length, closeTo(0, 1e-12));
      });
    }

    test('rejects a left-handed convention', () {
      expect(
        () => FilamentSpace(
          const CoordinateConvention(
            up: SpatialAxis.z,
            handedness: Handedness.left,
          ),
        ),
        throwsArgumentError,
      );
    });
  });
}
