import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_ui/src/theming/semantic_button_style.dart';
import 'package:workbench_shell/workbench_shell.dart';

/// §spec:action-button-semantic-roles — a button's fill encodes its machine-safety class. These tests
/// pin each [ButtonRole] to the WorkbenchTheme token that carries its
/// meaning, so a future token rename or an accidental colour-leak
/// regression fails here.
void main() {
  final theme = WorkbenchTheme.fromVscodeColorMap(
    const VscodeColorMap(name: 'Test', baseType: 'vs-dark', colors: {}),
  );
  final themeData = ThemeData(extensions: <ThemeExtension>[theme]);

  /// Resolves [role] to its [ButtonStyle] inside a real element so
  /// `context.workbenchTheme` is available, then returns the enabled-state
  /// background and foreground colours.
  Future<({Color? background, Color? foreground, BorderSide? side})> resolve(
    WidgetTester tester,
    ButtonRole role,
  ) async {
    late ButtonStyle style;
    await tester.pumpWidget(
      MaterialApp(
        theme: themeData,
        home: Builder(
          builder: (context) {
            style = semanticButtonStyle(context, role);
            return const SizedBox();
          },
        ),
      ),
    );
    const states = <WidgetState>{};
    return (
      background: style.backgroundColor?.resolve(states),
      foreground: style.foregroundColor?.resolve(states),
      side: style.side?.resolve(states),
    );
  }

  testWidgets('primaryAction fills accent, label on buttonForeground', (
    tester,
  ) async {
    final resolved = await resolve(tester, ButtonRole.primaryAction);
    expect(resolved.background, theme.focusBorder);
    expect(resolved.foreground, theme.buttonForeground);
  });

  testWidgets('unattendedMotion fills the caution slab (program run)', (
    tester,
  ) async {
    final resolved = await resolve(tester, ButtonRole.unattendedMotion);
    expect(resolved.background, theme.warningForeground);
    expect(resolved.foreground, theme.buttonForeground);
  });

  testWidgets('repositionMotion is a caution outline, not a slab', (
    tester,
  ) async {
    final resolved = await resolve(tester, ButtonRole.repositionMotion);
    expect(resolved.background, theme.sideBarBackground);
    expect(resolved.foreground, theme.warningForeground);
    expect(resolved.side?.color, theme.warningForeground);
  });

  testWidgets('attendedMotion is a tonal accent fill, no explicit border', (
    tester,
  ) async {
    final resolved = await resolve(tester, ButtonRole.attendedMotion);
    expect(resolved.background, theme.focusBorderMuted);
    expect(resolved.foreground, theme.foreground);
    // No role-level border: it inherits the chrome's neutral buttonBorder,
    // so the style itself sets no side.
    expect(resolved.side, isNull);
  });

  testWidgets('halt fills error red (the single urgent stop)', (tester) async {
    final resolved = await resolve(tester, ButtonRole.halt);
    expect(resolved.background, theme.errorForeground);
    expect(resolved.foreground, theme.buttonForeground);
  });

  testWidgets('pauseHold fills caution amber, distinct from halt red', (
    tester,
  ) async {
    final resolved = await resolve(tester, ButtonRole.pauseHold);
    expect(resolved.background, theme.warningForeground);
    expect(resolved.foreground, theme.buttonForeground);
    expect(resolved.background, isNot(theme.errorForeground));
  });

  testWidgets('neutral is bordered sideBar fill with body foreground', (
    tester,
  ) async {
    final resolved = await resolve(tester, ButtonRole.neutral);
    expect(resolved.background, theme.sideBarBackground);
    expect(resolved.foreground, theme.foreground);
    expect(resolved.side?.color, theme.panelBorderOrTransparent);
  });
}
