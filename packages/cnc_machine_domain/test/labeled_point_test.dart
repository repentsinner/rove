import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

/// @spec §spec:labeled-points — LabeledPoint value object equality and category semantics
void main() {
  group('LabeledPoint', () {
    test('equal when position, label, and category match', () {
      final a = LabeledPoint(
        position: Point.xyz(10, 20, 30),
        label: 'G54',
        category: .workOrigin,
      );
      final b = LabeledPoint(
        position: Point.xyz(10, 20, 30),
        label: 'G54',
        category: .workOrigin,
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
    });

    test('not equal when position differs', () {
      final a = LabeledPoint(
        position: Point.xyz(10, 20, 30),
        label: 'G54',
        category: .workOrigin,
      );
      final b = LabeledPoint(
        position: Point.xyz(10, 20, 31),
        label: 'G54',
        category: .workOrigin,
      );
      expect(a, isNot(equals(b)));
    });

    test('not equal when label differs', () {
      final a = LabeledPoint(
        position: Point.xyz(10, 20, 30),
        label: 'G54',
        category: .workOrigin,
      );
      final b = LabeledPoint(
        position: Point.xyz(10, 20, 30),
        label: 'G55',
        category: .workOrigin,
      );
      expect(a, isNot(equals(b)));
    });

    test('not equal when category differs', () {
      final a = LabeledPoint(
        position: Point.xyz(10, 20, 30),
        label: 'Park',
        category: .destination,
      );
      final b = LabeledPoint(
        position: Point.xyz(10, 20, 30),
        label: 'Park',
        category: .workOrigin,
      );
      expect(a, isNot(equals(b)));
    });

    test('toString includes all fields', () {
      final p = LabeledPoint(
        position: Point.xyz(1, 2, 3),
        label: 'Home',
        category: .machinePosition,
      );
      final s = p.toString();
      expect(s, contains('Home'));
      expect(s, contains('machinePosition'));
    });
  });

  group('LabeledPointCategory', () {
    test('enum has exactly three values', () {
      expect(LabeledPointCategory.values, hasLength(3));
    });

    test('exhaustive switch compiles for all values', () {
      for (final cat in LabeledPointCategory.values) {
        final label = switch (cat) {
          .machinePosition => 'mpos',
          .workOrigin => 'wcs',
          .destination => 'dest',
        };
        expect(label, isNotEmpty);
      }
    });
  });

  group('Destination.labeledPoint', () {
    test(
      'NamedDestination produces LabeledPoint with destination category',
      () {
        final dest = NamedDestination(
          id: 'test-id',
          label: 'Probe XY',
          coordinates: Point.xyz(100, 200, 50),
        );
        final lp = dest.labeledPoint!;
        expect(lp.position, equals(dest.coordinates));
        expect(lp.label, equals('Probe XY'));
        expect(lp.category, equals(LabeledPointCategory.destination));
      },
    );

    test('WellKnownDestination with null coordinates returns null', () {
      final dest = WellKnownDestination.withDefaults(
        WellKnownDestinationKind.toolSetter,
      );
      expect(dest.labeledPoint, isNull);
    });

    test('MachineDestination with coordinates returns LabeledPoint', () {
      final dest = MachineDestination(
        kind: MachineDestinationKind.machineHome,
        label: 'Home',
        coordinates: Point.xyz(0, 0, 0),
      );
      final lp = dest.labeledPoint!;
      expect(lp.label, 'Home');
      expect(lp.category, equals(LabeledPointCategory.destination));
    });
  });
}
