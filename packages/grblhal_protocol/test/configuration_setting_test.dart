import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:test/test.dart';

void main() {
  /// @spec §spec:protocol — ConfigurationSetting parses grblHAL $N=V settings
  group('ConfigurationSetting Value Object', () {
    group('Construction', () {
      test('should create setting with required fields', () {
        final setting = ConfigurationSetting.create(
          index: 100,
          rawValue: '250.000',
        );

        expect(setting.index, equals(100));
        expect(setting.rawValue, equals('250.000'));
        expect(setting.description, isNull);
      });

      test('should create setting with description', () {
        final setting = ConfigurationSetting.create(
          index: 100,
          rawValue: '250.000',
          description: 'X steps/mm',
        );

        expect(setting.description, equals('X steps/mm'));
      });
    });

    group('Equality', () {
      test('should be equal when all properties match', () {
        final setting1 = ConfigurationSetting.create(
          index: 100,
          rawValue: '250.000',
          description: 'X steps/mm',
        );

        final setting2 = ConfigurationSetting.create(
          index: 100,
          rawValue: '250.000',
          description: 'X steps/mm',
        );

        expect(setting1, equals(setting2));
        expect(setting1.hashCode, equals(setting2.hashCode));
      });

      test('should not be equal when properties differ', () {
        final setting1 = ConfigurationSetting.create(
          index: 100,
          rawValue: '250.000',
        );

        final setting2 = ConfigurationSetting.create(
          index: 101,
          rawValue: '250.000',
        );

        expect(setting1, isNot(equals(setting2)));
      });
    });

    group('copyWith', () {
      test('should create copy with updated properties', () {
        final original = ConfigurationSetting.create(
          index: 100,
          rawValue: '250.000',
          description: 'X steps/mm',
        );

        final updated = original.copyWith(rawValue: '300.000');

        expect(updated.index, equals(original.index));
        expect(updated.rawValue, equals('300.000'));
        expect(updated.description, equals(original.description));
      });

      test('should preserve original properties when not specified', () {
        final original = ConfigurationSetting.create(
          index: 100,
          rawValue: '250.000',
          description: 'X steps/mm',
        );

        final updated = original.copyWith(rawValue: '300.000');

        expect(updated.index, equals(original.index));
        expect(updated.description, equals(original.description));
        expect(updated.rawValue, equals('300.000'));
      });
    });

    group('Value Parsing', () {
      test('should parse numeric values correctly', () {
        final intSetting = ConfigurationSetting.create(
          index: 100,
          rawValue: '250',
        );

        final floatSetting = ConfigurationSetting.create(
          index: 101,
          rawValue: '250.500',
        );

        final negativeSetting = ConfigurationSetting.create(
          index: 102,
          rawValue: '-100.25',
        );

        expect(intSetting.numericValue, equals(250.0));
        expect(floatSetting.numericValue, equals(250.5));
        expect(negativeSetting.numericValue, equals(-100.25));
      });

      test('should return null for non-numeric values', () {
        final textSetting = ConfigurationSetting.create(
          index: 100,
          rawValue: 'not_a_number',
        );

        final emptySetting = ConfigurationSetting.create(
          index: 101,
          rawValue: '',
        );

        expect(textSetting.numericValue, isNull);
        expect(emptySetting.numericValue, isNull);
      });

      test('should parse boolean values correctly', () {
        final trueSetting1 = ConfigurationSetting.create(
          index: 20,
          rawValue: '1',
        );

        final trueSetting2 = ConfigurationSetting.create(
          index: 21,
          rawValue: 'true',
        );

        final trueSetting3 = ConfigurationSetting.create(
          index: 22,
          rawValue: 'TRUE',
        );

        final falseSetting1 = ConfigurationSetting.create(
          index: 23,
          rawValue: '0',
        );

        final falseSetting2 = ConfigurationSetting.create(
          index: 24,
          rawValue: 'false',
        );

        final falseSetting3 = ConfigurationSetting.create(
          index: 25,
          rawValue: 'FALSE',
        );

        expect(trueSetting1.booleanValue, isTrue);
        expect(trueSetting2.booleanValue, isTrue);
        expect(trueSetting3.booleanValue, isTrue);
        expect(falseSetting1.booleanValue, isFalse);
        expect(falseSetting2.booleanValue, isFalse);
        expect(falseSetting3.booleanValue, isFalse);
      });

      test('should return null for non-boolean values', () {
        final textSetting = ConfigurationSetting.create(
          index: 100,
          rawValue: 'maybe',
        );

        final numericSetting = ConfigurationSetting.create(
          index: 101,
          rawValue: '2',
        );

        expect(textSetting.booleanValue, isNull);
        expect(numericSetting.booleanValue, isNull);
      });

      test('should get string value with trimming', () {
        final setting = ConfigurationSetting.create(
          index: 100,
          rawValue: '  test value  ',
        );

        expect(setting.stringValue, equals('test value'));
      });
    });

    group('Validation', () {
      test('should validate setting number is positive', () {
        expect(
          () => ConfigurationSetting.create(index: -1, rawValue: '250.000'),
          throwsArgumentError,
        );
      });

      test('should accept valid positive setting numbers', () {
        expect(
          () => ConfigurationSetting.create(index: 0, rawValue: '250.000'),
          returnsNormally,
        );

        expect(
          () => ConfigurationSetting.create(index: 999, rawValue: '250.000'),
          returnsNormally,
        );
      });

      test('should allow empty raw value', () {
        expect(
          () => ConfigurationSetting.create(index: 100, rawValue: ''),
          returnsNormally,
        );
      });
    });

    group('Business Logic', () {
      test('should identify critical settings', () {
        final stepsSetting = ConfigurationSetting.create(
          index: 100,
          rawValue: '250.0',
        );

        final maxRateSetting = ConfigurationSetting.create(
          index: 110,
          rawValue: '5000.0',
        );

        final accelerationSetting = ConfigurationSetting.create(
          index: 120,
          rawValue: '500.0',
        );

        final miscSetting = ConfigurationSetting.create(
          index: 999,
          rawValue: 'test',
        );

        expect(stepsSetting.isCritical, isTrue);
        expect(maxRateSetting.isCritical, isTrue);
        expect(accelerationSetting.isCritical, isTrue);
        expect(miscSetting.isCritical, isFalse);
      });

      test('should identify axis-specific settings', () {
        final xStepsSetting = ConfigurationSetting.create(
          index: 100,
          rawValue: '250.0',
        );

        final yStepsSetting = ConfigurationSetting.create(
          index: 101,
          rawValue: '250.0',
        );

        final generalSetting = ConfigurationSetting.create(
          index: 10,
          rawValue: '1',
        );

        expect(xStepsSetting.axis, equals('X'));
        expect(yStepsSetting.axis, equals('Y'));
        expect(generalSetting.axis, isNull);
      });

      test('should identify setting category', () {
        final stepsSetting = ConfigurationSetting.create(
          index: 100,
          rawValue: '250.0',
        );

        final maxRateSetting = ConfigurationSetting.create(
          index: 110,
          rawValue: '5000.0',
        );

        final accelerationSetting = ConfigurationSetting.create(
          index: 120,
          rawValue: '500.0',
        );

        final travelSetting = ConfigurationSetting.create(
          index: 130,
          rawValue: '200.0',
        );

        final generalSetting = ConfigurationSetting.create(
          index: 10,
          rawValue: '1',
        );

        expect(stepsSetting.category, equals(SettingCategory.steps));
        expect(maxRateSetting.category, equals(SettingCategory.maxRate));
        expect(
          accelerationSetting.category,
          equals(SettingCategory.acceleration),
        );
        expect(travelSetting.category, equals(SettingCategory.maxTravel));
        expect(generalSetting.category, equals(SettingCategory.general));
      });
    });

    group('toString', () {
      test('should provide meaningful string representation', () {
        final setting = ConfigurationSetting.create(
          index: 100,
          rawValue: '250.000',
          description: 'X steps/mm',
        );

        final result = setting.toString();
        expect(result, contains('\$100'));
        expect(result, contains('250.000'));
        expect(result, contains('X steps/mm'));
      });

      test('should handle setting without description', () {
        final setting = ConfigurationSetting.create(
          index: 100,
          rawValue: '250.000',
        );

        final result = setting.toString();
        expect(result, contains('\$100'));
        expect(result, contains('250.000'));
        expect(result, isNot(contains('(')));
      });
    });
  });
}
