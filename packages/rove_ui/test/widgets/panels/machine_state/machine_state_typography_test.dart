import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_ui/rove_ui.dart';

import '../../../helpers/pump_helpers.dart';

/// The Machine State panel must read as a clear label→value table with
/// the same optical hierarchy as the DRO: section headers heaviest and
/// bright, leaf labels lighter + dimmer, values heavier + bright.
///
/// These tests pin the three roles to theme tokens (no hardcoded
/// colours) and assert the optical contrast actually exists.
void main() {
  final WorkbenchTheme theme = defaultTestWorkbenchTheme;
  final styles = MachineStateTextStyles(theme);

  group('Machine State typography hierarchy', () {
    test('section header reads as a header — heaviest, foreground', () {
      expect(styles.section.fontWeight, FontWeight.w700);
      expect(styles.section.color, theme.foreground);
    });

    test('leaf label recedes — lighter weight, dimmer colour', () {
      expect(styles.label.fontWeight, FontWeight.w400);
      expect(styles.label.color, theme.descriptionForeground);
    });

    test('value stands out — heavier weight, bright foreground', () {
      expect(styles.value.fontWeight, FontWeight.w600);
      expect(styles.value.color, theme.foreground);
    });

    test('label is lighter than its value (weight contrast)', () {
      expect(
        styles.label.fontWeight!.value,
        lessThan(styles.value.fontWeight!.value),
      );
    });

    test('section header is heaviest of the three', () {
      expect(
        styles.section.fontWeight!.value,
        greaterThan(styles.value.fontWeight!.value),
      );
      expect(
        styles.section.fontWeight!.value,
        greaterThan(styles.label.fontWeight!.value),
      );
    });

    test('label colour differs from value colour (colour contrast)', () {
      expect(styles.label.color, isNot(styles.value.color));
    });

    test('all three carry the rove panel metrics', () {
      expect(styles.section.fontSize, RoveLayoutConstants.panelFontSize);
      expect(styles.label.fontSize, RoveLayoutConstants.panelFontSize);
      expect(styles.value.fontSize, RoveLayoutConstants.panelFontSize);
      expect(styles.section.height, RoveLayoutConstants.panelTextHeight);
      expect(styles.label.height, RoveLayoutConstants.panelTextHeight);
      expect(styles.value.height, RoveLayoutConstants.panelTextHeight);
    });

    test('annotation is subdued — dimmer than the value it trails', () {
      expect(styles.annotation.color, theme.descriptionForeground);
      expect(styles.annotation.color, isNot(styles.value.color));
    });

    test('annotation carries the rove panel metrics', () {
      expect(styles.annotation.fontSize, RoveLayoutConstants.panelFontSize);
      expect(styles.annotation.height, RoveLayoutConstants.panelTextHeight);
    });
  });
}
