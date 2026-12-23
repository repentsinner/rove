import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:test/test.dart';

void main() {
  /// @spec 8.3 -- GrblAlarm value object for alarm code and description
  group('GrblAlarm', () {
    test('should create instance with required parameters', () {
      const alarm = GrblAlarm(
        code: 1,
        description: 'Hard limit has been triggered',
      );

      expect(alarm.code, equals(1));
      expect(alarm.description, equals('Hard limit has been triggered'));
      expect(alarm.rawMessage, isNull);
    });

    test('should create instance with optional raw message', () {
      const alarm = GrblAlarm(
        code: 2,
        description: 'Soft limit exceeded',
        rawMessage: '[ALARMCODE:2||Soft limit exceeded]',
      );

      expect(alarm.code, equals(2));
      expect(alarm.description, equals('Soft limit exceeded'));
      expect(alarm.rawMessage, equals('[ALARMCODE:2||Soft limit exceeded]'));
    });

    test('should support equality comparison', () {
      const alarm1 = GrblAlarm(
        code: 1,
        description: 'Hard limit has been triggered',
      );

      const alarm2 = GrblAlarm(
        code: 1,
        description: 'Hard limit has been triggered',
      );

      const alarm3 = GrblAlarm(code: 2, description: 'Different alarm');

      expect(alarm1, equals(alarm2));
      expect(alarm1, isNot(equals(alarm3)));
    });

    test('should support equality with raw message', () {
      const alarm1 = GrblAlarm(
        code: 1,
        description: 'Hard limit has been triggered',
        rawMessage: 'ALARM:1',
      );

      const alarm2 = GrblAlarm(
        code: 1,
        description: 'Hard limit has been triggered',
        rawMessage: 'ALARM:1',
      );

      const alarm3 = GrblAlarm(
        code: 1,
        description: 'Hard limit has been triggered',
        rawMessage: '[ALARMCODE:1||Hard limit has been triggered]',
      );

      expect(alarm1, equals(alarm2));
      expect(alarm1, isNot(equals(alarm3))); // Different raw messages
    });

    test('copyWith should create new instance with updated values', () {
      const original = GrblAlarm(
        code: 1,
        description: 'Original description',
        rawMessage: 'ALARM:1',
      );

      final updated = original.copyWith(description: 'Updated description');

      expect(updated.code, equals(1)); // Unchanged
      expect(updated.description, equals('Updated description')); // Changed
      expect(updated.rawMessage, equals('ALARM:1')); // Unchanged
      expect(updated, isNot(equals(original))); // Different instances
    });

    test('copyWith should handle all parameters', () {
      const original = GrblAlarm(code: 1, description: 'Original description');

      final updated = original.copyWith(
        code: 2,
        description: 'Updated description',
        rawMessage: '[ALARMCODE:2||Updated description]',
      );

      expect(updated.code, equals(2));
      expect(updated.description, equals('Updated description'));
      expect(updated.rawMessage, equals('[ALARMCODE:2||Updated description]'));
    });

    test('toString should provide readable representation', () {
      const alarm = GrblAlarm(
        code: 1,
        description: 'Hard limit has been triggered',
      );

      expect(
        alarm.toString(),
        equals(
          'GrblAlarm(code: 1, description: "Hard limit has been triggered")',
        ),
      );
    });

    test('toLogString should provide concise logging format', () {
      const alarm = GrblAlarm(
        code: 1,
        description: 'Hard limit has been triggered',
      );

      expect(
        alarm.toLogString(),
        equals('Alarm 1: Hard limit has been triggered'),
      );
    });

    group('factory constructors', () {
      test('fromSimpleFormat should create alarm with raw message', () {
        final alarm = GrblAlarm.fromSimpleFormat(
          'ALARM:1',
          1,
          'Hard limit has been triggered',
        );

        expect(alarm.code, equals(1));
        expect(alarm.description, equals('Hard limit has been triggered'));
        expect(alarm.rawMessage, equals('ALARM:1'));
      });

      test('fromGrblHalFormat should create alarm with raw message', () {
        final alarm = GrblAlarm.fromGrblHalFormat(
          '[ALARMCODE:1||Hard limit has been triggered]',
          1,
          'Hard limit has been triggered',
        );

        expect(alarm.code, equals(1));
        expect(alarm.description, equals('Hard limit has been triggered'));
        expect(
          alarm.rawMessage,
          equals('[ALARMCODE:1||Hard limit has been triggered]'),
        );
      });
    });
  });
}
