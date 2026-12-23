import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  const tokenizer = GCodeTokenizer();

  group('GCodeTokenizer', () {
    test('tokenizes G-command as keyword.control', () {
      final spans = tokenizer.tokenize('G0 X10');
      expect(spans.first, const GCodeToken('G0', 'keyword.control'));
    });

    test('tokenizes M-command as support.function', () {
      final spans = tokenizer.tokenize('M3 S12000');
      expect(spans.first, const GCodeToken('M3', 'support.function'));
    });

    test('tokenizes axis coordinates as variable.parameter', () {
      final spans = tokenizer.tokenize('G1 X10.5 Y-20.3 Z5');
      final axisSpans = spans
          .where((s) => s.scope == 'variable.parameter')
          .toList();
      expect(axisSpans, hasLength(3));
      expect(axisSpans[0].text, 'X10.5');
      expect(axisSpans[1].text, 'Y-20.3');
      expect(axisSpans[2].text, 'Z5');
    });

    test('tokenizes arc params as variable.other', () {
      final spans = tokenizer.tokenize('G2 X10 Y10 I5 J0');
      final arcSpans = spans.where((s) => s.scope == 'variable.other').toList();
      expect(arcSpans, hasLength(2));
      expect(arcSpans[0].text, 'I5');
      expect(arcSpans[1].text, 'J0');
    });

    test('tokenizes feed rate as constant.other', () {
      final spans = tokenizer.tokenize('G1 X10 F500');
      final feedSpans = spans
          .where((s) => s.scope == 'constant.other')
          .toList();
      expect(feedSpans, hasLength(1));
      expect(feedSpans.first.text, 'F500');
    });

    test('tokenizes spindle speed as constant.numeric', () {
      final spans = tokenizer.tokenize('S12000');
      expect(spans.first, const GCodeToken('S12000', 'constant.numeric'));
    });

    test('tokenizes tool number as entity.name.tag', () {
      final spans = tokenizer.tokenize('T2');
      expect(spans.first, const GCodeToken('T2', 'entity.name.tag'));
    });

    test('tokenizes N line number as comment', () {
      final spans = tokenizer.tokenize('N100 G0 X10');
      expect(spans.first, const GCodeToken('N100', 'comment'));
    });

    test('tokenizes semicolon comment as comment', () {
      final spans = tokenizer.tokenize('; this is a comment');
      expect(spans, hasLength(1));
      expect(spans.first, const GCodeToken('; this is a comment', 'comment'));
    });

    test('tokenizes inline semicolon comment', () {
      final spans = tokenizer.tokenize('G0 X10 ; go home');
      final commentSpans = spans.where((s) => s.scope == 'comment').toList();
      expect(commentSpans, hasLength(1));
      expect(commentSpans.first.text, '; go home');
    });

    test('tokenizes parenthetical comment', () {
      final spans = tokenizer.tokenize('G0 (rapid move) X10');
      final commentSpans = spans.where((s) => s.scope == 'comment').toList();
      expect(commentSpans, hasLength(1));
      expect(commentSpans.first.text, '(rapid move)');
    });

    test('tokenizes program marker as meta.preprocessor', () {
      final spans = tokenizer.tokenize('%');
      expect(spans, hasLength(1));
      expect(spans.first, const GCodeToken('%', 'meta.preprocessor'));
    });

    test('preserves whitespace spans', () {
      final spans = tokenizer.tokenize('G0 X10');
      // G0, space, X10
      expect(spans, hasLength(3));
      expect(spans[1], const GCodeToken(' ', ''));
    });

    test('empty line returns empty list', () {
      expect(tokenizer.tokenize(''), isEmpty);
    });

    test('whitespace-only line returns single whitespace span', () {
      final spans = tokenizer.tokenize('   ');
      expect(spans, hasLength(1));
      expect(spans.first.scope, '');
    });

    test('full realistic line tokenizes correctly', () {
      final spans = tokenizer.tokenize(
        'N10 G1 X25.4 Y-12.7 Z-3.0 F800 S10000 ; cut',
      );
      final scopes = spans
          .where((s) => s.scope.isNotEmpty)
          .map((s) => s.scope)
          .toList();
      expect(scopes, [
        'comment', // N10
        'keyword.control', // G1
        'variable.parameter', // X25.4
        'variable.parameter', // Y-12.7
        'variable.parameter', // Z-3.0
        'constant.other', // F800
        'constant.numeric', // S10000
        'comment', // ; cut
      ]);
    });

    test('concatenated tokens reconstruct the original line', () {
      const line = 'N10 G1 X25.4 Y-12.7 Z-3.0 F800 ; cut';
      final spans = tokenizer.tokenize(line);
      final reconstructed = spans.map((s) => s.text).join();
      expect(reconstructed, line);
    });

    test('handles A B C axes as variable.parameter', () {
      final spans = tokenizer.tokenize('G0 A90 B45 C0');
      final axisSpans = spans
          .where((s) => s.scope == 'variable.parameter')
          .toList();
      expect(axisSpans, hasLength(3));
    });

    test('handles K arc parameter', () {
      final spans = tokenizer.tokenize('G2 X10 Z5 I0 K-5');
      final arcSpans = spans.where((s) => s.scope == 'variable.other').toList();
      expect(arcSpans, hasLength(2));
      expect(arcSpans[1].text, 'K-5');
    });

    test('handles R parameter as variable.other', () {
      final spans = tokenizer.tokenize('G2 X10 Y10 R5');
      final arcSpans = spans.where((s) => s.scope == 'variable.other').toList();
      expect(arcSpans, hasLength(1));
      expect(arcSpans.first.text, 'R5');
    });

    test('handles comment-only line with parentheses', () {
      final spans = tokenizer.tokenize('(Tool change)');
      expect(spans, hasLength(1));
      expect(spans.first, const GCodeToken('(Tool change)', 'comment'));
    });

    test('handles multi-digit G-code numbers', () {
      final spans = tokenizer.tokenize('G28 X0 Y0');
      expect(spans.first, const GCodeToken('G28', 'keyword.control'));
    });

    test('handles G-code with decimal point like G28.1', () {
      final spans = tokenizer.tokenize('G28.1');
      expect(spans.first, const GCodeToken('G28.1', 'keyword.control'));
    });

    test('handles M-code with decimal values', () {
      final spans = tokenizer.tokenize('M6 T1');
      expect(spans.first, const GCodeToken('M6', 'support.function'));
    });

    test('handles dollar commands as unknown', () {
      // $ commands are grblHAL commands, not G-code — tokenize as plain text
      final spans = tokenizer.tokenize(r'$H');
      expect(spans, hasLength(1));
      expect(spans.first.scope, '');
    });

    test('handles P and L parameters as variable.other', () {
      final spans = tokenizer.tokenize('G10 L20 P1 X0 Y0 Z0');
      final otherSpans = spans
          .where((s) => s.scope == 'variable.other')
          .toList();
      expect(otherSpans.map((s) => s.text), containsAll(['L20', 'P1']));
    });
  });
}
