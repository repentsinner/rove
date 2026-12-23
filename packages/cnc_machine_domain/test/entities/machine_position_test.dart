import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('MachinePosition', () {
    test('defaults the active coordinate system to G54', () {
      expect(
        MachinePosition.zero().activeCoordinateSystem,
        WorkCoordinateSystem.g54,
      );
    });

    test('withCoordinateSystem carries a system past G59', () {
      const g59point3 = WorkCoordinateSystem(systemNumber: 8);
      final position = MachinePosition.zero().withCoordinateSystem(g59point3);

      expect(position.activeCoordinateSystem, g59point3);
    });

    test('keeps the active coordinate system through other updates', () {
      final position = MachinePosition.zero()
          .withCoordinateSystem(WorkCoordinateSystem.g55)
          .withWorkCoordinates(Point.xyz(1, 2, 3))
          .withMachineCoordinates(Point.xyz(4, 5, 6))
          .withHomingStatus(true);

      expect(position.activeCoordinateSystem, WorkCoordinateSystem.g55);
    });
  });
}
