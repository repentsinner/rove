import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  // @spec §spec:machine-definition-status-split — MachineDefinition is the backend-neutral, semantic
  // half of the state/definition split: per-axis max rate, travel, and
  // acceleration, plus a neutral DefinitionEntry list for the Profile
  // panel. It is NOT register-shaped — no grbl `$`-numbers appear here.

  group('MachineDefinition semantic accessors', () {
    test('axisMaxRate returns the per-axis FeedRate', () {
      final definition = MachineDefinition(
        axisMaxRates: {Axis.x: 5000.0, Axis.y: 4000.0, Axis.z: 800.0},
      );

      expect(definition.axisMaxRate(Axis.x), FeedRate.mmPerMin(5000.0));
      expect(definition.axisMaxRate(Axis.y), FeedRate.mmPerMin(4000.0));
      expect(definition.axisMaxRate(Axis.z), FeedRate.mmPerMin(800.0));
    });

    test('axisMaxRate returns null for an unpopulated axis', () {
      final definition = MachineDefinition(axisMaxRates: {Axis.x: 5000.0});

      expect(definition.axisMaxRate(Axis.y), isNull);
      expect(definition.axisMaxRate(Axis.a), isNull);
    });

    test('axisMaxTravel returns the per-axis travel in mm', () {
      final definition = MachineDefinition(
        axisMaxTravels: {Axis.x: 1200.0, Axis.y: 1200.0, Axis.z: 150.0},
      );

      expect(definition.axisMaxTravel(Axis.x), 1200.0);
      expect(definition.axisMaxTravel(Axis.z), 150.0);
      expect(definition.axisMaxTravel(Axis.a), isNull);
    });

    test('axisAcceleration returns the per-axis acceleration', () {
      final definition = MachineDefinition(
        axisAccelerations: {Axis.x: 500.0, Axis.y: 500.0, Axis.z: 100.0},
      );

      expect(definition.axisAcceleration(Axis.x), 500.0);
      expect(definition.axisAcceleration(Axis.z), 100.0);
      expect(definition.axisAcceleration(Axis.a), isNull);
    });

    test('absent acceleration is honestly null (LinuxCNC case)', () {
      // §spec:machine-definition-status-split Decision 2: LinuxCNC carries no acceleration on any wire,
      // so axisAcceleration is null per-entry — never faked.
      final definition = MachineDefinition(
        axisMaxRates: {Axis.x: 5000.0},
        axisMaxTravels: {Axis.x: 1200.0},
      );

      expect(definition.axisAcceleration(Axis.x), isNull);
    });
  });

  group('DefinitionEntry', () {
    test('carries path, label, value, and per-entry metadata', () {
      const entry = DefinitionEntry(
        path: r'$110',
        label: 'X-axis maximum rate',
        value: '5000.000',
        unit: 'mm/min',
        type: 'decimal',
        min: 0.0,
        max: 10000.0,
        group: 'Axis',
        editable: true,
      );

      expect(entry.path, r'$110');
      expect(entry.label, 'X-axis maximum rate');
      expect(entry.value, '5000.000');
      expect(entry.unit, 'mm/min');
      expect(entry.editable, isTrue);
      expect(entry.group, 'Axis');
    });

    test('value equality compares all fields', () {
      const a = DefinitionEntry(
        path: 'TRAJ.MAX_VELOCITY',
        label: 'Trajectory max velocity',
        value: '300.000',
        group: 'Trajectory',
      );
      const b = DefinitionEntry(
        path: 'TRAJ.MAX_VELOCITY',
        label: 'Trajectory max velocity',
        value: '300.000',
        group: 'Trajectory',
      );

      expect(a, b);
    });

    test('defaults: editable false, nullable metadata absent', () {
      const entry = DefinitionEntry(
        path: 'X',
        label: 'X',
        value: '0',
        group: 'g',
      );

      expect(entry.editable, isFalse);
      expect(entry.unit, isNull);
      expect(entry.type, isNull);
      expect(entry.min, isNull);
      expect(entry.max, isNull);
    });
  });

  group('MachineDefinition entries list', () {
    test('exposes the neutral DefinitionEntry rows in order', () {
      const entries = [
        DefinitionEntry(
          path: r'$110',
          label: 'X max rate',
          value: '5000',
          group: 'Axis',
          editable: true,
        ),
        DefinitionEntry(
          path: r'$130',
          label: 'X max travel',
          value: '1200',
          group: 'Axis',
          editable: true,
        ),
      ];
      final definition = MachineDefinition(entries: entries);

      expect(definition.entries, entries);
    });

    test('entries default to empty', () {
      final definition = MachineDefinition();
      expect(definition.entries, isEmpty);
    });
  });
}
