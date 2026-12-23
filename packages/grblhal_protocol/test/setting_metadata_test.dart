import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('SettingMetadata.parseFromExtendedLine', () {
    test('parses valid setting line', () {
      final meta = SettingMetadata.parseFromExtendedLine(
        '[SETTING:0|1|Step pulse time|microseconds|5|#0|2.0|25.0|0]',
      );

      expect(meta, isNotNull);
      expect(meta!.settingId, equals(0));
      expect(meta.groupId, equals(1));
      expect(meta.name, equals('Step pulse time'));
      expect(meta.unit, equals('microseconds'));
      expect(meta.dataType, equals(SettingDataType.integer));
      expect(meta.format, equals('#0'));
      expect(meta.minValue, equals(2.0));
      expect(meta.maxValue, equals(25.0));
      expect(meta.allowsNegative, isFalse);
    });

    test('returns null for empty string', () {
      expect(SettingMetadata.parseFromExtendedLine(''), isNull);
    });

    test('returns null for malformed line', () {
      expect(SettingMetadata.parseFromExtendedLine('not a valid line'), isNull);
    });

    test('does not throw on malformed input', () {
      // Regression guard: parser must be total (return null, never throw).
      final malformedInputs = [
        '',
        '   ',
        'garbage',
        '[SETTING:]',
        '[SETTING:abc|rest]',
        '[SETTING:-1|data]',
        'SETTING:0|1|name|unit|5|#0|0|100|0',
        '[SETTING:0|1|name|unit|5|#0|0|100|0',
        'SETTING:0|1|name|unit|5|#0|0|100|0]',
        '[SETTING:99999999999999999999|1|name|unit|5|#0|0|100|0]',
      ];

      for (final input in malformedInputs) {
        expect(
          () => SettingMetadata.parseFromExtendedLine(input),
          returnsNormally,
          reason: 'Input: $input',
        );
      }
    });
  });

  group('SettingGroup.parseFromGroupLine', () {
    test('parses valid group line', () {
      final group = SettingGroup.parseFromGroupLine(
        '[SETTINGGROUP:1|0|General]',
      );

      expect(group, isNotNull);
      expect(group!.id, equals(1));
      expect(group.parentId, equals(0));
      expect(group.name, equals('General'));
    });

    test('returns null for empty string', () {
      expect(SettingGroup.parseFromGroupLine(''), isNull);
    });

    test('returns null for malformed line', () {
      expect(SettingGroup.parseFromGroupLine('not a valid line'), isNull);
    });

    test('does not throw on malformed input', () {
      // Regression guard: parser must be total (return null, never throw).
      final malformedInputs = [
        '',
        '   ',
        'garbage',
        '[SETTINGGROUP:]',
        '[SETTINGGROUP:abc|0|name]',
        '[SETTINGGROUP:1|abc|name]',
        '[SETTINGGROUP:-1|0|name]',
        '[SETTINGGROUP:1|-1|name]',
        'SETTINGGROUP:1|0|name',
        '[SETTINGGROUP:1|0|name',
        'SETTINGGROUP:1|0|name]',
        '[SETTINGGROUP:99999999999999999999|0|name]',
        '[SETTINGGROUP:1|99999999999999999999|name]',
      ];

      for (final input in malformedInputs) {
        expect(
          () => SettingGroup.parseFromGroupLine(input),
          returnsNormally,
          reason: 'Input: $input',
        );
      }
    });
  });
}
