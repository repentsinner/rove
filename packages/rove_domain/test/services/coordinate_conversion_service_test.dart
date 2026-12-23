import 'dart:math' as math;

import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

void main() {
  /// @spec §spec:coordinate-system — Coordinate system transformation between CNC and renderer
  group('CoordinateConversionService', () {
    late CoordinateConversionService service;

    setUp(() {
      service = CoordinateConversionService();
    });

    group('gltfYUpToZUpTransform', () {
      test('is equivalent to rotateX(pi/2)', () {
        final expected = vm.Matrix4.rotationX(math.pi / 2);
        final actual = CoordinateConversionService.gltfYUpToZUpTransform;

        // Compare all 16 matrix elements
        for (var i = 0; i < 16; i++) {
          expect(
            actual.storage[i],
            closeTo(expected.storage[i], 1e-10),
            reason: 'Matrix element [$i] differs',
          );
        }
      });

      test('transforms Y-up unit vector to Z-up', () {
        final yUp = vm.Vector3(0, 1, 0);
        final transform = CoordinateConversionService.gltfYUpToZUpTransform;
        final result = transform.transformed3(yUp);

        expect(result.x, closeTo(0, 1e-10));
        expect(result.y, closeTo(0, 1e-10));
        expect(result.z, closeTo(1, 1e-10));
      });

      test('preserves X-axis', () {
        final xAxis = vm.Vector3(1, 0, 0);
        final transform = CoordinateConversionService.gltfYUpToZUpTransform;
        final result = transform.transformed3(xAxis);

        expect(result.x, closeTo(1, 1e-10));
        expect(result.y, closeTo(0, 1e-10));
        expect(result.z, closeTo(0, 1e-10));
      });

      test('transforms Z-axis to negative Y', () {
        final zAxis = vm.Vector3(0, 0, 1);
        final transform = CoordinateConversionService.gltfYUpToZUpTransform;
        final result = transform.transformed3(zAxis);

        expect(result.x, closeTo(0, 1e-10));
        expect(result.y, closeTo(-1, 1e-10));
        expect(result.z, closeTo(0, 1e-10));
      });
    });

    group('cncToDisplay', () {
      test('negates Y coordinate', () {
        final cnc = vm.Vector3(10, 20, 5);
        final display = service.cncToDisplay(cnc);

        expect(display.x, equals(10));
        expect(display.y, equals(-20));
        expect(display.z, equals(5));
      });
    });

    group('displayToCnc', () {
      test('negates Y coordinate back', () {
        final display = vm.Vector3(10, -20, 5);
        final cnc = service.displayToCnc(display);

        expect(cnc.x, equals(10));
        expect(cnc.y, equals(20));
        expect(cnc.z, equals(5));
      });
    });
  });
}
