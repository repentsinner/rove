import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

void main() {
  /// @spec §spec:alarm-management — MachineError entity for grblHAL error codes
  group('MachineError Entity', () {
    late DateTime testTime;

    setUp(() {
      testTime = DateTime(2025, 1, 1, 12);
    });

    group('Construction', () {
      test('should create error with required fields', () {
        final error = MachineError.create(code: 1, detectedAt: testTime);

        expect(error.code, equals(1));
        expect(error.detectedAt, equals(testTime));
        expect(error.name, isNull);
        expect(error.description, isNull);
        expect(error.groupId, isNull);
        expect(error.isResolved, isFalse);
        expect(error.resolvedAt, isNull);
      });

      test('should create error with all fields', () {
        final error = MachineError.create(
          code: 1,
          name: 'Expected command letter',
          description: 'G-code words consist of a letter and a value',
          groupId: 5,
          detectedAt: testTime,
          isResolved: true,
          resolvedAt: testTime.add(const Duration(seconds: 15)),
        );

        expect(error.code, equals(1));
        expect(error.name, equals('Expected command letter'));
        expect(
          error.description,
          equals('G-code words consist of a letter and a value'),
        );
        expect(error.groupId, equals(5));
        expect(error.isResolved, isTrue);
        expect(
          error.resolvedAt,
          equals(testTime.add(const Duration(seconds: 15))),
        );
      });
    });

    group('Equality', () {
      test('should be equal when all properties match', () {
        final error1 = MachineError.create(
          code: 1,
          name: 'Expected command letter',
          detectedAt: testTime,
        );

        final error2 = MachineError.create(
          code: 1,
          name: 'Expected command letter',
          detectedAt: testTime,
        );

        expect(error1, equals(error2));
        expect(error1.hashCode, equals(error2.hashCode));
      });

      test('should not be equal when properties differ', () {
        final error1 = MachineError.create(code: 1, detectedAt: testTime);

        final error2 = MachineError.create(code: 2, detectedAt: testTime);

        expect(error1, isNot(equals(error2)));
      });
    });

    group('copyWith', () {
      test('should create copy with updated properties', () {
        final original = MachineError.create(
          code: 1,
          name: 'Expected command letter',
          detectedAt: testTime,
        );

        final resolveTime = testTime.add(const Duration(seconds: 15));
        final updated = original.copyWith(
          isResolved: true,
          resolvedAt: resolveTime,
        );

        expect(updated.code, equals(original.code));
        expect(updated.name, equals(original.name));
        expect(updated.detectedAt, equals(original.detectedAt));
        expect(updated.isResolved, isTrue);
        expect(updated.resolvedAt, equals(resolveTime));
      });

      test('should preserve original properties when not specified', () {
        final original = MachineError.create(
          code: 1,
          name: 'Expected command letter',
          description: 'G-code parsing error',
          detectedAt: testTime,
        );

        final updated = original.copyWith(isResolved: true);

        expect(updated.code, equals(original.code));
        expect(updated.name, equals(original.name));
        expect(updated.description, equals(original.description));
        expect(updated.detectedAt, equals(original.detectedAt));
        expect(updated.isResolved, isTrue);
      });
    });

    group('Business Logic', () {
      test('should determine severity based on error code', () {
        final commandError = MachineError.create(code: 1, detectedAt: testTime);
        final numberFormatError = MachineError.create(
          code: 2,
          detectedAt: testTime,
        );
        final invalidStatementError = MachineError.create(
          code: 3,
          detectedAt: testTime,
        );
        final unsupportedCommandError = MachineError.create(
          code: 20,
          detectedAt: testTime,
        );
        final modalGroupError = MachineError.create(
          code: 21,
          detectedAt: testTime,
        );
        final unknownError = MachineError.create(
          code: 99,
          detectedAt: testTime,
        );

        expect(commandError.severity, equals(ErrorSeverity.error));
        expect(numberFormatError.severity, equals(ErrorSeverity.error));
        expect(invalidStatementError.severity, equals(ErrorSeverity.error));
        expect(unsupportedCommandError.severity, equals(ErrorSeverity.warning));
        expect(modalGroupError.severity, equals(ErrorSeverity.warning));
        expect(unknownError.severity, equals(ErrorSeverity.error));
      });

      test('should calculate duration for resolved errors', () {
        final detectedTime = testTime;
        final resolvedTime = testTime.add(
          const Duration(minutes: 1, seconds: 30),
        );

        final error = MachineError.create(
          code: 1,
          detectedAt: detectedTime,
          isResolved: true,
          resolvedAt: resolvedTime,
        );

        expect(error.duration, equals(const Duration(minutes: 1, seconds: 30)));
      });

      test('should return null duration for unresolved errors', () {
        final error = MachineError.create(code: 1, detectedAt: testTime);

        expect(error.duration, isNull);
      });

      test('should provide display name with fallback', () {
        final namedError = MachineError.create(
          code: 1,
          name: 'Expected command letter',
          detectedAt: testTime,
        );

        final unnamedError = MachineError.create(code: 2, detectedAt: testTime);

        expect(namedError.displayName, equals('Expected command letter'));
        expect(unnamedError.displayName, equals('Error 2'));
      });

      test('should provide display description with fallback', () {
        final describedError = MachineError.create(
          code: 1,
          name: 'Expected command letter',
          description: 'G-code words consist of a letter and a value',
          detectedAt: testTime,
        );

        final undescribedError = MachineError.create(
          code: 2,
          detectedAt: testTime,
        );

        expect(
          describedError.displayDescription,
          equals('G-code words consist of a letter and a value'),
        );
        expect(
          undescribedError.displayDescription,
          equals('Error code 2 occurred'),
        );
      });

      test('should identify critical errors', () {
        final commandError = MachineError.create(code: 1, detectedAt: testTime);
        final numberFormatError = MachineError.create(
          code: 2,
          detectedAt: testTime,
        );
        final warningError = MachineError.create(
          code: 20,
          detectedAt: testTime,
        );

        expect(commandError.isCritical, isTrue);
        expect(numberFormatError.isCritical, isTrue);
        expect(warningError.isCritical, isFalse);
      });
    });

    group('Validation', () {
      test('should validate error code is non-negative', () {
        expect(
          () => MachineError.create(code: -1, detectedAt: testTime),
          throwsArgumentError,
        );
      });

      test('should accept zero and positive error codes', () {
        expect(
          () => MachineError.create(code: 0, detectedAt: testTime),
          returnsNormally,
        );

        expect(
          () => MachineError.create(code: 99, detectedAt: testTime),
          returnsNormally,
        );
      });

      test('should validate resolved time is after detected time', () {
        expect(
          () => MachineError.create(
            code: 1,
            detectedAt: testTime,
            resolvedAt: testTime.subtract(const Duration(seconds: 1)),
          ),
          throwsArgumentError,
        );
      });

      test('should accept valid resolved time', () {
        expect(
          () => MachineError.create(
            code: 1,
            detectedAt: testTime,
            resolvedAt: testTime.add(const Duration(seconds: 1)),
          ),
          returnsNormally,
        );
      });

      test('should validate resolved errors have resolved time', () {
        expect(
          () => MachineError.create(
            code: 1,
            detectedAt: testTime,
            isResolved: true,
          ),
          throwsArgumentError,
        );
      });
    });

    group('Resolution', () {
      test('should resolve active error', () {
        final activeError = MachineError.create(code: 1, detectedAt: testTime);

        final resolveTime = testTime.add(const Duration(seconds: 15));
        final resolvedError = activeError.resolve(resolveTime);

        expect(resolvedError.isResolved, isTrue);
        expect(resolvedError.resolvedAt, equals(resolveTime));
        expect(resolvedError.code, equals(activeError.code));
        expect(resolvedError.detectedAt, equals(activeError.detectedAt));
      });

      test('should throw when resolving already resolved error', () {
        final resolvedError = MachineError.create(
          code: 1,
          detectedAt: testTime,
          isResolved: true,
          resolvedAt: testTime.add(const Duration(seconds: 10)),
        );

        expect(
          () =>
              resolvedError.resolve(testTime.add(const Duration(seconds: 20))),
          throwsStateError,
        );
      });
    });

    group('toString', () {
      test('should provide meaningful string representation', () {
        final error = MachineError.create(
          code: 1,
          name: 'Expected command letter',
          detectedAt: testTime,
        );

        final result = error.toString();
        expect(result, contains('Error 1'));
        expect(result, contains('Expected command letter'));
        expect(result, contains('active'));
      });

      test('should indicate resolved status', () {
        final error = MachineError.create(
          code: 1,
          name: 'Expected command letter',
          detectedAt: testTime,
          isResolved: true,
          resolvedAt: testTime.add(const Duration(seconds: 15)),
        );

        final result = error.toString();
        expect(result, contains('resolved'));
      });
    });
  });

  group('ErrorSeverity', () {
    test('should have correct display names', () {
      expect(ErrorSeverity.info.displayName, equals('Info'));
      expect(ErrorSeverity.warning.displayName, equals('Warning'));
      expect(ErrorSeverity.error.displayName, equals('Error'));
      expect(ErrorSeverity.critical.displayName, equals('Critical'));
    });

    test('should have correct icons', () {
      expect(ErrorSeverity.info.icon, equals('ℹ️'));
      expect(ErrorSeverity.warning.icon, equals('⚠️'));
      expect(ErrorSeverity.error.icon, equals('❌'));
      expect(ErrorSeverity.critical.icon, equals('🚨'));
    });
  });
}
