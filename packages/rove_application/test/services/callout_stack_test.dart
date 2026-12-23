import 'package:rove_application/src/services/callout_stack.dart';
import 'package:test/test.dart';

/// A stack of pauses on file lines [lines], with [fixed] entries first.
CalloutStack _pauses(List<int> lines, {List<String> fixed = const []}) =>
    CalloutStack(
      id: 'stack',
      fixed: fixed,
      program: [for (final line in lines) (line: line, label: 'L$line')],
    );

void main() {
  /// @spec §spec:coincident-callouts — a stack's window follows the cursor
  group('CalloutStack', () {
    test('lists non-program entries before program entries', () {
      expect(_pauses([1, 2], fixed: ['Park']).textAt(null), 'Park\nL1\nL2');
    });

    test('keeps non-program entries when eliding program entries', () {
      expect(
        _pauses([1, 2, 3, 4], fixed: ['Park']).textAt(null),
        'Park\nL1\nL2\n+2 more',
      );
    });

    test('shows its first program entries with no run', () {
      expect(_pauses([1, 2, 3, 4, 5, 6]).textAt(null), 'L1\nL2\nL3\n+3 more');
    });

    test('shows the entries at or after the line the cursor holds', () {
      expect(_pauses([1, 2, 3, 4, 5, 6]).textAt(2), 'L2\nL3\nL4\n+3 more');
    });

    test('drops the entries the run has passed', () {
      expect(
        _pauses([10, 20, 30, 40, 50]).textAt(21),
        'L30\nL40\nL50\n+2 more',
      );
    });

    test('shows its last program entries once the run has passed them', () {
      expect(_pauses([1, 2, 3, 4, 5, 6]).textAt(99), 'L4\nL5\nL6\n+3 more');
    });

    test('shows every entry of a stack that fits, wherever the cursor is', () {
      final stack = _pauses([1, 2, 3, 4]);

      expect(stack.textAt(3), 'L1\nL2\nL3\nL4');
      expect(stack.isLive, isFalse);
      expect(stack.texts, ['L1\nL2\nL3\nL4']);
    });

    test('lists every text an elided stack can show, first window first', () {
      final stack = _pauses([1, 2, 3, 4, 5]);

      expect(stack.isLive, isTrue);
      expect(stack.texts, [
        'L1\nL2\nL3\n+2 more',
        'L2\nL3\nL4\n+2 more',
        'L3\nL4\nL5\n+2 more',
      ]);
    });
  });
}
