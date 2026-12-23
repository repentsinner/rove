import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rove_ui/src/widgets/panels/machine_state/hierarchical_machine_state_view.dart';

/// @spec §spec:memoized-derivations — the column widths are held with the
/// key they were measured from, and the key names every input the
/// measurement reads.
void main() {
  group('MonospaceColumnWidthCache', () {
    const ColumnTextStyles styles = (
      key: TextStyle(fontSize: 12),
      value: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      direction: TextStyle(fontSize: 12),
    );
    const keys = ['X', 'Y', 'Spindle speed'];

    late MonospaceColumnWidthCache cache;
    late int measures;

    setUp(() {
      cache = MonospaceColumnWidthCache();
      measures = 0;
    });

    ({double key, double value, double direction}) measure() {
      measures++;
      return (key: 100, value: 60, direction: 40);
    }

    void resolve({
      List<String> keyTexts = keys,
      int maxValueChars = 8,
      int maxDirectionChars = 5,
      TextScaler textScaler = TextScaler.noScaling,
      ColumnTextStyles columnStyles = styles,
    }) => cache.resolve(
      keyTexts: keyTexts,
      maxValueChars: maxValueChars,
      maxDirectionChars: maxDirectionChars,
      textScaler: textScaler,
      styles: columnStyles,
      measure: measure,
    );

    test('measures once across frames whose lengths are unchanged', () {
      // A continuous-jog burst: the value digits churn every frame
      // (-786.775 → -786.774 → …) but the character lengths never change.
      for (final value in ['-786.775', '-786.774', '-786.773', '-786.772']) {
        resolve(keyTexts: [...keys], maxValueChars: value.length);
      }

      expect(measures, 1);
    });

    test('measures again when a value column max length changes', () {
      resolve();
      resolve(maxValueChars: 9);

      expect(measures, 2);
    });

    test('measures again when a key changes to another of the same '
        'length', () {
      // The label font need not be monospace, so the same length may
      // measure wider.
      resolve(keyTexts: ['X', 'Y', 'Spindle speed']);
      resolve(keyTexts: ['X', 'Y', 'WWWWWWWWWWWWW']);

      expect(measures, 2);
    });

    test('measures again when the text scaler changes', () {
      resolve();
      resolve(textScaler: const TextScaler.linear(1.5));

      expect(measures, 2);
    });

    test('measures again when a style that measures a column changes', () {
      resolve();
      resolve(
        columnStyles: (
          key: styles.key.copyWith(fontWeight: FontWeight.w700),
          value: styles.value,
          direction: styles.direction,
        ),
      );
      resolve(
        columnStyles: (
          key: styles.key.copyWith(fontWeight: FontWeight.w700),
          value: styles.value,
          direction: styles.direction.copyWith(fontFamily: 'Other'),
        ),
      );

      expect(measures, 3);
    });
  });
}
