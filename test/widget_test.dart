// This is a basic Flutter widget test.
//
// To perform an interaction with a widget in your test, use the WidgetTester
// utility in the flutter_test package. For example, you can send tap and scroll
// gestures. You can also use WidgetTester to find child widgets in the widget
// tree, read text, and verify that the values of widget properties are correct.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_ui/rove_ui.dart' show VscodeColorMap, WorkbenchTheme;

final _testTheme = ThemeData(
  extensions: <ThemeExtension>[
    WorkbenchTheme.fromVscodeColorMap(
      const VscodeColorMap(name: 'Test', baseType: 'vs-dark', colors: {}),
    ),
  ],
);

void main() {
  testWidgets('Basic smoke test', (WidgetTester tester) async {
    // Basic smoke test to ensure Flutter test framework works
    await tester.pumpWidget(
      MaterialApp(
        theme: _testTheme,
        home: Scaffold(body: Center(child: Text('Test'))),
      ),
    );

    // Verify basic widgets work
    expect(find.byType(MaterialApp), findsOneWidget);
    expect(find.byType(Scaffold), findsOneWidget);
    expect(find.text('Test'), findsOneWidget);
  });
}
