import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:rove_application/src/services/g92_program_lint.dart';
import 'package:test/test.dart';

void main() {
  group('lintG92Usage', () {
    test('returns null for program without G92', () {
      const content = '''
G21
G90
G0 X0 Y0
G1 Z-1 F500
G0 Z5
M30
''';
      final result = lintG92Usage(content: content);
      expect(result, isNull);
    });

    test('ignores G92 after a parenthesis left open, which comments out '
        'the rest of the line', () {
      expect(lintG92Usage(content: 'G0 X1 (never use G92 X0\n'), isNull);
    });

    test('detects G92 after a comment on its line', () {
      expect(lintG92Usage(content: '(zero) G92 X0\n'), isNotNull);
    });

    test('detects G92 usage', () {
      const content = '''
G21
G90
G92 X0 Y0 Z0
G0 X10 Y10
M30
''';
      final result = lintG92Usage(content: content);
      expect(result, isNotNull);
      expect(result!.id, equals(UserTaskIds.programLintG92Usage));
      expect(result.type, equals(UserTaskType.info));
    });

    test('ignores G92.1 (clear)', () {
      const content = '''
G21
G90
G92.1
G0 X10 Y10
M30
''';
      final result = lintG92Usage(content: content);
      expect(result, isNull);
    });

    test('ignores G92.2 and G92.3', () {
      const content = '''
G92.2
G92.3
M30
''';
      final result = lintG92Usage(content: content);
      expect(result, isNull);
    });

    test('reports correct line numbers', () {
      const content = '''
G21
G90
G92 X0 Y0
G0 X10
G92 Z0
M30
''';
      final result = lintG92Usage(content: content);
      expect(result, isNotNull);
      // Lines 3 and 5 (1-indexed, content starts at line 1)
      expect(result!.payload, ProgramLinesPayload(lineNumbers: const [3, 5]));
    });

    test('ignores G92 in comments', () {
      const content = '''
G21
; G92 X0 Y0 (this is a comment)
(G92 in parentheses)
G0 X10
M30
''';
      final result = lintG92Usage(content: content);
      expect(result, isNull);
    });

    test('includes filename in description', () {
      const content = 'G92 X0 Y0\nM30';
      final result = lintG92Usage(content: content, filename: 'test.nc');
      expect(result, isNotNull);
      expect(result!.description, contains('test.nc'));
    });

    test('truncates line list for many occurrences', () {
      final lines = List.generate(10, (i) => 'G92 X$i Y$i');
      final content = lines.join('\n');
      final result = lintG92Usage(content: content);
      expect(result, isNotNull);
      expect(result!.description, contains('and 5 more'));
    });

    test('case insensitive detection', () {
      const content = 'g92 x0 y0\nM30';
      final result = lintG92Usage(content: content);
      expect(result, isNotNull);
    });
  });
}
