import 'package:gcode_core/gcode_core.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

/// @spec §spec:pre-run-validation — a character no line may carry, outside
/// comments, is a finding no override lifts
void main() {
  test('cites a character outside ASCII in code at its file line and '
      'column', () {
    final finding = refusedCharacterFindings(
      '(Ø6 mm endmill)\nG0 X1\nG1 X2° F100 (25°)\n',
    ).single;

    expect(finding.lineIndex, 2);
    expect(finding.column, 5);
    expect(finding.commandText, 'G1 X2° F100');
    expect(finding.severity, ValidationSeverity.blocking);
    expect(finding.stage, ValidationStage.characters);
    expect(finding.overridable, isFalse);
    expect(finding.description, contains('line 3, column 6'));
  });

  test('reports each real-time and control character in code, and none in '
      'a comment', () {
    // The controller drops a tab between words without acting on it, so
    // it is not reported.
    for (final character in ['?', '!', '~', '\x18', '\x05', '\x7F', '\r']) {
      final findings = refusedCharacterFindings(
        '(why? Warning! ~)\nG0\tX1 ; check! ~\nG1 X2$character Y1\n',
      );

      expect(findings, hasLength(1), reason: character.codeUnits.toString());
      expect(findings.single.lineIndex, 2);
      expect(findings.single.column, 5);
    }
  });

  test('names a control character by its code point, and any other by '
      'itself and its code point', () {
    // The C0 controls, DEL, and the C1 controls through U+009F print as
    // nothing, so only the code point identifies them.
    const described = {
      '\x05': 'U+0005',
      '\x7F': 'U+007F',
      '\u0085': 'U+0085',
      '\u009F': 'U+009F',
      '\u00A0': '"\u00A0" (U+00A0)',
      '°': '"°" (U+00B0)',
    };
    for (final MapEntry(key: character, value: shown) in described.entries) {
      final finding = refusedCharacterFindings('G1 X2$character Y1\n').single;

      expect(
        finding.description,
        'Character $shown at line 1, column 6 '
        "can't be sent to the controller. Remove it, or move it into a "
        'comment.',
        reason: character.codeUnits.toString(),
      );
    }
  });

  test('counts the column in characters, as an editor does', () {
    // 😀 is two UTF-16 code units and one character.
    final finding = refusedCharacterFindings('G1 X1 (😀) Y2°\n').single;

    expect(finding.column, 12);
  });

  test('ignores the carriage return of a CRLF line ending', () {
    expect(refusedCharacterFindings('G0 X1\r\nG1 X2\r\n'), isEmpty);
  });

  /// @spec §spec:program-execution — the preview and the sender read the
  /// same code, so findings and the execution cursor cite the same lines
  test('the parser and the sender agree on the file line of every '
      'motion', () {
    const program =
        '(header)\n'
        '(rough) G0 Z-3\n'
        '; note\n'
        'G1 X1 F100 (feed) Y1\n'
        '(open G0 X9\n'
        '/G1 X2\n'
        '%\n'
        'G1 X3\n';
    final lines = program.split('\n');
    final parsed = GCodeParser().parseString(program);
    final injection = NWordInjector.injectFileLineNumbers(lines);
    final sent = motionIndexByCommand(
      parsed,
      injection.commandIndexToFileLineIndex,
    );
    final byFile = motionIndexByFileLine(parsed, lines.length);

    final parsedLines = [
      for (final command in parsed.motionCommands) command.lineNumber - 1,
    ];
    expect(parsedLines, [1, 3, 5, 7]);
    expect(sent.totalMotionCommands, parsedLines.length);
    expect(byFile.totalMotionCommands, parsedLines.length);
    for (final (index, line) in parsedLines.indexed) {
      expect(sent.byFileLine[line], index, reason: 'line $line');
      expect(byFile.byFileLine[line], index, reason: 'line $line');
    }
  });
}
