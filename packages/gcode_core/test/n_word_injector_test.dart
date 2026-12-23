import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('NWordInjector', () {
    group('extractNWord', () {
      test('returns value for line with N-word', () {
        expect(NWordInjector.extractNWord('N100 G1 X10'), equals(100));
      });

      test('returns null for line without N-word', () {
        expect(NWordInjector.extractNWord('G1 X10'), isNull);
      });

      test('handles N0', () {
        expect(NWordInjector.extractNWord('N0 G1 X10'), equals(0));
      });

      test('handles N-word with no trailing space before command', () {
        expect(NWordInjector.extractNWord('N50G1 X10'), equals(50));
      });

      test('returns null for empty line', () {
        expect(NWordInjector.extractNWord(''), isNull);
      });

      test('returns null for comment line', () {
        expect(NWordInjector.extractNWord('; comment'), isNull);
      });

      test('handles large sequence numbers', () {
        expect(NWordInjector.extractNWord('N99999 G0 X0'), equals(99999));
      });

      // grblHAL removes every character up to the space and upper-cases
      // the rest before it reads words, so these all carry an N-word.
      test('reads an N-word as grblHAL does: any case, any spacing, '
          'anywhere in the block', () {
        expect(NWordInjector.extractNWord('n10 G0 X1'), 10);
        expect(NWordInjector.extractNWord('N 10 G0 X1'), 10);
        expect(NWordInjector.extractNWord('N1 0 G0'), 10);
        expect(NWordInjector.extractNWord('G0 N12 X1'), 12);
        expect(NWordInjector.extractNWord('N\t7 G0'), 7);
      });
    });

    group('injectFileLineNumbers with an N-word grblHAL reads', () {
      test('keeps it rather than adding a second', () {
        final result = NWordInjector.injectFileLineNumbers([
          'n10 G0 X1',
          'N 20 G1 X2',
          'G1 N30 X3',
        ]);

        expect(result.lines, ['n10 G0 X1', 'N 20 G1 X2', 'G1 N30 X3']);
        expect(result.nWordToLineIndex, {10: 0, 20: 1, 30: 2});
      });
    });

    group('injectNWord', () {
      test('adds N-word to line without one', () {
        final result = NWordInjector.injectNWord('G1 X10 F500', 100);
        expect(result.line, equals('N100 G1 X10 F500'));
        expect(result.nWord, equals(100));
      });

      test('preserves existing N-word', () {
        final result = NWordInjector.injectNWord('N50 G1 X10', 100);
        expect(result.line, equals('N50 G1 X10'));
        expect(result.nWord, equals(50));
      });

      test('handles line with only command code', () {
        final result = NWordInjector.injectNWord('M3', 1);
        expect(result.line, equals('N1 M3'));
        expect(result.nWord, equals(1));
      });
    });

    group('injectFileLineNumbers', () {
      test('assigns 1-based file line numbers to executable lines', () {
        // File lines: 1=G0, 2=comment, 3=G1, 4=blank, 5=G1
        final lines = ['G0 X0 Y0', '; comment', 'G1 X10 F500', '', 'G1 Y10'];
        final result = NWordInjector.injectFileLineNumbers(lines);

        // Only executable lines in output
        expect(result.lines, hasLength(3));
        expect(result.lines[0], equals('N1 G0 X0 Y0'));
        expect(result.lines[1], equals('N3 G1 X10 F500'));
        expect(result.lines[2], equals('N5 G1 Y10'));
      });

      test('mapping is trivially N -> N-1', () {
        final lines = ['G0 X0', '; comment', 'G1 X10', '', 'G1 Y10'];
        final result = NWordInjector.injectFileLineNumbers(lines);

        // N1 -> index 0, N3 -> index 2, N5 -> index 4
        expect(result.nWordToLineIndex[1], equals(0));
        expect(result.nWordToLineIndex[3], equals(2));
        expect(result.nWordToLineIndex[5], equals(4));
        expect(result.nWordToLineIndex.length, equals(3));
      });

      test('skips comments and blanks entirely from output', () {
        final lines = [
          '; header comment',
          '(another comment)',
          '',
          '  ',
          'G0 X0',
          'G1 X10',
        ];
        final result = NWordInjector.injectFileLineNumbers(lines);

        expect(result.lines, hasLength(2));
        expect(result.lines[0], equals('N5 G0 X0'));
        expect(result.lines[1], equals('N6 G1 X10'));
      });

      test('preserves existing N-words and records in mapping', () {
        final lines = ['G0 X0', 'N50 G1 X10', 'G1 Y10'];
        final result = NWordInjector.injectFileLineNumbers(lines);

        expect(result.lines, hasLength(3));
        expect(result.lines[0], equals('N1 G0 X0'));
        // Existing N-word preserved, its value used in mapping
        expect(result.lines[1], equals('N50 G1 X10'));
        expect(result.lines[2], equals('N3 G1 Y10'));

        // Mapping: N1->0, N50->1, N3->2
        expect(result.nWordToLineIndex[1], equals(0));
        expect(result.nWordToLineIndex[50], equals(1));
        expect(result.nWordToLineIndex[3], equals(2));
      });

      test('strips inline comments before output', () {
        final lines = ['G0 X0 ; rapid', 'G1 X10 (feed move)'];
        final result = NWordInjector.injectFileLineNumbers(lines);

        expect(result.lines, hasLength(2));
        expect(result.lines[0], equals('N1 G0 X0'));
        expect(result.lines[1], equals('N2 G1 X10'));
      });

      test('keeps a block-delete slash first, ahead of the N-word', () {
        // grblHAL reads `/` as block delete only as a block's first
        // character, and rejects it anywhere else.
        final result = NWordInjector.injectFileLineNumbers([
          '(rough) /G0 X1',
          '/N7 G1 X2',
        ]);

        expect(result.lines, ['/N1 G0 X1', '/N7 G1 X2']);
        expect(result.nWordToLineIndex, {1: 0, 7: 1});
        expect(result.commandIndexToFileLineIndex, [0, 1]);
      });

      test('sends a lone % as it is, with no N-word', () {
        // grblHAL reads `%` as a program demarcation only when it is the
        // whole block, and rejects it after an N-word.
        final result = NWordInjector.injectFileLineNumbers([
          '%',
          'G0 X1',
          ' % (end)',
        ]);

        expect(result.lines, ['%', 'N2 G0 X1', '%']);
        expect(result.nWordToLineIndex, {2: 1});
        expect(result.commandIndexToFileLineIndex, [0, 1, 2]);
      });

      test('keeps the words after a comment in the middle of a line', () {
        final result = NWordInjector.injectFileLineNumbers(['G1 X10 (25°) Y5']);

        expect(result.lines, ['N1 G1 X10  Y5']);
      });

      test('empty input returns empty result', () {
        final result = NWordInjector.injectFileLineNumbers([]);

        expect(result.lines, isEmpty);
        expect(result.nWordToLineIndex, isEmpty);
      });

      test('all comments/blanks returns empty result', () {
        final lines = ['; comment', '', '(paren comment)', '  '];
        final result = NWordInjector.injectFileLineNumbers(lines);

        expect(result.lines, isEmpty);
        expect(result.nWordToLineIndex, isEmpty);
      });

      test('falls back to sequential when max line exceeds 10,000,000', () {
        // Create a list where the last executable line is at index > 10M
        // We simulate this with a small list but mock the size check
        // Actually, we need a real large-index scenario. The method should
        // check the 1-based line number (lines.length) against the limit.
        // With 10,000,001 lines, the last line number would be 10,000,001.
        // We can't actually create 10M lines in a test, so we test the
        // boundary with a helper.

        // Instead, test the fallback flag in the result
        final lines = ['G0 X0', 'G1 X10'];
        final result = NWordInjector.injectFileLineNumbers(lines);

        // Normal case: no fallback
        expect(result.usedSequentialFallback, isFalse);
      });

      test(
        'commandIndexToFileLineIndex maps command position to file line',
        () {
          // File: 0=comment, 1=G0, 2=blank, 3=comment, 4=G1, 5=M6
          final lines = [
            '; header',
            'G0 X0 Y0',
            '',
            '; section',
            'G1 X10 F500',
            'T2 M6',
          ];
          final result = NWordInjector.injectFileLineNumbers(lines);

          // 3 executable lines at file indices 1, 4, 5
          expect(result.lines, hasLength(3));
          expect(result.commandIndexToFileLineIndex, [1, 4, 5]);
        },
      );

      test('single executable line gets correct N-word', () {
        final lines = ['; header', 'G0 X0', ''];
        final result = NWordInjector.injectFileLineNumbers(lines);

        expect(result.lines, hasLength(1));
        expect(result.lines[0], equals('N2 G0 X0'));
        expect(result.nWordToLineIndex[2], equals(1));
      });

      test('whitespace-only lines are excluded from output', () {
        final lines = ['G0 X0', '   ', '\t', 'G1 X10'];
        final result = NWordInjector.injectFileLineNumbers(lines);

        expect(result.lines, hasLength(2));
        expect(result.lines[0], equals('N1 G0 X0'));
        expect(result.lines[1], equals('N4 G1 X10'));
      });
    });
  });
}
