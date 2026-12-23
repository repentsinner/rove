import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

/// Tests for the legacy named_destination.dart re-export.
///
/// Verifies that the barrel re-export from named_destination.dart still
/// makes all destination types available. Detailed behavior tests live
/// in destination_test.dart.
void main() {
  group('named_destination.dart re-export', () {
    test('NamedDestination is importable', () {
      final dest = NamedDestination(
        id: 'test-id',
        label: 'Park',
        coordinates: Point.xyz(1, 2, 3),
      );
      expect(dest.label, 'Park');
    });

    test('MachineDestination is importable', () {
      final dest = MachineDestination.withDefaults(
        MachineDestinationKind.machineHome,
      );
      expect(dest.kind, MachineDestinationKind.machineHome);
    });

    test('WellKnownDestination is importable', () {
      final dest = WellKnownDestination.withDefaults(
        WellKnownDestinationKind.toolSetter,
      );
      expect(dest.kind, WellKnownDestinationKind.toolSetter);
    });

    test('Destination sealed type works in switch', () {
      final Destination dest = NamedDestination(
        id: 'test-id',
        label: 'Park',
        coordinates: Point.xyz(0, 0, 0),
      );
      final result = switch (dest) {
        MachineDestination() => 'machine',
        WellKnownDestination() => 'wellKnown',
        NamedDestination() => 'named',
      };
      expect(result, 'named');
    });
  });
}
