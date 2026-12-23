import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('MachineDestination', () {
    test('withDefaults creates machineHome with correct label', () {
      final dest = MachineDestination.withDefaults(
        MachineDestinationKind.machineHome,
      );
      expect(dest.kind, MachineDestinationKind.machineHome);
      expect(dest.label, 'Machine Home (G28)');
      expect(dest.coordinates, isNull);
    });

    test('withDefaults creates toolChange with correct label', () {
      final dest = MachineDestination.withDefaults(
        MachineDestinationKind.toolChange,
      );
      expect(dest.kind, MachineDestinationKind.toolChange);
      expect(dest.label, 'Tool Change (G30)');
      expect(dest.coordinates, isNull);
    });

    test('copyWith updates coordinates', () {
      final dest = MachineDestination.withDefaults(
        MachineDestinationKind.machineHome,
      );
      final updated = dest.copyWith(coordinates: Point.xyz(10, 20, 30));
      expect(updated.coordinates, Point.xyz(10, 20, 30));
      expect(updated.kind, MachineDestinationKind.machineHome);
      expect(updated.label, dest.label);
    });

    test('copyWith updates label', () {
      final dest = MachineDestination.withDefaults(
        MachineDestinationKind.machineHome,
      );
      final updated = dest.copyWith(label: 'Home Sweet Home');
      expect(updated.label, 'Home Sweet Home');
    });

    test('equality based on kind, label, and coordinates', () {
      final a = MachineDestination(
        kind: MachineDestinationKind.machineHome,
        label: 'Home',
        coordinates: Point.xyz(0, 0, 0),
      );
      final b = MachineDestination(
        kind: MachineDestinationKind.machineHome,
        label: 'Home',
        coordinates: Point.xyz(0, 0, 0),
      );
      expect(a, equals(b));
    });

    test('inequality when coordinates differ', () {
      final a = MachineDestination(
        kind: MachineDestinationKind.machineHome,
        label: 'Home',
        coordinates: Point.xyz(0, 0, 0),
      );
      final b = MachineDestination(
        kind: MachineDestinationKind.machineHome,
        label: 'Home',
        coordinates: Point.xyz(1, 0, 0),
      );
      expect(a, isNot(equals(b)));
    });

    test('labeledPoint returns null when coordinates are null', () {
      final dest = MachineDestination.withDefaults(
        MachineDestinationKind.machineHome,
      );
      expect(dest.labeledPoint, isNull);
    });

    test('labeledPoint returns LabeledPoint when coordinates exist', () {
      final dest = MachineDestination(
        kind: MachineDestinationKind.machineHome,
        label: 'Home',
        coordinates: Point.xyz(10, 20, 30),
      );
      final lp = dest.labeledPoint;
      expect(lp, isNotNull);
      expect(lp!.label, 'Home');
      expect(lp.category, LabeledPointCategory.destination);
    });

    test('is a Destination', () {
      final Destination dest = MachineDestination.withDefaults(
        MachineDestinationKind.machineHome,
      );
      expect(dest, isA<MachineDestination>());
    });
  });

  group('WellKnownDestination', () {
    test('withDefaults creates toolSetter', () {
      final dest = WellKnownDestination.withDefaults(
        WellKnownDestinationKind.toolSetter,
      );
      expect(dest.kind, WellKnownDestinationKind.toolSetter);
      expect(dest.label, 'Tool Setter');
      expect(dest.coordinates, isNull);
      expect(dest.enabled, isFalse);
    });

    test('withDefaults creates preflightPause', () {
      final dest = WellKnownDestination.withDefaults(
        WellKnownDestinationKind.preflightPause,
      );
      expect(dest.kind, WellKnownDestinationKind.preflightPause);
      expect(dest.label, 'TLS Pre/Post Pause');
      expect(dest.coordinates, isNull);
      expect(dest.enabled, isFalse);
    });

    test('copyWith updates enabled', () {
      final dest = WellKnownDestination.withDefaults(
        WellKnownDestinationKind.toolSetter,
      );
      final enabled = dest.copyWith(enabled: true);
      expect(enabled.enabled, isTrue);
      expect(enabled.coordinates, isNull);
    });

    test('copyWith updates coordinates', () {
      final dest = WellKnownDestination.withDefaults(
        WellKnownDestinationKind.toolSetter,
      );
      final withCoords = dest.copyWith(coordinates: Point.xyz(-100, -200, -5));
      expect(withCoords.coordinates, Point.xyz(-100, -200, -5));
    });

    test('copyWith updates label', () {
      final dest = WellKnownDestination.withDefaults(
        WellKnownDestinationKind.preflightPause,
      );
      final renamed = dest.copyWith(label: 'Coolant Station');
      expect(renamed.label, 'Coolant Station');
      expect(renamed.kind, WellKnownDestinationKind.preflightPause);
    });

    test('equality includes enabled', () {
      const a = WellKnownDestination(
        kind: WellKnownDestinationKind.toolSetter,
        label: 'Tool Setter',
        enabled: true,
      );
      const b = WellKnownDestination(
        kind: WellKnownDestinationKind.toolSetter,
        label: 'Tool Setter',
      );
      expect(a, isNot(equals(b)));
    });

    test('labeledPoint returns null when coordinates are null', () {
      final dest = WellKnownDestination.withDefaults(
        WellKnownDestinationKind.toolSetter,
      );
      expect(dest.labeledPoint, isNull);
    });

    test('is a Destination', () {
      final Destination dest = WellKnownDestination.withDefaults(
        WellKnownDestinationKind.toolSetter,
      );
      expect(dest, isA<WellKnownDestination>());
    });
  });

  group('NamedDestination', () {
    test('create generates UUID', () {
      final dest = NamedDestination.create(
        label: 'Park',
        coordinates: Point.xyz(100, 200, 50),
      );
      expect(dest.id, isNotEmpty);
      expect(dest.label, 'Park');
      expect(dest.coordinates, Point.xyz(100, 200, 50));
    });

    test('coordinates are required (non-null)', () {
      final dest = NamedDestination(
        id: 'test-id',
        label: 'Park',
        coordinates: Point.xyz(0, 0, 0),
      );
      // coordinates is typed as Point (not Point?), proving non-nullability.
      expect(dest.coordinates, isNotNull);
    });

    test('copyWith updates label', () {
      final dest = NamedDestination(
        id: 'test-id',
        label: 'Park',
        coordinates: Point.xyz(1, 2, 3),
      );
      final renamed = dest.copyWith(label: 'Rest Position');
      expect(renamed.label, 'Rest Position');
      expect(renamed.id, 'test-id');
    });

    test('copyWith updates coordinates', () {
      final dest = NamedDestination(
        id: 'test-id',
        label: 'Park',
        coordinates: Point.xyz(1, 2, 3),
      );
      final moved = dest.copyWith(coordinates: Point.xyz(10, 20, 30));
      expect(moved.coordinates, Point.xyz(10, 20, 30));
    });

    test('enabled defaults to true', () {
      final dest = NamedDestination(
        id: 'test-id',
        label: 'Park',
        coordinates: Point.xyz(1, 2, 3),
      );
      expect(dest.enabled, isTrue);
    });

    test('copyWith updates enabled', () {
      final dest = NamedDestination(
        id: 'test-id',
        label: 'Park',
        coordinates: Point.xyz(1, 2, 3),
      );
      final disabled = dest.copyWith(enabled: false);
      expect(disabled.enabled, isFalse);
      expect(disabled.id, 'test-id');
    });

    test('equality includes enabled', () {
      final a = NamedDestination(
        id: 'same',
        label: 'Park',
        coordinates: Point.xyz(1, 2, 3),
      );
      final b = a.copyWith(enabled: false);
      expect(a, isNot(equals(b)));
    });

    test('equality by id, label, coordinates', () {
      final a = NamedDestination(
        id: 'same',
        label: 'Park',
        coordinates: Point.xyz(1, 2, 3),
      );
      final b = NamedDestination(
        id: 'same',
        label: 'Park',
        coordinates: Point.xyz(1, 2, 3),
      );
      expect(a, equals(b));
    });

    test('inequality when label differs', () {
      final a = NamedDestination(
        id: 'same',
        label: 'Park',
        coordinates: Point.xyz(1, 2, 3),
      );
      final b = NamedDestination(
        id: 'same',
        label: 'Rest',
        coordinates: Point.xyz(1, 2, 3),
      );
      expect(a, isNot(equals(b)));
    });

    test('labeledPoint always returns non-null', () {
      final dest = NamedDestination(
        id: 'test-id',
        label: 'Park',
        coordinates: Point.xyz(10, 20, 30),
      );
      expect(dest.labeledPoint, isNotNull);
      expect(dest.labeledPoint!.label, 'Park');
    });

    test('is a Destination', () {
      final Destination dest = NamedDestination(
        id: 'test-id',
        label: 'Park',
        coordinates: Point.xyz(0, 0, 0),
      );
      expect(dest, isA<NamedDestination>());
    });
  });

  group('routeKey', () {
    test('names a destination by its kind or its id', () {
      expect(
        MachineDestination.withDefaults(
          MachineDestinationKind.machineHome,
        ).routeKey,
        'machine_machineHome',
      );
      expect(
        WellKnownDestination.withDefaults(
          WellKnownDestinationKind.toolSetter,
        ).routeKey,
        'wellknown_toolSetter',
      );
      expect(
        NamedDestination(
          id: 'vise',
          label: 'Vise',
          coordinates: Point.xyz(1, 2, 3),
        ).routeKey,
        'vise',
      );
    });

    test('is the same for a destination whose label or coordinates '
        'changed', () {
      final home = MachineDestination.withDefaults(
        MachineDestinationKind.machineHome,
      );
      expect(
        home.copyWith(label: 'Park', coordinates: Point.xyz(1, 1, 1)).routeKey,
        home.routeKey,
      );
    });

    test('tells every kind apart', () {
      final keys = {
        for (final kind in MachineDestinationKind.values)
          MachineDestination.withDefaults(kind).routeKey,
        for (final kind in WellKnownDestinationKind.values)
          WellKnownDestination.withDefaults(kind).routeKey,
      };
      expect(
        keys,
        hasLength(
          MachineDestinationKind.values.length +
              WellKnownDestinationKind.values.length,
        ),
      );
    });
  });

  group('exhaustive switch', () {
    test('all subtypes handled in switch', () {
      final destinations = <Destination>[
        MachineDestination.withDefaults(MachineDestinationKind.machineHome),
        WellKnownDestination.withDefaults(WellKnownDestinationKind.toolSetter),
        NamedDestination(
          id: 'test',
          label: 'Park',
          coordinates: Point.xyz(0, 0, 0),
        ),
      ];

      final labels = destinations.map((dest) {
        return switch (dest) {
          MachineDestination(:final kind) => 'machine:${kind.name}',
          WellKnownDestination(:final kind) => 'wellKnown:${kind.name}',
          NamedDestination(:final id) => 'named:$id',
        };
      }).toList();

      expect(labels, [
        'machine:machineHome',
        'wellKnown:toolSetter',
        'named:test',
      ]);
    });
  });
}
