import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:test/test.dart';

void main() {
  /// @spec 5.2 -- MachineConfiguration stores grblHAL settings collection
  group('MachineConfiguration Entity', () {
    late ConfigurationSetting testSetting;

    setUp(() {
      testSetting = ConfigurationSetting.create(
        index: 100,
        rawValue: '250.000',
        description: 'X steps/mm',
      );
    });

    group('Construction', () {
      test('should create empty configuration', () {
        final config = MachineConfiguration();

        expect(config.settings, isEmpty);
        expect(config.isComplete, isFalse);
        expect(config.firmwareVersion, isNull);
      });

      test('should create configuration with settings', () {
        final settings = {100: testSetting};
        final config = MachineConfiguration(
          settings: settings,
          isComplete: true,
          firmwareVersion: 'GrblHAL 1.1f',
        );

        expect(config.settings, equals(settings));
        expect(config.isComplete, isTrue);
        expect(config.firmwareVersion, equals('GrblHAL 1.1f'));
      });
    });

    group('Equality', () {
      test('should be equal when all properties match', () {
        final config1 = MachineConfiguration(
          settings: {100: testSetting},
          isComplete: true,
        );

        final config2 = MachineConfiguration(
          settings: {100: testSetting},
          isComplete: true,
        );

        expect(config1, equals(config2));
        expect(config1.hashCode, equals(config2.hashCode));
      });

      test('should not be equal when settings differ', () {
        final config1 = MachineConfiguration(settings: {100: testSetting});

        final differentSetting = ConfigurationSetting.create(
          index: 101,
          rawValue: '250.000',
        );

        final config2 = MachineConfiguration(settings: {101: differentSetting});

        expect(config1, isNot(equals(config2)));
      });
    });

    group('Setting Access', () {
      test('should get setting by number', () {
        final config = MachineConfiguration(settings: {100: testSetting});

        expect(config.getSetting(100), equals(testSetting));
        expect(config.getSetting(101), isNull);
      });

      test('should get numeric value for setting', () {
        final config = MachineConfiguration(settings: {100: testSetting});

        expect(config.getNumeric(100), equals(250.0));
        expect(config.getNumeric(101), isNull);
      });

      test('should get boolean value for setting', () {
        final boolSetting = ConfigurationSetting.create(
          index: 20,
          rawValue: '1',
          description: 'Soft limits enable',
        );

        final config = MachineConfiguration(settings: {20: boolSetting});

        expect(config.getBoolean(20), isTrue);
        expect(config.getBoolean(21), isNull);
      });

      test('should get string value for setting', () {
        final config = MachineConfiguration(settings: {100: testSetting});

        expect(config.getString(100), equals('250.000'));
        expect(config.getString(101), isNull);
      });
    });

    group('Typed Accessors', () {
      test('should provide typed accessors for common settings', () {
        final settings = {
          100: ConfigurationSetting.create(index: 100, rawValue: '250.0'),
          110: ConfigurationSetting.create(index: 110, rawValue: '5000.0'),
          120: ConfigurationSetting.create(index: 120, rawValue: '500.0'),
          130: ConfigurationSetting.create(index: 130, rawValue: '200.0'),
        };

        final config = MachineConfiguration(settings: settings);

        expect(config.xStepsPerMm, equals(250.0));
        expect(config.xMaxRate, equals(5000.0));
        expect(config.xAcceleration, equals(500.0));
        expect(config.xMaxTravel, equals(200.0));
      });

      test('should return null for missing settings', () {
        final config = MachineConfiguration();

        expect(config.xStepsPerMm, isNull);
        expect(config.yMaxRate, isNull);
        expect(config.zAcceleration, isNull);
      });

      test('should provide boolean accessors', () {
        final settings = {
          20: ConfigurationSetting.create(index: 20, rawValue: '1'),
          21: ConfigurationSetting.create(index: 21, rawValue: '0'),
          22: ConfigurationSetting.create(index: 22, rawValue: 'true'),
        };

        final config = MachineConfiguration(settings: settings);

        expect(config.softLimitsEnable, isTrue);
        expect(config.hardLimitsEnable, isFalse);
        expect(config.homingEnable, isTrue);
      });
    });

    group('copyWith', () {
      test('should create copy with updated properties', () {
        final original = MachineConfiguration(settings: {100: testSetting});

        final updated = original.copyWith(isComplete: true);

        expect(updated.settings, equals(original.settings));
        expect(updated.isComplete, isTrue);
      });

      test('should preserve original properties when not specified', () {
        final original = MachineConfiguration(
          settings: {100: testSetting},
          isComplete: true,
          firmwareVersion: 'GrblHAL 1.1f',
        );

        final updated = original.copyWith(isComplete: false);

        expect(updated.settings, equals(original.settings));
        expect(updated.firmwareVersion, equals(original.firmwareVersion));
        expect(updated.isComplete, isFalse);
      });
    });

    group('Setting Management', () {
      test('should add or update single setting', () {
        final original = MachineConfiguration(settings: {100: testSetting});

        final newSetting = ConfigurationSetting.create(
          index: 101,
          rawValue: '250.000',
          description: 'Y steps/mm',
        );

        final updated = original.withSetting(newSetting);

        expect(updated.settings.length, equals(2));
        expect(updated.getSetting(100), equals(testSetting));
        expect(updated.getSetting(101), equals(newSetting));
      });

      test('should update existing setting', () {
        final original = MachineConfiguration(settings: {100: testSetting});

        final updatedSetting = ConfigurationSetting.create(
          index: 100,
          rawValue: '300.000',
          description: 'X steps/mm (updated)',
        );

        final updated = original.withSetting(updatedSetting);

        expect(updated.settings.length, equals(1));
        expect(updated.getSetting(100), equals(updatedSetting));
        expect(updated.getSetting(100)?.rawValue, equals('300.000'));
      });

      test('should add multiple settings', () {
        final original = MachineConfiguration();

        final newSettings = [
          ConfigurationSetting.create(index: 100, rawValue: '250.0'),
          ConfigurationSetting.create(index: 101, rawValue: '250.0'),
          ConfigurationSetting.create(index: 102, rawValue: '250.0'),
        ];

        final updated = original.withSettings(newSettings);

        expect(updated.settings.length, equals(3));
        expect(updated.getSetting(100)?.rawValue, equals('250.0'));
        expect(updated.getSetting(101)?.rawValue, equals('250.0'));
        expect(updated.getSetting(102)?.rawValue, equals('250.0'));
      });
    });

    group('Validation', () {
      test('should validate configuration completeness', () {
        final incompleteConfig = MachineConfiguration(
          settings: {100: testSetting},
        );

        final completeConfig = MachineConfiguration(
          settings: {
            100: ConfigurationSetting.create(index: 100, rawValue: '250.0'),
            101: ConfigurationSetting.create(index: 101, rawValue: '250.0'),
            102: ConfigurationSetting.create(index: 102, rawValue: '250.0'),
            110: ConfigurationSetting.create(index: 110, rawValue: '5000.0'),
            111: ConfigurationSetting.create(index: 111, rawValue: '5000.0'),
            112: ConfigurationSetting.create(index: 112, rawValue: '5000.0'),
          },
          isComplete: true,
        );

        expect(incompleteConfig.hasMinimalConfiguration(), isFalse);
        expect(completeConfig.hasMinimalConfiguration(), isTrue);
      });

      test('should validate critical settings are present', () {
        final config = MachineConfiguration(
          settings: {
            100: ConfigurationSetting.create(index: 100, rawValue: '250.0'),
            101: ConfigurationSetting.create(index: 101, rawValue: '250.0'),
            102: ConfigurationSetting.create(index: 102, rawValue: '250.0'),
          },
        );

        expect(config.hasCriticalSettings(), isTrue);

        final incompleteCritical = MachineConfiguration(
          settings: {
            100: ConfigurationSetting.create(index: 100, rawValue: '250.0'),
          },
        );

        expect(incompleteCritical.hasCriticalSettings(), isFalse);
      });
    });

    group('toString', () {
      test('should provide meaningful string representation', () {
        final config = MachineConfiguration(
          settings: {100: testSetting},
          firmwareVersion: 'GrblHAL 1.1f',
        );

        final result = config.toString();
        expect(result, contains('MachineConfiguration'));
        expect(result, contains('1 settings'));
        expect(result, contains('GrblHAL 1.1f'));
      });
    });
  });

  group('MachineConfiguration spindle/laser getters', () {
    MachineConfiguration configWith(Map<int, String> values) {
      final settings = values.map(
        (index, raw) =>
            MapEntry(index, ConfigurationSetting(index: index, rawValue: raw)),
      );

      return MachineConfiguration(settings: settings);
    }

    test('\$33 spindleTypeSelect returns numeric value', () {
      final config = configWith({33: '5'});
      expect(config.spindleTypeSelect, 5.0);
    });

    test('\$33 spindleTypeSelect returns null when absent', () {
      final config = configWith({});
      expect(config.spindleTypeSelect, isNull);
    });

    test('\$666 capabilitiesBitfield returns numeric value', () {
      final config = configWith({666: '255'});
      expect(config.capabilitiesBitfield, 255.0);
    });

    test('\$666 capabilitiesBitfield returns null when absent', () {
      final config = configWith({});
      expect(config.capabilitiesBitfield, isNull);
    });

    test('\$730 maxLaserPower returns numeric value', () {
      final config = configWith({730: '1000'});
      expect(config.maxLaserPower, 1000.0);
    });

    test('\$730 maxLaserPower returns null when absent', () {
      final config = configWith({});
      expect(config.maxLaserPower, isNull);
    });

    test('existing spindle getters still work (\$30, \$31, \$32)', () {
      final config = configWith({30: '24000', 31: '1000', 32: '1'});
      expect(config.spindleMaxRpm, 24000.0);
      expect(config.spindleMinRpm, 1000.0);
      expect(config.laserMode, 1);
    });
  });

  /// @spec §spec:work-envelope-protection — hasWorkEnvelope consolidates $130–$132 null checks
  group('hasWorkEnvelope', () {
    MachineConfiguration configWith(Map<int, String> values) {
      final settings = values.map(
        (index, raw) =>
            MapEntry(index, ConfigurationSetting(index: index, rawValue: raw)),
      );
      return MachineConfiguration(settings: settings);
    }

    test('returns true when \$130, \$131, \$132 are all present', () {
      final config = configWith({130: '300', 131: '300', 132: '100'});
      expect(config.hasWorkEnvelope, isTrue);
    });

    test('returns false when \$130 is missing', () {
      final config = configWith({131: '300', 132: '100'});
      expect(config.hasWorkEnvelope, isFalse);
    });

    test('returns false when \$131 is missing', () {
      final config = configWith({130: '300', 132: '100'});
      expect(config.hasWorkEnvelope, isFalse);
    });

    test('returns false when \$132 is missing', () {
      final config = configWith({130: '300', 131: '300'});
      expect(config.hasWorkEnvelope, isFalse);
    });

    test('returns false when no travel settings present', () {
      final config = configWith({});
      expect(config.hasWorkEnvelope, isFalse);
    });
  });

  /// @spec §spec:work-envelope-protection — hasMachineLimits checks travel + rate settings
  group('hasMachineLimits', () {
    MachineConfiguration configWith(Map<int, String> values) {
      final settings = values.map(
        (index, raw) =>
            MapEntry(index, ConfigurationSetting(index: index, rawValue: raw)),
      );
      return MachineConfiguration(settings: settings);
    }

    test('returns true when travel and rate settings all present', () {
      final config = configWith({
        110: '5000', 111: '5000', 112: '2000', // rates
        130: '300', 131: '300', 132: '100', // travel
      });
      expect(config.hasMachineLimits, isTrue);
    });

    test('returns false when rates present but travel missing', () {
      final config = configWith({110: '5000', 111: '5000', 112: '2000'});
      expect(config.hasMachineLimits, isFalse);
    });

    test('returns false when travel present but rates missing', () {
      final config = configWith({130: '300', 131: '300', 132: '100'});
      expect(config.hasMachineLimits, isFalse);
    });

    test('returns false when partially complete', () {
      final config = configWith({
        110: '5000', 112: '2000', // missing $111
        130: '300', 131: '300', 132: '100',
      });
      expect(config.hasMachineLimits, isFalse);
    });

    test('returns false when empty', () {
      final config = configWith({});
      expect(config.hasMachineLimits, isFalse);
    });
  });
}
