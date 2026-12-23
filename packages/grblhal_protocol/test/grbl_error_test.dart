import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:test/test.dart';

void main() {
  /// @spec §spec:alarm-management — GrblError value object for error code and description
  group('GrblError', () {
    test('should create instance with required parameters', () {
      const error = GrblError(
        code: 8,
        description: 'G-code command letter was not found',
      );

      expect(error.code, equals(8));
      expect(error.description, equals('G-code command letter was not found'));
      expect(error.rawMessage, isNull);
    });

    test('should create instance with optional raw message', () {
      const error = GrblError(
        code: 10,
        description: 'G-code value is not within valid range',
        rawMessage: '[ERRORCODE:10||G-code value is not within valid range]',
      );

      expect(error.code, equals(10));
      expect(
        error.description,
        equals('G-code value is not within valid range'),
      );
      expect(
        error.rawMessage,
        equals('[ERRORCODE:10||G-code value is not within valid range]'),
      );
    });

    test('should support equality comparison', () {
      const error1 = GrblError(
        code: 8,
        description: 'G-code command letter was not found',
      );

      const error2 = GrblError(
        code: 8,
        description: 'G-code command letter was not found',
      );

      const error3 = GrblError(code: 9, description: 'Different error');

      expect(error1, equals(error2));
      expect(error1, isNot(equals(error3)));
    });

    test('should support equality with raw message', () {
      const error1 = GrblError(
        code: 8,
        description: 'G-code command letter was not found',
        rawMessage: 'error:8',
      );

      const error2 = GrblError(
        code: 8,
        description: 'G-code command letter was not found',
        rawMessage: 'error:8',
      );

      const error3 = GrblError(
        code: 8,
        description: 'G-code command letter was not found',
        rawMessage: '[ERRORCODE:8||G-code command letter was not found]',
      );

      expect(error1, equals(error2));
      expect(error1, isNot(equals(error3))); // Different raw messages
    });

    test('copyWith should create new instance with updated values', () {
      const original = GrblError(
        code: 8,
        description: 'Original description',
        rawMessage: 'error:8',
      );

      final updated = original.copyWith(description: 'Updated description');

      expect(updated.code, equals(8)); // Unchanged
      expect(updated.description, equals('Updated description')); // Changed
      expect(updated.rawMessage, equals('error:8')); // Unchanged
      expect(updated, isNot(equals(original))); // Different instances
    });

    test('copyWith should handle all parameters', () {
      const original = GrblError(code: 8, description: 'Original description');

      final updated = original.copyWith(
        code: 10,
        description: 'Updated description',
        rawMessage: '[ERRORCODE:10||Updated description]',
      );

      expect(updated.code, equals(10));
      expect(updated.description, equals('Updated description'));
      expect(updated.rawMessage, equals('[ERRORCODE:10||Updated description]'));
    });

    test('toString should provide readable representation', () {
      const error = GrblError(
        code: 8,
        description: 'G-code command letter was not found',
      );

      expect(
        error.toString(),
        equals(
          'GrblError(code: 8, description: "G-code command letter was not found")',
        ),
      );
    });

    test('toLogString should provide concise logging format', () {
      const error = GrblError(
        code: 8,
        description: 'G-code command letter was not found',
      );

      expect(
        error.toLogString(),
        equals('Error 8: G-code command letter was not found'),
      );
    });

    group('factory constructors', () {
      test('fromSimpleFormat should create error with raw message', () {
        final error = GrblError.fromSimpleFormat(
          'error:8',
          8,
          'G-code command letter was not found',
        );

        expect(error.code, equals(8));
        expect(
          error.description,
          equals('G-code command letter was not found'),
        );
        expect(error.rawMessage, equals('error:8'));
      });

      test('fromGrblHalFormat should create error with raw message', () {
        final error = GrblError.fromGrblHalFormat(
          '[ERRORCODE:8||G-code command letter was not found]',
          8,
          'G-code command letter was not found',
        );

        expect(error.code, equals(8));
        expect(
          error.description,
          equals('G-code command letter was not found'),
        );
        expect(
          error.rawMessage,
          equals('[ERRORCODE:8||G-code command letter was not found]'),
        );
      });
    });
  });
}
