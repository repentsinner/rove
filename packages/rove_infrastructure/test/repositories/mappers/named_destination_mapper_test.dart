import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:rove_infrastructure/src/repositories/mappers/named_destination_mapper.dart';
import 'package:test/test.dart';

void main() {
  group('NamedDestinationMapper', () {
    group('toJson', () {
      test('serializes label and coordinates', () {
        final dest = NamedDestination(
          id: 'test-id',
          label: 'Park',
          coordinates: Point.xyz(1, 2, 3),
        );
        final json = NamedDestinationMapper.toJson(dest);
        expect(json['id'], 'test-id');
        expect(json['label'], 'Park');
        expect(json['coordinates'], {'x': 1.0, 'y': 2.0, 'z': 3.0});
        // No isManual, no source — removed from model
        expect(json.containsKey('isManual'), isFalse);
        expect(json.containsKey('source'), isFalse);
      });
    });

    group('fromJson', () {
      test('deserializes label and coordinates', () {
        final json = {
          'id': 'test-id',
          'label': 'Park',
          'coordinates': {'x': 1.0, 'y': 2.0, 'z': 3.0},
        };
        final dest = NamedDestinationMapper.fromJson(json);
        expect(dest.id, 'test-id');
        expect(dest.label, 'Park');
        expect(dest.coordinates, Point.xyz(1, 2, 3));
      });

      test('falls back to name key for backward compatibility', () {
        final json = {
          'id': 'old-id',
          'name': 'Legacy Name',
          'coordinates': {'x': 10.0, 'y': 20.0, 'z': 30.0},
        };
        final dest = NamedDestinationMapper.fromJson(json);
        expect(dest.label, 'Legacy Name');
      });

      test('defaults enabled to true when missing', () {
        final json = {
          'id': 'old-id',
          'label': 'Park',
          'coordinates': {'x': 1.0, 'y': 2.0, 'z': 3.0},
        };
        final dest = NamedDestinationMapper.fromJson(json);
        expect(dest.enabled, isTrue);
      });

      test('reads enabled when present', () {
        final json = {
          'id': 'id',
          'label': 'Park',
          'coordinates': {'x': 1.0, 'y': 2.0, 'z': 3.0},
          'enabled': false,
        };
        final dest = NamedDestinationMapper.fromJson(json);
        expect(dest.enabled, isFalse);
      });
    });

    group('round-trip', () {
      test('named destination survives JSON round-trip', () {
        final original = NamedDestination(
          id: 'test-id',
          label: 'Park',
          coordinates: Point.xyz(100, 200, 50),
        );
        final json = NamedDestinationMapper.toJson(original);
        final restored = NamedDestinationMapper.fromJson(json);
        expect(restored, equals(original));
      });
    });
  });

  group('WellKnownDestinationMapper', () {
    group('toJson', () {
      test('serializes toolSetter with coordinates', () {
        final dest = WellKnownDestination(
          kind: WellKnownDestinationKind.toolSetter,
          label: 'Tool Setter',
          coordinates: Point.xyz(-100, -200, -5),
          enabled: true,
        );
        final json = WellKnownDestinationMapper.toJson(dest);
        expect(json['kind'], 'toolSetter');
        expect(json['label'], 'Tool Setter');
        expect(json['coordinates'], {'x': -100.0, 'y': -200.0, 'z': -5.0});
        expect(json['enabled'], isTrue);
      });

      test('omits coordinates when null', () {
        final dest = WellKnownDestination.withDefaults(
          WellKnownDestinationKind.preflightPause,
        );
        final json = WellKnownDestinationMapper.toJson(dest);
        expect(json.containsKey('coordinates'), isFalse);
        expect(json['enabled'], isFalse);
      });
    });

    group('fromJson', () {
      test('deserializes with coordinates', () {
        final json = {
          'kind': 'toolSetter',
          'label': 'TLS',
          'coordinates': {'x': -50.0, 'y': -100.0, 'z': -3.0},
          'enabled': true,
        };
        final dest = WellKnownDestinationMapper.fromJson(json);
        expect(dest.kind, WellKnownDestinationKind.toolSetter);
        expect(dest.label, 'TLS');
        expect(dest.coordinates, Point.xyz(-50, -100, -3));
        expect(dest.enabled, isTrue);
      });

      test('deserializes without coordinates', () {
        final json = {'kind': 'preflightPause', 'label': 'Dust Shoe'};
        final dest = WellKnownDestinationMapper.fromJson(json);
        expect(dest.kind, WellKnownDestinationKind.preflightPause);
        expect(dest.coordinates, isNull);
        expect(dest.enabled, isFalse);
      });
    });

    group('round-trip', () {
      test('well-known destination with coordinates survives round-trip', () {
        final original = WellKnownDestination(
          kind: WellKnownDestinationKind.toolSetter,
          label: 'My TLS',
          coordinates: Point.xyz(-100, -200, -5),
          enabled: true,
        );
        final json = WellKnownDestinationMapper.toJson(original);
        final restored = WellKnownDestinationMapper.fromJson(json);
        expect(restored, equals(original));
      });

      test(
        'well-known destination without coordinates survives round-trip',
        () {
          const original = WellKnownDestination(
            kind: WellKnownDestinationKind.preflightPause,
            label: 'Dust Shoe',
          );
          final json = WellKnownDestinationMapper.toJson(original);
          final restored = WellKnownDestinationMapper.fromJson(json);
          expect(restored, equals(original));
        },
      );
    });
  });
}
