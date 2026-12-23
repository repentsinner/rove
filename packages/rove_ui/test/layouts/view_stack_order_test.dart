import 'package:flutter_test/flutter_test.dart';
import 'package:rove_ui/src/layouts/vscode_layout.dart';

void main() {
  group('reconcileOrder', () {
    const ids = ['a', 'b', 'c'];

    test('null saved order returns declaration order', () {
      expect(reconcileOrder(ids, null), ids);
    });

    test('keeps saved order for still-present ids', () {
      expect(reconcileOrder(ids, ['c', 'a', 'b']), ['c', 'a', 'b']);
    });

    test('drops removed ids and appends new ids in declaration order', () {
      // 'x' was removed since the order was saved; 'c' is new.
      expect(reconcileOrder(ids, ['b', 'x', 'a']), ['b', 'a', 'c']);
    });
  });

  group('applyReorder', () {
    test('moves a visible pane down, indices are visible-relative', () {
      // Full order a,b,c,d all visible. Drag index 0 (a) to visible index 2.
      expect(applyReorder(['a', 'b', 'c', 'd'], {'a', 'b', 'c', 'd'}, 0, 2), [
        'b',
        'c',
        'a',
        'd',
      ]);
    });

    test('hidden ids keep their absolute slots across a reorder', () {
      // b is hidden. Visible sublist is [a, c]; move visible index 1 (c) to 0.
      // b must stay in its original slot (index 1 of the full order).
      expect(applyReorder(['a', 'b', 'c'], {'a', 'c'}, 1, 0), ['c', 'b', 'a']);
    });

    test('out-of-range from is a no-op', () {
      expect(applyReorder(['a', 'b'], {'a', 'b'}, 5, 0), ['a', 'b']);
    });
  });
}
