import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_ui/src/widgets/form_controls.dart';
import 'package:workbench_shell/workbench_shell.dart';

/// Shared test [WorkbenchTheme] fixture — built from an empty
/// [VscodeColorMap] so every token resolves to its built-in fallback.
final WorkbenchTheme _testWorkbenchTheme = WorkbenchTheme.fromVscodeColorMap(
  const VscodeColorMap(name: 'Test', baseType: 'vs-dark', colors: {}),
);

Widget _wrapWithTheme(Widget child) {
  return MaterialApp(
    theme: ThemeData.dark().copyWith(extensions: [_testWorkbenchTheme]),
    home: Scaffold(body: child),
  );
}

void main() {
  group('RoveTextField', () {
    testWidgets('renders label and controller-backed input', (tester) async {
      final controller = TextEditingController(text: 'initial');
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _wrapWithTheme(RoveTextField(label: 'Name', controller: controller)),
      );
      expect(find.text('Name'), findsOneWidget);
      expect(find.text('initial'), findsOneWidget);
    });

    testWidgets('renders helper text when provided', (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _wrapWithTheme(
          RoveTextField(
            label: 'Name',
            controller: controller,
            helperText: 'helpful hint',
          ),
        ),
      );
      expect(find.text('helpful hint'), findsOneWidget);
    });
  });

  group('RoveDropdown', () {
    testWidgets('renders label and selected value', (tester) async {
      await tester.pumpWidget(
        _wrapWithTheme(
          RoveDropdown<String>(
            label: 'Mode',
            value: 'a',
            items: const [
              RoveDropdownItem(value: 'a', label: 'Alpha'),
              RoveDropdownItem(value: 'b', label: 'Beta'),
            ],
            onChanged: (_) {},
          ),
        ),
      );
      expect(find.text('Mode'), findsOneWidget);
      expect(find.text('Alpha'), findsWidgets);
    });
  });

  group('RoveToggle', () {
    testWidgets('renders label, description, and switch', (tester) async {
      await tester.pumpWidget(
        _wrapWithTheme(
          RoveToggle(
            label: 'Enable',
            description: 'turn it on',
            value: true,
            onChanged: (_) {},
          ),
        ),
      );
      expect(find.text('Enable'), findsOneWidget);
      expect(find.text('turn it on'), findsOneWidget);
      expect(find.byType(Switch), findsOneWidget);
      final sw = tester.widget<Switch>(find.byType(Switch));
      expect(sw.value, isTrue);
    });
  });

  group('RoveActionButton', () {
    testWidgets('renders label and optional icon', (tester) async {
      var tapped = false;
      await tester.pumpWidget(
        _wrapWithTheme(
          RoveActionButton(
            label: 'Go',
            icon: Symbols.play_arrow_rounded,
            onPressed: () => tapped = true,
          ),
        ),
      );
      expect(find.text('Go'), findsOneWidget);
      expect(find.byIcon(Symbols.play_arrow_rounded), findsOneWidget);
      await tester.tap(find.byType(RoveActionButton));
      expect(tapped, isTrue);
    });
  });
}
