import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('DefaultRouteBuilder', () {
    const builder = DefaultRouteBuilder();

    final start = Point.xyz(0.0, 0.0, 0.0);
    final end = Point.xyz(100.0, 50.0, -5.0);
    const settings = RouteSettings(traversalZ: 10.0, clearanceFloor: 5.0);

    test('produces a sharp clearance route via withClearance', () {
      final route = builder.build(start: start, end: end, settings: settings);

      final reference = ClearanceRoute.withClearance(
        start,
        end,
        settings.traversalZ,
      );

      expect(route.start, equals(reference.start));
      expect(route.end, equals(reference.end));
      expect(route.clearanceHeight, equals(reference.clearanceHeight));
      expect(route.segments.length, equals(reference.segments.length));
      expect(route.blendSlotCount, equals(0));
    });

    test(
      'ignores machineConfiguration — opencore does not optimize corners',
      () {
        final config = MachineConfiguration(
          settings: {
            110: const ConfigurationEntry(index: 110, value: '5000.0'),
            111: const ConfigurationEntry(index: 111, value: '5000.0'),
            112: const ConfigurationEntry(index: 112, value: '3000.0'),
            120: const ConfigurationEntry(index: 120, value: '2000.0'),
            121: const ConfigurationEntry(index: 121, value: '2000.0'),
            122: const ConfigurationEntry(index: 122, value: '500.0'),
            130: const ConfigurationEntry(index: 130, value: '300.0'),
            131: const ConfigurationEntry(index: 131, value: '300.0'),
            132: const ConfigurationEntry(index: 132, value: '100.0'),
          },
        );

        final withoutConfig = builder.build(
          start: start,
          end: end,
          settings: settings,
        );
        final withConfig = builder.build(
          start: start,
          end: end,
          settings: settings,
          machineConfiguration: config,
        );

        expect(withConfig.start, equals(withoutConfig.start));
        expect(withConfig.end, equals(withoutConfig.end));
        expect(
          withConfig.clearanceHeight,
          equals(withoutConfig.clearanceHeight),
        );
        expect(
          withConfig.segments.length,
          equals(withoutConfig.segments.length),
        );
        expect(withConfig.blendSlotCount, equals(0));
      },
    );

    test('uses settings.traversalZ as the clearance height', () {
      const highTraverse = RouteSettings(traversalZ: 50.0);
      final route = builder.build(
        start: start,
        end: end,
        settings: highTraverse,
      );

      expect(route.clearanceHeight, equals(50.0));
    });
  });
}
