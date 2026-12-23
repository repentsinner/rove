import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

/// @spec §spec:toolchain — ValidationReport value objects for pre-run validation
void main() {
  group('ValidationSeverity', () {
    test('has 3 values', () {
      expect(ValidationSeverity.values, hasLength(3));
    });

    test('contains blocking, warning, info', () {
      expect(
        ValidationSeverity.values,
        containsAll([
          ValidationSeverity.blocking,
          ValidationSeverity.warning,
          ValidationSeverity.info,
        ]),
      );
    });
  });

  group('ValidationStage', () {
    test('has 4 values', () {
      expect(ValidationStage.values, hasLength(4));
    });

    test('contains envelope, parser, interpreter, and characters', () {
      expect(
        ValidationStage.values,
        containsAll([
          ValidationStage.envelope,
          ValidationStage.parser,
          ValidationStage.interpreter,
          ValidationStage.characters,
        ]),
      );
    });
  });

  group('override', () {
    ValidationError blocking({bool overridable = true}) => ValidationError(
      lineIndex: 0,
      commandText: 'G1 X1',
      errorCode: -1,
      severity: ValidationSeverity.blocking,
      stage: ValidationStage.envelope,
      overridable: overridable,
    );

    test('lifts a report whose blocking errors are all overridable', () {
      final report = ValidationReport(errors: [blocking()]);

      expect(report.canOverride, isTrue);
      expect(report.hasUnoverridableErrors, isFalse);
    });

    test('cannot lift a report with one error no override lifts', () {
      final report = ValidationReport(
        errors: [blocking(), blocking(overridable: false)],
      );

      expect(report.canOverride, isFalse);
      expect(report.hasUnoverridableErrors, isTrue);
    });

    test('has nothing to lift in a report without blocking errors', () {
      expect(ValidationReport.empty.canOverride, isFalse);
    });
  });

  group('ValidationError', () {
    test('constructs with required fields', () {
      const error = ValidationError(
        lineIndex: 5,
        commandText: 'G1 X10',
        errorCode: 22,
        severity: .blocking,
        stage: .parser,
      );
      expect(error.lineIndex, equals(5));
      expect(error.commandText, equals('G1 X10'));
      expect(error.errorCode, equals(22));
      expect(error.severity, equals(ValidationSeverity.blocking));
      expect(error.stage, equals(ValidationStage.parser));
      expect(error.description, isNull);
    });

    test('constructs with optional description', () {
      const error = ValidationError(
        lineIndex: 0,
        commandText: 'G2 X5 Y5',
        errorCode: 33,
        severity: .blocking,
        stage: .parser,
        description: 'Invalid arc: missing I, J, K',
      );
      expect(error.description, equals('Invalid arc: missing I, J, K'));
    });

    test('withDescription returns copy with description', () {
      const original = ValidationError(
        lineIndex: 3,
        commandText: 'G1 X10',
        errorCode: 22,
        severity: .blocking,
        stage: .parser,
      );
      final withDesc = original.withDescription('Undefined feed rate');

      expect(withDesc.lineIndex, equals(3));
      expect(withDesc.commandText, equals('G1 X10'));
      expect(withDesc.errorCode, equals(22));
      expect(withDesc.severity, equals(ValidationSeverity.blocking));
      expect(withDesc.stage, equals(ValidationStage.parser));
      expect(withDesc.description, equals('Undefined feed rate'));
      // Original unchanged.
      expect(original.description, isNull);
    });

    test('equality holds for identical fields', () {
      const a = ValidationError(
        lineIndex: 1,
        commandText: 'G0 X0',
        errorCode: 20,
        severity: .warning,
        stage: .parser,
      );
      const b = ValidationError(
        lineIndex: 1,
        commandText: 'G0 X0',
        errorCode: 20,
        severity: .warning,
        stage: .parser,
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
    });

    test('inequality when fields differ', () {
      const a = ValidationError(
        lineIndex: 1,
        commandText: 'G0 X0',
        errorCode: 20,
        severity: .warning,
        stage: .parser,
      );
      const b = ValidationError(
        lineIndex: 2,
        commandText: 'G0 X0',
        errorCode: 20,
        severity: .warning,
        stage: .parser,
      );
      expect(a, isNot(equals(b)));
    });

    test('toString includes key fields', () {
      const error = ValidationError(
        lineIndex: 7,
        commandText: 'G1 X10',
        errorCode: 22,
        severity: .blocking,
        stage: .parser,
      );
      final str = error.toString();
      expect(str, contains('line: 7'));
      expect(str, contains('error: 22'));
      expect(str, contains('blocking'));
      expect(str, contains('parser'));
    });

    test('toString includes description when present', () {
      const error = ValidationError(
        lineIndex: 0,
        commandText: 'G1',
        errorCode: 22,
        severity: .blocking,
        stage: .parser,
        description: 'Feed rate undefined',
      );
      expect(error.toString(), contains('desc: Feed rate undefined'));
    });
  });

  group('ValidationReport', () {
    const blockingError = ValidationError(
      lineIndex: 0,
      commandText: 'G1 X10',
      errorCode: 22,
      severity: .blocking,
      stage: .parser,
    );
    const warningError = ValidationError(
      lineIndex: 1,
      commandText: 'M100',
      errorCode: 20,
      severity: .warning,
      stage: .parser,
    );
    const infoError = ValidationError(
      lineIndex: 2,
      commandText: 'G0 X0',
      errorCode: 1,
      severity: .info,
      stage: .envelope,
    );

    test('empty has no errors', () {
      expect(ValidationReport.empty.errors, isEmpty);
      expect(ValidationReport.empty.hasErrors, isFalse);
      expect(ValidationReport.empty.hasBlockingErrors, isFalse);
    });

    test('hasBlockingErrors returns true when blocking errors present', () {
      final report = ValidationReport(errors: [blockingError, infoError]);
      expect(report.hasBlockingErrors, isTrue);
    });

    test('hasBlockingErrors returns false with only warnings and info', () {
      final report = ValidationReport(errors: [warningError, infoError]);
      expect(report.hasBlockingErrors, isFalse);
    });

    test('blockingErrors filters correctly', () {
      final report = ValidationReport(
        errors: [blockingError, warningError, infoError],
      );
      expect(report.blockingErrors, equals([blockingError]));
    });

    test('warnings filters correctly', () {
      final report = ValidationReport(
        errors: [blockingError, warningError, infoError],
      );
      expect(report.warnings, equals([warningError]));
    });

    test('infoFindings filters correctly', () {
      final report = ValidationReport(
        errors: [blockingError, warningError, infoError],
      );
      expect(report.infoFindings, equals([infoError]));
    });

    test('merge combines two reports', () {
      final reportA = ValidationReport(errors: [blockingError]);
      final reportB = ValidationReport(errors: [warningError, infoError]);
      final merged = reportA.merge(reportB);

      expect(merged.errors, hasLength(3));
      expect(merged.errors, contains(blockingError));
      expect(merged.errors, contains(warningError));
      expect(merged.errors, contains(infoError));
    });

    test('equality holds for identical reports', () {
      final a = ValidationReport(errors: [blockingError, warningError]);
      final b = ValidationReport(errors: [blockingError, warningError]);
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
    });

    test('inequality when errors differ', () {
      final a = ValidationReport(errors: [blockingError]);
      final b = ValidationReport(errors: [warningError]);
      expect(a, isNot(equals(b)));
    });

    test('toString includes error count and blocking count', () {
      final report = ValidationReport(
        errors: [blockingError, warningError, infoError],
      );
      final str = report.toString();
      expect(str, contains('3 error(s)'));
      expect(str, contains('1 blocking'));
    });
  });

  group('enrichWithMetadata', () {
    test('applies descriptions from metadata map', () {
      const error = ValidationError(
        lineIndex: 0,
        commandText: 'G1 X10',
        errorCode: 22,
        severity: .blocking,
        stage: .parser,
      );
      final report = ValidationReport(errors: [error]);
      final enriched = report.enrichWithMetadata({22: 'Undefined feed rate'});

      expect(enriched.errors.first.description, equals('Undefined feed rate'));
    });

    test('leaves unmatched errors without description', () {
      const error = ValidationError(
        lineIndex: 0,
        commandText: 'G0 X0',
        errorCode: 99,
        severity: .info,
        stage: .parser,
      );
      final report = ValidationReport(errors: [error]);
      final enriched = report.enrichWithMetadata({22: 'Feed rate'});

      expect(enriched.errors.first.description, isNull);
    });

    test('handles mixed matched and unmatched errors', () {
      const matched = ValidationError(
        lineIndex: 0,
        commandText: 'G1 X10',
        errorCode: 22,
        severity: .blocking,
        stage: .parser,
      );
      const unmatched = ValidationError(
        lineIndex: 1,
        commandText: 'G0 X0',
        errorCode: 99,
        severity: .info,
        stage: .parser,
      );
      final report = ValidationReport(errors: [matched, unmatched]);
      final enriched = report.enrichWithMetadata({22: 'Undefined feed rate'});

      expect(enriched.errors[0].description, equals('Undefined feed rate'));
      expect(enriched.errors[1].description, isNull);
    });
  });
}
