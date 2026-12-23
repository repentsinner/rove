import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

void main() {
  ProbeProfile makeTouchPlate({
    String? id,
    String? name,
    ProbeType? type,
    double? plateThickness,
    double? xOffset,
    double? yOffset,
    double? defaultFeedRate,
    double? defaultSeekRate,
    double? retractDistance,
  }) {
    return ProbeProfile(
      id: id ?? 'probe-001',
      name: name ?? 'Generic Touch Plate',
      type: type ?? ProbeType.touchPlate,
      plateThickness: plateThickness ?? 19.05,
      xOffset: xOffset ?? 0.0,
      yOffset: yOffset ?? 0.0,
      defaultFeedRate: defaultFeedRate ?? 50.0,
      defaultSeekRate: defaultSeekRate ?? 200.0,
      retractDistance: retractDistance ?? 2.0,
    );
  }

  group('ProbeProfile', () {
    test('constructs with valid parameters', () {
      final profile = makeTouchPlate();
      expect(profile.id, 'probe-001');
      expect(profile.name, 'Generic Touch Plate');
      expect(profile.type, ProbeType.touchPlate);
      expect(profile.plateThickness, 19.05);
      expect(profile.xOffset, 0.0);
      expect(profile.yOffset, 0.0);
      expect(profile.defaultFeedRate, 50.0);
      expect(profile.defaultSeekRate, 200.0);
      expect(profile.retractDistance, 2.0);
    });

    test('constructs tool length sensor profile', () {
      final profile = ProbeProfile(
        id: 'tls-001',
        name: 'Fixed TLS',
        type: ProbeType.toolLengthSensor,
        plateThickness: 0.0,
        xOffset: 0.0,
        yOffset: 0.0,
        defaultFeedRate: 25.0,
        defaultSeekRate: 100.0,
        retractDistance: 5.0,
      );
      expect(profile.type, ProbeType.toolLengthSensor);
    });

    test('constructs stylus profile', () {
      final profile = ProbeProfile(
        id: 'stylus-001',
        name: 'Edge Finder Stylus',
        type: ProbeType.stylus,
        plateThickness: 0.0,
        xOffset: 3.0,
        yOffset: 3.0,
        defaultFeedRate: 30.0,
        defaultSeekRate: 150.0,
        retractDistance: 3.0,
      );
      expect(profile.type, ProbeType.stylus);
      expect(profile.xOffset, 3.0);
      expect(profile.yOffset, 3.0);
    });

    group('validation', () {
      test('throws on empty id', () {
        expect(() => makeTouchPlate(id: ''), throwsA(isA<ArgumentError>()));
      });

      test('throws on empty name', () {
        expect(() => makeTouchPlate(name: ''), throwsA(isA<ArgumentError>()));
      });

      test('throws on negative plateThickness', () {
        expect(
          () => makeTouchPlate(plateThickness: -1.0),
          throwsA(isA<ArgumentError>()),
        );
      });

      test('allows zero plateThickness', () {
        final profile = makeTouchPlate(plateThickness: 0.0);
        expect(profile.plateThickness, 0.0);
      });

      test('throws on negative defaultFeedRate', () {
        expect(
          () => makeTouchPlate(defaultFeedRate: -10.0),
          throwsA(isA<ArgumentError>()),
        );
      });

      test('throws on zero defaultFeedRate', () {
        expect(
          () => makeTouchPlate(defaultFeedRate: 0.0),
          throwsA(isA<ArgumentError>()),
        );
      });

      test('throws on negative defaultSeekRate', () {
        expect(
          () => makeTouchPlate(defaultSeekRate: -10.0),
          throwsA(isA<ArgumentError>()),
        );
      });

      test('throws on zero defaultSeekRate', () {
        expect(
          () => makeTouchPlate(defaultSeekRate: 0.0),
          throwsA(isA<ArgumentError>()),
        );
      });

      test('throws on negative retractDistance', () {
        expect(
          () => makeTouchPlate(retractDistance: -1.0),
          throwsA(isA<ArgumentError>()),
        );
      });

      test('throws on zero retractDistance', () {
        expect(
          () => makeTouchPlate(retractDistance: 0.0),
          throwsA(isA<ArgumentError>()),
        );
      });

      test('throws on NaN plateThickness', () {
        expect(
          () => makeTouchPlate(plateThickness: double.nan),
          throwsA(isA<ArgumentError>()),
        );
      });

      test('throws on infinite defaultFeedRate', () {
        expect(
          () => makeTouchPlate(defaultFeedRate: double.infinity),
          throwsA(isA<ArgumentError>()),
        );
      });
    });

    group('Equatable', () {
      test('equal profiles have same props', () {
        expect(makeTouchPlate(), equals(makeTouchPlate()));
      });

      test('different id produces inequality', () {
        expect(makeTouchPlate(id: 'a'), isNot(makeTouchPlate(id: 'b')));
      });

      test('different type produces inequality', () {
        expect(
          makeTouchPlate(type: ProbeType.touchPlate),
          isNot(makeTouchPlate(type: ProbeType.stylus)),
        );
      });
    });

    group('copyWith', () {
      test('returns identical when no overrides', () {
        final profile = makeTouchPlate();
        expect(profile.copyWith(), equals(profile));
      });

      test('overrides name', () {
        final profile = makeTouchPlate();
        final updated = profile.copyWith(name: 'BitZero v2');
        expect(updated.name, 'BitZero v2');
        expect(updated.id, profile.id);
      });

      test('overrides plateThickness', () {
        final profile = makeTouchPlate();
        final updated = profile.copyWith(plateThickness: 25.4);
        expect(updated.plateThickness, 25.4);
      });
    });

    group('JSON serialization', () {
      test('round-trips through toJson/fromJson', () {
        final profile = makeTouchPlate();
        final json = profile.toJson();
        final restored = ProbeProfile.fromJson(json);
        expect(restored, equals(profile));
      });

      test('preserves all fields through JSON', () {
        final profile = ProbeProfile(
          id: 'bz-v2',
          name: 'Carbide 3D BitZero v2',
          type: ProbeType.touchPlate,
          plateThickness: 14.99,
          xOffset: 10.058,
          yOffset: 10.058,
          defaultFeedRate: 40.0,
          defaultSeekRate: 180.0,
          retractDistance: 3.0,
        );
        final json = profile.toJson();
        final restored = ProbeProfile.fromJson(json);

        expect(restored.id, 'bz-v2');
        expect(restored.name, 'Carbide 3D BitZero v2');
        expect(restored.type, ProbeType.touchPlate);
        expect(restored.plateThickness, 14.99);
        expect(restored.xOffset, 10.058);
        expect(restored.yOffset, 10.058);
        expect(restored.defaultFeedRate, 40.0);
        expect(restored.defaultSeekRate, 180.0);
        expect(restored.retractDistance, 3.0);
      });

      test('handles all probe types', () {
        for (final type in ProbeType.values) {
          final profile = makeTouchPlate(type: type);
          final json = profile.toJson();
          final restored = ProbeProfile.fromJson(json);
          expect(restored.type, type);
        }
      });
    });
  });

  group('ProbeType', () {
    test('has expected values', () {
      expect(
        ProbeType.values,
        containsAll([
          ProbeType.touchPlate,
          ProbeType.toolLengthSensor,
          ProbeType.stylus,
        ]),
      );
    });
  });
}
