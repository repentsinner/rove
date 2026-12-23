import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_color_utilities/material_color_utilities.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:rove_ui/src/layouts/status_bar.dart';
import 'package:rove_ui/src/theming/rove_domain_theme.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../helpers/mock_blocs.dart';

/// Build a [WorkbenchTheme] from a single `editor.background` hex color.
///
/// Drives the chrome surface tone in tests without parsing full VS Code
/// theme JSON.
WorkbenchTheme _themeWithEditorBg(String hex) {
  const loader = VscodeColorThemeLoader();
  final map = loader.parse('''
  {
    "name": "Test",
    "type": "vs-dark",
    "colors": {
      "editor.background": "$hex"
    }
  }
  ''');
  return WorkbenchTheme.fromVscodeColorMap(map);
}

Future<Color?> _pumpAlarmStatusBar(
  WidgetTester tester,
  WorkbenchTheme theme,
) async {
  final cubit = MockStatusBarViewCubit();
  when(() => cubit.state).thenReturn(
    const StatusBarViewState(
      phase: SystemPhase.operational,
      isOperational: true,
      safetyState: SafetyAlarm(),
    ),
  );
  when(() => cubit.stream).thenAnswer((_) => const Stream.empty());

  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(
        extensions: <ThemeExtension>[theme, RoveDomainTheme.defaults()],
      ),
      home: BlocProvider<StatusBarViewCubit>.value(
        value: cubit,
        child: const Scaffold(body: StatusBar()),
      ),
    ),
  );

  // Locate the alarm icon by symbol.
  final iconFinder = find.byIcon(Symbols.error_rounded);
  expect(iconFinder, findsOneWidget);
  final icon = tester.widget<Icon>(iconFinder);
  return icon.color;
}

void main() {
  group('StatusBar alarm indicator (HCT proof-of-life)', () {
    testWidgets('alarm color stays red-identified across chrome themes', (
      tester,
    ) async {
      final darkChrome = _themeWithEditorBg('#1F1F1F');
      final lightChrome = _themeWithEditorBg('#FFFFFF');

      final darkAlarm = await _pumpAlarmStatusBar(tester, darkChrome);
      // Tear down before pumping the second variant.
      await tester.pumpWidget(const SizedBox.shrink());

      final lightAlarm = await _pumpAlarmStatusBar(tester, lightChrome);

      // Both colors should resolve to a red region of HCT space.
      final darkHue = Hct.fromInt(darkAlarm!.toARGB32()).hue;
      final lightHue = Hct.fromInt(lightAlarm!.toARGB32()).hue;
      expect(darkHue, greaterThan(10));
      expect(darkHue, lessThan(50));
      expect(lightHue, greaterThan(10));
      expect(lightHue, lessThan(50));
    });

    testWidgets('alarm tone shifts brighter on dark chrome than on light', (
      tester,
    ) async {
      final darkChrome = _themeWithEditorBg('#1F1F1F');
      final lightChrome = _themeWithEditorBg('#FFFFFF');

      final darkAlarm = await _pumpAlarmStatusBar(tester, darkChrome);
      await tester.pumpWidget(const SizedBox.shrink());
      final lightAlarm = await _pumpAlarmStatusBar(tester, lightChrome);

      final darkTone = Hct.fromInt(darkAlarm!.toARGB32()).tone;
      final lightTone = Hct.fromInt(lightAlarm!.toARGB32()).tone;

      // Dark chrome → high-contrast tone 80; light chrome → tone 20.
      expect(darkTone, greaterThan(lightTone));
      expect(darkTone, closeTo(80, 2));
      expect(lightTone, closeTo(20, 2));
    });

    testWidgets(
      'two distinct chrome themes produce two distinct alarm colors',
      (tester) async {
        final darkChrome = _themeWithEditorBg('#1F1F1F');
        final lightChrome = _themeWithEditorBg('#FFFFFF');

        final darkAlarm = await _pumpAlarmStatusBar(tester, darkChrome);
        await tester.pumpWidget(const SizedBox.shrink());
        final lightAlarm = await _pumpAlarmStatusBar(tester, lightChrome);

        expect(darkAlarm, isNotNull);
        expect(lightAlarm, isNotNull);
        expect(
          darkAlarm!.toARGB32(),
          isNot(equals(lightAlarm!.toARGB32())),
          reason: 'Alarm color should adapt to chrome surface tone',
        );
      },
    );
  });
}
