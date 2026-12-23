import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  /// @spec §spec:digital-readout — Machine coordinate point representation for DRO
  group('MachineCoordinates', () {
    test('should create coordinates with required values', () {
      final coordinates = Point.xyz(10.0, 20.0, 30.0);

      expect(coordinates.x, 10.0);
      expect(coordinates.y, 20.0);
      expect(coordinates.z, 30.0);
      expect(coordinates.units, 'mm');
    });

    test('should create coordinates with custom units', () {
      final coordinates = Point.xyz(10.0, 20.0, 30.0, units: 'inch');

      expect(coordinates.x, 10.0);
      expect(coordinates.y, 20.0);
      expect(coordinates.z, 30.0);
      expect(coordinates.units, 'inch');
    });

    test('should calculate distance correctly', () {
      final coord1 = Point.xyz(0.0, 0.0, 0.0);
      final coord2 = Point.xyz(3.0, 4.0, 0.0);

      expect(coord1.distanceTo(coord2), 5.0);
    });

    test('should calculate magnitude correctly', () {
      final coordinates = Point.xyz(3.0, 4.0, 0.0);

      expect(coordinates.magnitude, 5.0);
    });

    test('should convert between units correctly', () {
      final mmCoords = Point.xyz(25.4, 50.8, 76.2);

      final inchCoords = mmCoords.inInches;
      expect(inchCoords.x, closeTo(1.0, 0.001));
      expect(inchCoords.y, closeTo(2.0, 0.001));
      expect(inchCoords.z, closeTo(3.0, 0.001));
      expect(inchCoords.units, 'inch');
    });

    test('should create offset coordinates correctly', () {
      final original = Point.xyz(10.0, 20.0, 30.0);

      final offset = original.copyWithOffset(5.0, -10.0, 15.0);
      expect(offset.x, 15.0);
      expect(offset.y, 10.0);
      expect(offset.z, 45.0);
    });

    test('should validate units correctly', () {
      final mmCoords = Point.xyz(10.0, 20.0, 30.0);

      final inchCoords = Point.xyz(10.0, 20.0, 30.0, units: 'inch');

      expect(mmCoords.hasValidUnits, isTrue);
      expect(inchCoords.hasValidUnits, isTrue);
    });

    test('should create using factory method', () {
      final coordinates = Point.create(
        x: 10.0,
        y: 20.0,
        z: 30.0,
        units: 'inch',
      );

      expect(coordinates.x, 10.0);
      expect(coordinates.y, 20.0);
      expect(coordinates.z, 30.0);
      expect(coordinates.units, 'inch');
    });
  });
}
