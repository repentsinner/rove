import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_ui/rove_ui.dart';

import '../helpers/pump_helpers.dart';

void main() {
  Future<void> pumpCard(WidgetTester tester, UserTask task) =>
      tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            extensions: <ThemeExtension>[defaultTestWorkbenchTheme],
          ),
          home: Scaffold(body: UserTaskItem(userTask: task)),
        ),
      );

  final refused = UserTaskFactory.joggingDiscreteOperationFailed(
    'Travel limit reached',
  ).copyWith(createdAt: DateTime(2026, 1, 1, 14, 32, 5));

  /// The text of the card's title line.
  String titleLine(WidgetTester tester) =>
      tester.widget<Text>(find.textContaining(refused.title)).data!;

  // @spec §spec:user-tasks — repeats of an event coalesce into one task
  // with a count and the time of the latest, on a line of their own.
  testWidgets('a repeated event shows its count and the latest time on a '
      'line of its own', (tester) async {
    await pumpCard(tester, refused.copyWith(occurrences: 3));

    expect(find.text('3×, last at 14:32:05'), findsOneWidget);
    expect(titleLine(tester), isNot(contains('×')));
  });

  testWidgets('a repeat leaves the title as a single event shows it', (
    tester,
  ) async {
    await pumpCard(tester, refused);
    final single = titleLine(tester);

    await pumpCard(tester, refused.copyWith(occurrences: 3));

    expect(titleLine(tester), single);
  });

  testWidgets('a single event shows no count', (tester) async {
    await pumpCard(tester, refused);

    expect(find.textContaining('×'), findsNothing);
  });
}
