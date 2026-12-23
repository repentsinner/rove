import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

void main() {
  /// @spec §spec:machine-state-abstraction — ToolChangeMode abstracts protocol-specific tool change settings
  group('ToolChangeMode', () {
    test('every mode has a display name', () {
      expect(
        {for (final mode in ToolChangeMode.values) mode: mode.displayName},
        {
          ToolChangeMode.ignore: 'Ignore',
          ToolChangeMode.manual: 'Manual',
          ToolChangeMode.semiAutomatic: 'Semi-Automatic',
          ToolChangeMode.automatic: 'Automatic',
        },
      );
    });

    MachineConfiguration configWith341(int value) {
      return MachineConfiguration(
        settings: {
          341: ConfigurationEntry(index: 341, value: value.toString()),
        },
      );
    }

    test('maps setting 341 value 0 to ignore', () {
      expect(configWith341(0).toolChangeMode, ToolChangeMode.ignore);
    });

    test('maps setting 341 value 1 to manual', () {
      expect(configWith341(1).toolChangeMode, ToolChangeMode.manual);
    });

    test('maps setting 341 value 2 to semiAutomatic', () {
      expect(configWith341(2).toolChangeMode, ToolChangeMode.semiAutomatic);
    });

    test('maps setting 341 value 3 to automatic', () {
      expect(configWith341(3).toolChangeMode, ToolChangeMode.automatic);
    });

    test('returns null when setting 341 is absent', () {
      final config = MachineConfiguration();
      expect(config.toolChangeMode, isNull);
    });

    test('defaults unknown values to ignore', () {
      expect(configWith341(99).toolChangeMode, ToolChangeMode.ignore);
    });
  });
}
