import 'package:rove_backend_grblhal/src/grblhal_code_table_lines.dart';
import 'package:test/test.dart';

/// @spec §spec:residual-grblhal-leakage — grblHAL's code-table line format
/// is parsed in its backend, and the caller supplies the time.
void main() {
  final now = DateTime(2026, 1, 2, 3, 4, 5);

  group('parseGrblAlarmCodeLine', () {
    test('should parse valid alarm line', () {
      final alarm = parseGrblAlarmCodeLine(
        '[ALARMCODE:1||Hard limit triggered]',
        now: now,
      );

      expect(alarm, isNotNull);
      expect(alarm!.code, equals(1));
      expect(alarm.description, equals('Hard limit triggered'));
      expect(alarm.isActive, isTrue);
      expect(alarm.name, isNull);
      expect(alarm.groupId, isNull);
    });

    test('should return null for empty string', () {
      expect(parseGrblAlarmCodeLine('', now: now), isNull);
    });

    test('should return null for whitespace-only string', () {
      expect(parseGrblAlarmCodeLine('   ', now: now), isNull);
    });

    test('should return null for malformed line', () {
      expect(parseGrblAlarmCodeLine('not a valid line', now: now), isNull);
    });

    test('should return null for missing code', () {
      expect(
        parseGrblAlarmCodeLine('[ALARMCODE:||description]', now: now),
        isNull,
      );
    });

    test('should return null for ERRORCODE prefix', () {
      expect(
        parseGrblAlarmCodeLine('[ERRORCODE:1||some error]', now: now),
        isNull,
      );
    });

    test('should parse alarm with multi-word description', () {
      final alarm = parseGrblAlarmCodeLine(
        '[ALARMCODE:10||Emergency stop activated by user]',
        now: now,
      );

      expect(alarm, isNotNull);
      expect(alarm!.code, equals(10));
      expect(alarm.description, equals('Emergency stop activated by user'));
    });

    test('should parse alarm with high code number', () {
      final alarm = parseGrblAlarmCodeLine(
        '[ALARMCODE:255||Unknown alarm]',
        now: now,
      );

      expect(alarm, isNotNull);
      expect(alarm!.code, equals(255));
    });

    test('does not throw on malformed input', () {
      // Regression guard: parser must be total (return null, never throw).
      final malformedInputs = [
        '',
        '   ',
        'garbage',
        '[ALARMCODE:]',
        '[ALARMCODE:||]',
        '[ALARMCODE:abc||desc]',
        '[ALARMCODE:1|desc]',
        '[ALARMCODE:1||]',
        '[ALARMCODE:-1||desc]',
        'ALARMCODE:1||desc',
        '[ALARMCODE:1||desc',
        'ALARMCODE:1||desc]',
        '[ALARMCODE:99999999999999999999||overflow]',
      ];

      for (final input in malformedInputs) {
        expect(
          () => parseGrblAlarmCodeLine(input, now: now),
          returnsNormally,
          reason: 'Input: $input',
        );
      }
    });
  });

  group('parseGrblErrorCodeLine', () {
    test('should parse valid error line', () {
      final error = parseGrblErrorCodeLine(
        '[ERRORCODE:1||Expected command letter]',
        now: now,
      );

      expect(error, isNotNull);
      expect(error!.code, equals(1));
      expect(error.description, equals('Expected command letter'));
      expect(error.isResolved, isFalse);
      expect(error.name, isNull);
      expect(error.groupId, isNull);
    });

    test('should return null for empty string', () {
      expect(parseGrblErrorCodeLine('', now: now), isNull);
    });

    test('should return null for whitespace-only string', () {
      expect(parseGrblErrorCodeLine('   ', now: now), isNull);
    });

    test('should return null for malformed line', () {
      expect(parseGrblErrorCodeLine('not a valid line', now: now), isNull);
    });

    test('should return null for missing code', () {
      expect(
        parseGrblErrorCodeLine('[ERRORCODE:||description]', now: now),
        isNull,
      );
    });

    test('should return null for ALARMCODE prefix', () {
      expect(
        parseGrblErrorCodeLine('[ALARMCODE:1||some alarm]', now: now),
        isNull,
      );
    });

    test('should parse error with multi-word description', () {
      final error = parseGrblErrorCodeLine(
        '[ERRORCODE:20||Unsupported or invalid G-code command]',
        now: now,
      );

      expect(error, isNotNull);
      expect(error!.code, equals(20));
      expect(
        error.description,
        equals('Unsupported or invalid G-code command'),
      );
    });

    test('should parse error with high code number', () {
      final error = parseGrblErrorCodeLine(
        '[ERRORCODE:255||Unknown error]',
        now: now,
      );

      expect(error, isNotNull);
      expect(error!.code, equals(255));
    });

    test('does not throw on malformed input', () {
      // Regression guard: parser must be total (return null, never throw).
      final malformedInputs = [
        '',
        '   ',
        'garbage',
        '[ERRORCODE:]',
        '[ERRORCODE:||]',
        '[ERRORCODE:abc||desc]',
        '[ERRORCODE:1|desc]',
        '[ERRORCODE:1||]',
        '[ERRORCODE:-1||desc]',
        'ERRORCODE:1||desc',
        '[ERRORCODE:1||desc',
        'ERRORCODE:1||desc]',
        '[ERRORCODE:99999999999999999999||overflow]',
      ];

      for (final input in malformedInputs) {
        expect(
          () => parseGrblErrorCodeLine(input, now: now),
          returnsNormally,
          reason: 'Input: $input',
        );
      }
    });
  });

  test('stamps the entry with the time it is given', () {
    final alarm = parseGrblAlarmCodeLine('[ALARMCODE:1||Hard limit]', now: now);
    final error = parseGrblErrorCodeLine('[ERRORCODE:1||Bad letter]', now: now);

    expect(alarm!.detectedAt, now);
    expect(error!.detectedAt, now);
  });
}
