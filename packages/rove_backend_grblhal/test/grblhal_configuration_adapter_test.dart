import 'package:cnc_machine_domain/cnc_machine_domain.dart' as domain;
import 'package:gcode_core/gcode_core.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart' as grblhal;
import 'package:rove_backend_grblhal/src/grblhal_configuration_adapter.dart';
import 'package:test/test.dart';

void main() {
  // @spec §spec:machine-definition-status-split — the grbl configuration adapter populates the neutral
  // MachineDefinition from `$`-settings ($11x rate, $13x travel, $12x
  // accel). Additive: the `$`-register MachineConfiguration map is
  // untouched (the settings panel still reads it until the panel split).

  grblhal.ConfigurationSetting setting(int index, String value) =>
      grblhal.ConfigurationSetting(index: index, rawValue: value);

  grblhal.MachineConfiguration configWith(Map<int, String> values) =>
      grblhal.MachineConfiguration(
        settings: {
          for (final e in values.entries) e.key: setting(e.key, e.value),
        },
        isComplete: true,
      );

  group('GrblhalConfigurationAdapter.toDomainDefinition', () {
    test(r'maps $11x to per-axis max rate', () {
      final definition = configWith({
        110: '5000.000',
        111: '4000.000',
        112: '800.000',
      }).toDomainDefinition();

      expect(definition.axisMaxRate(Axis.x), FeedRate.mmPerMin(5000.0));
      expect(definition.axisMaxRate(Axis.y), FeedRate.mmPerMin(4000.0));
      expect(definition.axisMaxRate(Axis.z), FeedRate.mmPerMin(800.0));
    });

    test(r'maps $13x to per-axis max travel', () {
      final definition = configWith({
        130: '1200.000',
        131: '1200.000',
        132: '150.000',
      }).toDomainDefinition();

      expect(definition.axisMaxTravel(Axis.x), 1200.0);
      expect(definition.axisMaxTravel(Axis.y), 1200.0);
      expect(definition.axisMaxTravel(Axis.z), 150.0);
    });

    test(r'maps $12x to per-axis acceleration', () {
      final definition = configWith({
        120: '500.000',
        121: '500.000',
        122: '100.000',
      }).toDomainDefinition();

      expect(definition.axisAcceleration(Axis.x), 500.0);
      expect(definition.axisAcceleration(Axis.y), 500.0);
      expect(definition.axisAcceleration(Axis.z), 100.0);
    });

    test('absent settings read null per axis', () {
      final definition = configWith({110: '5000.000'}).toDomainDefinition();

      expect(definition.axisMaxRate(Axis.x), FeedRate.mmPerMin(5000.0));
      expect(definition.axisMaxRate(Axis.y), isNull);
      expect(definition.axisMaxTravel(Axis.x), isNull);
      expect(definition.axisAcceleration(Axis.x), isNull);
    });

    test('emits editable DefinitionEntry rows for present axis settings', () {
      final definition = configWith({
        110: '5000.000',
        130: '1200.000',
        120: '500.000',
      }).toDomainDefinition();

      // Every grbl entry is editable (settings are live and persistent).
      expect(definition.entries, isNotEmpty);
      expect(definition.entries.every((e) => e.editable), isTrue);

      final rate = definition.entries.firstWhere((e) => e.path == r'$110');
      expect(rate.value, '5000.000');
      expect(rate.unit, 'mm/min');
      // The edit affordance writes back by setting id, and axis settings
      // are written only while idle.
      expect(rate.settingId, 110);
      expect(rate.requiresIdle, isTrue);

      final paths = definition.entries.map((e) => e.path).toList();
      expect(paths, containsAll([r'$110', r'$130', r'$120']));
    });

    test('produces no entries for an empty configuration', () {
      final definition = grblhal.MachineConfiguration().toDomainDefinition();
      expect(definition.entries, isEmpty);
      expect(definition.axisMaxRate(Axis.x), isNull);
    });

    test('returns a domain MachineDefinition type', () {
      final definition = configWith({110: '5000.000'}).toDomainDefinition();
      expect(definition, isA<domain.MachineDefinition>());
    });
  });
}
