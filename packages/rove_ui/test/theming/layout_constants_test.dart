import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_ui/rove_ui.dart';

import '../helpers/pump_helpers.dart';

void main() {
  group('WorkbenchLayoutConstants spacing scale', () {
    test('spacingSize20 is 2', () {
      expect(WorkbenchLayoutConstants.spacingSize20, 2.0);
    });

    test('spacingSize40 is 4', () {
      expect(WorkbenchLayoutConstants.spacingSize40, 4.0);
    });

    test('spacingSize80 is 8', () {
      expect(WorkbenchLayoutConstants.spacingSize80, 8.0);
    });

    test('spacingSize120 is 12', () {
      expect(WorkbenchLayoutConstants.spacingSize120, 12.0);
    });

    test('spacingSize160 is 16', () {
      expect(WorkbenchLayoutConstants.spacingSize160, 16.0);
    });

    test('spacingSize240 is 24', () {
      expect(WorkbenchLayoutConstants.spacingSize240, 24.0);
    });

    test('spacing scale is monotonically increasing', () {
      final scale = [
        WorkbenchLayoutConstants.spacingSize20,
        WorkbenchLayoutConstants.spacingSize40,
        WorkbenchLayoutConstants.spacingSize80,
        WorkbenchLayoutConstants.spacingSize120,
        WorkbenchLayoutConstants.spacingSize160,
        WorkbenchLayoutConstants.spacingSize240,
      ];
      for (var i = 1; i < scale.length; i++) {
        expect(scale[i], greaterThan(scale[i - 1]));
      }
    });
  });

  group('WorkbenchLayoutConstants icon sizes', () {
    test('iconXs is 12', () {
      expect(WorkbenchLayoutConstants.iconXs, 12.0);
    });

    test('iconSm is 14', () {
      expect(WorkbenchLayoutConstants.iconSm, 14.0);
    });

    test('iconMd is 16', () {
      expect(WorkbenchLayoutConstants.iconMd, 16.0);
    });

    test('iconLg is 20', () {
      expect(WorkbenchLayoutConstants.iconLg, 20.0);
    });

    test('iconXl is 24', () {
      expect(WorkbenchLayoutConstants.iconXl, 24.0);
    });

    test('iconXxl is 32', () {
      expect(RoveLayoutConstants.iconXxl, 32.0);
    });

    test('icon sizes are monotonically increasing', () {
      final sizes = [
        WorkbenchLayoutConstants.iconXs,
        WorkbenchLayoutConstants.iconSm,
        WorkbenchLayoutConstants.iconMd,
        WorkbenchLayoutConstants.iconLg,
        WorkbenchLayoutConstants.iconXl,
        RoveLayoutConstants.iconXxl,
      ];
      for (var i = 1; i < sizes.length; i++) {
        expect(sizes[i], greaterThan(sizes[i - 1]));
      }
    });
  });

  group('panel text metrics', () {
    test('withPanelMetrics applies panel font size and height', () {
      const base = TextStyle(fontSize: 99, height: 9, color: Colors.red);
      final styled = base.withPanelMetrics();

      expect(styled.fontSize, RoveLayoutConstants.panelFontSize);
      expect(styled.height, RoveLayoutConstants.panelTextHeight);
      // Unrelated fields survive.
      expect(styled.color, Colors.red);
    });

    test('panelLogStyle derives loglineMessage with panel metrics', () {
      final theme = defaultTestWorkbenchTheme;
      final style = theme.panelLogStyle;

      expect(style.fontSize, RoveLayoutConstants.panelFontSize);
      expect(style.height, RoveLayoutConstants.panelTextHeight);
      // Derived from loglineMessage's family, not a fresh style.
      expect(style.fontFamily, theme.loglineMessage.fontFamily);
    });
  });
}
