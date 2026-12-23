import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/repositories/mappers/machine_profile_mapper.dart';

void main() {
  group('MachineProfile clearanceHeightOffset', () {
    test('defaults to 0.0', () {
      final profile = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
      );

      expect(profile.clearanceHeightOffset, 0.0);
    });

    test('toJson/fromJson round-trip preserves clearanceHeightOffset', () {
      final profile = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
        clearanceHeightOffset: 25.0,
      );

      final json = MachineProfileMapper.toJson(profile);
      final restored = MachineProfileMapper.fromJson(json);

      expect(restored.clearanceHeightOffset, 25.0);
      expect(restored, equals(profile));
    });

    test('fromJson defaults to 0.0 when key is missing', () {
      final json = {
        'id': 'test-id',
        'name': 'Test',
        'controllerAddress': 'ws://localhost:81',
      };

      final profile = MachineProfileMapper.fromJson(json);

      expect(profile.clearanceHeightOffset, 0.0);
    });

    test('copyWith preserves clearanceHeightOffset when not overridden', () {
      final profile = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
        clearanceHeightOffset: 30.0,
      );

      final copied = profile.copyWith(name: 'Updated');

      expect(copied.name, 'Updated');
      expect(copied.clearanceHeightOffset, 30.0);
    });

    test('copyWith overrides clearanceHeightOffset', () {
      final profile = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
        clearanceHeightOffset: 30.0,
      );

      final copied = profile.copyWith(clearanceHeightOffset: 50.0);

      expect(copied.clearanceHeightOffset, 50.0);
    });

    test('Equatable props include clearanceHeightOffset', () {
      final profileA = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
        clearanceHeightOffset: 25.0,
      );

      final profileB = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
        clearanceHeightOffset: 50.0,
      );

      expect(profileA, isNot(equals(profileB)));
    });
  });

  group('MachineProfile programDirectory', () {
    test('toJson/fromJson round-trip preserves programDirectory', () {
      final profile = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
        programDirectory: '/home/operator/nc_files',
      );

      final json = MachineProfileMapper.toJson(profile);
      final restored = MachineProfileMapper.fromJson(json);

      expect(restored.programDirectory, '/home/operator/nc_files');
      expect(restored, equals(profile));
    });

    test('fromJson yields null programDirectory when key is missing', () {
      final json = {
        'id': 'test-id',
        'name': 'Test',
        'controllerAddress': 'ws://localhost:81',
      };

      final profile = MachineProfileMapper.fromJson(json);

      expect(profile.programDirectory, isNull);
    });

    test('toJson omits programDirectory key when null', () {
      final profile = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
      );

      final json = MachineProfileMapper.toJson(profile);

      expect(json.containsKey('programDirectory'), isFalse);
    });
  });

  group('MachineProfile well-known destinations', () {
    test('default profile has all well-known destinations', () {
      final profile = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
      );
      expect(
        profile.wellKnownDestinations,
        hasLength(WellKnownDestinationKind.values.length),
      );
    });

    test('toolSetter accessor returns tool setter destination', () {
      final profile = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
      );
      expect(profile.toolSetter.kind, WellKnownDestinationKind.toolSetter);
      expect(profile.toolSetter.enabled, isFalse);
      expect(profile.toolSetter.coordinates, isNull);
    });

    test('preflightPause accessor returns preflight pause destination', () {
      final profile = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
      );
      expect(
        profile.preflightPause.kind,
        WellKnownDestinationKind.preflightPause,
      );
      expect(profile.preflightPause.label, 'TLS Pre/Post Pause');
    });

    test('updateWellKnownDestination enables and sets coordinates', () {
      final profile = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
      );

      final updated = profile.updateWellKnownDestination(
        profile.toolSetter.copyWith(
          enabled: true,
          coordinates: Point.xyz(-100, -200, -5),
        ),
      );

      expect(updated.toolSetter.enabled, isTrue);
      expect(updated.toolSetter.coordinates, Point.xyz(-100, -200, -5));
    });

    test('toJson/fromJson round-trip preserves well-known destinations', () {
      var profile = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
      );

      profile = profile.updateWellKnownDestination(
        profile.toolSetter.copyWith(
          enabled: true,
          coordinates: Point.xyz(-100, -200, -5),
          label: 'My TLS',
        ),
      );

      final json = MachineProfileMapper.toJson(profile);
      final restored = MachineProfileMapper.fromJson(json);

      expect(restored.toolSetter.enabled, isTrue);
      expect(restored.toolSetter.coordinates, Point.xyz(-100, -200, -5));
      expect(restored.toolSetter.label, 'My TLS');
      expect(restored, equals(profile));
    });

    test('fromJson fills defaults for missing well-known destinations', () {
      final json = {
        'id': 'test-id',
        'name': 'Test',
        'controllerAddress': 'ws://localhost:81',
        // No wellKnownDestinations key
      };

      final profile = MachineProfileMapper.fromJson(json);

      expect(
        profile.wellKnownDestinations,
        hasLength(WellKnownDestinationKind.values.length),
      );
      expect(profile.toolSetter.enabled, isFalse);
    });
  });

  group('MachineProfile named destinations', () {
    test('namedDestinations defaults to empty', () {
      final profile = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
      );
      expect(profile.namedDestinations, isEmpty);
    });

    test('addNamedDestination appends to list', () {
      final profile = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
      );

      final dest = NamedDestination(
        id: 'park-id',
        label: 'Park',
        coordinates: Point.xyz(100, 200, 50),
      );

      final updated = profile.addNamedDestination(dest);
      expect(updated.namedDestinations, hasLength(1));
      expect(updated.namedDestinations.first.label, 'Park');
    });

    test('removeNamedDestination removes by ID', () {
      final dest = NamedDestination(
        id: 'park-id',
        label: 'Park',
        coordinates: Point.xyz(100, 200, 50),
      );
      final profile = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
        namedDestinations: [dest],
      );

      final updated = profile.removeNamedDestination('park-id');
      expect(updated.namedDestinations, isEmpty);
    });

    test('toJson/fromJson round-trip preserves named destinations', () {
      final dest = NamedDestination(
        id: 'park-id',
        label: 'Park',
        coordinates: Point.xyz(100, 200, 50),
      );
      final profile = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
        namedDestinations: [dest],
      );

      final json = MachineProfileMapper.toJson(profile);
      final restored = MachineProfileMapper.fromJson(json);

      expect(restored.namedDestinations, hasLength(1));
      expect(restored.namedDestinations.first.label, 'Park');
      expect(restored, equals(profile));
    });
  });

  group('MachineProfile machine destination labels', () {
    test('defaults to standard labels', () {
      final profile = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
      );
      expect(
        profile.machineDestinationLabels[MachineDestinationKind.machineHome],
        'Machine Home (G28)',
      );
      expect(
        profile.machineDestinationLabels[MachineDestinationKind.toolChange],
        'Tool Change (G30)',
      );
    });

    test('toJson/fromJson round-trip preserves custom labels', () {
      final profile = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
        machineDestinationLabels: {
          MachineDestinationKind.machineHome: 'My Home',
          MachineDestinationKind.toolChange: 'ATC Station',
        },
      );

      final json = MachineProfileMapper.toJson(profile);
      final restored = MachineProfileMapper.fromJson(json);

      expect(
        restored.machineDestinationLabels[MachineDestinationKind.machineHome],
        'My Home',
      );
      expect(restored, equals(profile));
    });
  });

  group('MachineProfile allDestinations', () {
    test('merges machine, well-known, and named destinations', () {
      var profile = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
        namedDestinations: [
          NamedDestination(
            id: 'park',
            label: 'Park',
            coordinates: Point.xyz(100, 200, 50),
          ),
        ],
      );

      profile = profile.updateWellKnownDestination(
        profile.toolSetter.copyWith(
          enabled: true,
          coordinates: Point.xyz(-100, -200, -5),
        ),
      );

      final all = profile.allDestinations(
        machineCoordinates: {
          MachineDestinationKind.machineHome: Point.xyz(0, 0, 0),
          MachineDestinationKind.toolChange: Point.xyz(-300, 0, 0),
        },
      );

      // 2 machine + 1 enabled well-known + 1 named = 4
      expect(all, hasLength(4));
      expect(all[0], isA<MachineDestination>());
      expect(all[1], isA<MachineDestination>());
      expect(all[2], isA<WellKnownDestination>());
      expect(all[3], isA<NamedDestination>());
    });

    test('excludes disabled well-known destinations', () {
      final profile = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
      );

      // Default: both well-known disabled
      final all = profile.allDestinations();
      expect(all, isEmpty);
    });

    test('excludes disabled named destinations', () {
      final profile = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
        namedDestinations: [
          NamedDestination(
            id: 'on',
            label: 'On',
            coordinates: Point.xyz(1, 2, 3),
          ),
          NamedDestination(
            id: 'off',
            label: 'Off',
            coordinates: Point.xyz(4, 5, 6),
            enabled: false,
          ),
        ],
      );

      final named = profile.allDestinations().whereType<NamedDestination>();
      expect(named, hasLength(1));
      expect(named.first.id, 'on');
    });

    test('excludes well-known destinations with null coordinates', () {
      var profile = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
      );

      // Enable but no coordinates
      profile = profile.updateWellKnownDestination(
        profile.toolSetter.copyWith(enabled: true),
      );

      final all = profile.allDestinations();
      expect(all.whereType<WellKnownDestination>(), isEmpty);
    });
  });

  /// @spec §spec:camera-front-bias — the operator's side is a profile setting
  group('MachineProfile machineFront', () {
    MachineProfile profile({MachineFront? front}) => MachineProfile(
      id: 'test-id',
      name: 'Test',
      controllerAddress: 'ws://localhost:81',
      machineFront: front ?? MachineFront.positiveY,
    );

    test('defaults to the −Y side, with Y running away from the operator', () {
      expect(
        MachineProfile(
          id: 'test-id',
          name: 'Test',
          controllerAddress: 'ws://localhost:81',
        ).machineFront,
        MachineFront.negativeY,
      );
    });

    test('toJson/fromJson round-trip preserves machineFront', () {
      final original = profile(front: MachineFront.negativeY);

      final restored = MachineProfileMapper.fromJson(
        MachineProfileMapper.toJson(original),
      );

      expect(restored.machineFront, MachineFront.negativeY);
      expect(restored, equals(original));
    });

    test('fromJson defaults to −Y when the key is missing or unknown', () {
      for (final raw in [null, 'sideways']) {
        final json = <String, dynamic>{
          'id': 'test-id',
          'name': 'Test',
          'controllerAddress': 'ws://localhost:81',
          'machineFront': ?raw,
        };

        expect(
          MachineProfileMapper.fromJson(json).machineFront,
          MachineFront.negativeY,
        );
      }
    });

    test('copyWith replaces machineFront and keeps it otherwise', () {
      final original = profile(front: MachineFront.negativeX);

      expect(
        original.copyWith(name: 'Updated').machineFront,
        MachineFront.negativeX,
      );
      expect(
        original.copyWith(machineFront: .positiveX).machineFront,
        MachineFront.positiveX,
      );
    });
  });
}
