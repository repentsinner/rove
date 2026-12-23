import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('MachineCoordinates', () {
    test('should create 3D point with linear coordinates only', () {
      final point = Point.xyz(1.0, 2.0, 3.0);

      expect(point.x, 1.0);
      expect(point.y, 2.0);
      expect(point.z, 3.0);
      expect(point.a, isNull);
      expect(point.b, isNull);
      expect(point.c, isNull);
    });

    test('should create full 6D point with all coordinates', () {
      final point = Point.xyzabc(1.0, 2.0, 3.0, 90.0, 45.0, 180.0);

      expect(point.x, 1.0);
      expect(point.y, 2.0);
      expect(point.z, 3.0);
      expect(point.a, 90.0);
      expect(point.b, 45.0);
      expect(point.c, 180.0);
    });

    test('should create zero point at origin', () {
      final point = Point.zero();

      expect(point.x, 0.0);
      expect(point.y, 0.0);
      expect(point.z, 0.0);
      expect(point.a, 0.0);
      expect(point.b, 0.0);
      expect(point.c, 0.0);
    });

    test('should get correct values for each axis', () {
      final point = Point.xyzabc(1.0, 2.0, 3.0, 90.0, 45.0, 180.0);

      expect(point.getValue(Axis.x), 1.0);
      expect(point.getValue(Axis.y), 2.0);
      expect(point.getValue(Axis.z), 3.0);
      expect(point.getValue(Axis.a), 90.0);
      expect(point.getValue(Axis.b), 45.0);
      expect(point.getValue(Axis.c), 180.0);
    });

    test('should return null for rotational axes when not set', () {
      final point = Point.xyz(1.0, 2.0, 3.0);

      expect(point.getValue(Axis.x), 1.0);
      expect(point.getValue(Axis.y), 2.0);
      expect(point.getValue(Axis.z), 3.0);
      expect(point.getValue(Axis.a), isNull);
      expect(point.getValue(Axis.b), isNull);
      expect(point.getValue(Axis.c), isNull);
    });

    test('should detect if point has rotational axes', () {
      final point3D = Point.xyz(1.0, 2.0, 3.0);
      final point6D = Point.xyzabc(1.0, 2.0, 3.0, 90.0, null, null);
      final pointZero = Point.zero();

      expect(point3D.hasRotationalAxes, false);
      expect(point6D.hasRotationalAxes, true);
      expect(
        pointZero.hasRotationalAxes,
        true,
      ); // Zero point has all axes including rotational
    });

    test('should detect if point is at origin', () {
      final pointOrigin = Point.zero();
      final pointXYZ = Point.xyz(0.0, 0.0, 0.0);
      final pointNonZero = Point.xyz(1.0, 0.0, 0.0);

      expect(pointOrigin.isOrigin, true);
      expect(pointXYZ.isOrigin, true);
      expect(pointNonZero.isOrigin, false);
    });

    test('should get linear-only coordinates', () {
      final point6D = Point.xyzabc(1.0, 2.0, 3.0, 90.0, 45.0, 180.0);
      final linearPoint = point6D.linearOnly;

      expect(linearPoint.x, 1.0);
      expect(linearPoint.y, 2.0);
      expect(linearPoint.z, 3.0);
      expect(linearPoint.a, isNull);
      expect(linearPoint.b, isNull);
      expect(linearPoint.c, isNull);
    });

    test('should create new point with updated axis value', () {
      final original = Point.xyz(1.0, 2.0, 3.0);

      final updatedX = original.withAxisValue(Axis.x, 10.0);
      final updatedY = original.withAxisValue(Axis.y, 20.0);
      final updatedZ = original.withAxisValue(Axis.z, 30.0);
      final updatedA = original.withAxisValue(Axis.a, 90.0);

      expect(updatedX.x, 10.0);
      expect(updatedX.y, 2.0);
      expect(updatedX.z, 3.0);

      expect(updatedY.x, 1.0);
      expect(updatedY.y, 20.0);
      expect(updatedY.z, 3.0);

      expect(updatedZ.x, 1.0);
      expect(updatedZ.y, 2.0);
      expect(updatedZ.z, 30.0);

      expect(updatedA.x, 1.0);
      expect(updatedA.y, 2.0);
      expect(updatedA.z, 3.0);
      expect(updatedA.a, 90.0);
    });

    test('should be equal when coordinates are same', () {
      final point1 = Point.xyz(1.0, 2.0, 3.0);
      final point2 = Point.xyz(1.0, 2.0, 3.0);
      final point3 = Point.xyzabc(1.0, 2.0, 3.0, null, null, null);

      expect(point1, point2);
      expect(point1, point3);
      expect(point1.hashCode, point2.hashCode);
    });

    test('should not be equal when coordinates differ', () {
      final point1 = Point.xyz(1.0, 2.0, 3.0);
      final point2 = Point.xyz(1.1, 2.0, 3.0);
      final point3 = Point.xyzabc(1.0, 2.0, 3.0, 90.0, null, null);

      expect(point1, isNot(point2));
      expect(point1, isNot(point3));
    });

    test('should have proper string representation', () {
      final point3D = Point.xyz(1.0, 2.0, 3.0);
      final point6D = Point.xyzabc(1.0, 2.0, 3.0, 90.0, 45.0, 180.0);
      final pointPartial = Point.xyzabc(1.0, 2.0, 3.0, 90.0, null, null);

      expect(point3D.toString(), 'Point(X:1.0, Y:2.0, Z:3.0 mm)');
      expect(
        point6D.toString(),
        'Point(X:1.0, Y:2.0, Z:3.0, A:90.0, B:45.0, C:180.0 mm)',
      );
      expect(pointPartial.toString(), 'Point(X:1.0, Y:2.0, Z:3.0, A:90.0 mm)');
    });

    test('should work with exhaustive pattern matching on axis', () {
      final point = Point.xyzabc(1.0, 2.0, 3.0, 90.0, 45.0, 180.0);

      for (final axis in Axis.all) {
        final value = point.getValue(axis);

        // Test exhaustive switch using sealed Axis class
        final expected = switch (axis) {
          XAxis() => 1.0,
          YAxis() => 2.0,
          ZAxis() => 3.0,
          AAxis() => 90.0,
          BAxis() => 45.0,
          CAxis() => 180.0,
        };

        expect(value, expected);
      }
    });
  });
}
