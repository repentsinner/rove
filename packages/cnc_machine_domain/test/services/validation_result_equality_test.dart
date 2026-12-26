import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

void main() {
  test('check-mode line results differ by line, verdict and code', () {
    const result = CheckModeLineResult(lineIndex: 1, ok: false, errorCode: 20);

    expect(
      result,
      const CheckModeLineResult(lineIndex: 1, ok: false, errorCode: 20),
    );
    expect(
      result,
      isNot(const CheckModeLineResult(lineIndex: 2, ok: false, errorCode: 20)),
    );
    expect(result, isNot(const CheckModeLineResult(lineIndex: 1, ok: true)));
    expect(
      result,
      isNot(const CheckModeLineResult(lineIndex: 1, ok: false, errorCode: 9)),
    );
  });

  test('interpreter results differ by verdict, text and line', () {
    const result = InterpreterValidationResult(
      ok: false,
      errorText: 'Unknown word',
      lineText: 'G1 Q5',
      lineNumber: 3,
    );

    expect(
      result,
      const InterpreterValidationResult(
        ok: false,
        errorText: 'Unknown word',
        lineText: 'G1 Q5',
        lineNumber: 3,
      ),
    );
    expect(result, isNot(InterpreterValidationResult.valid));
    expect(
      result,
      isNot(
        const InterpreterValidationResult(
          ok: false,
          errorText: 'Unknown word',
          lineText: 'G1 Q5',
          lineNumber: 4,
        ),
      ),
    );
  });
}
