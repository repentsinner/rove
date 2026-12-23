import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_ui/rove_ui.dart';

import '../helpers/pump_helpers.dart';

const _violation = ValidationError(
  lineIndex: 0,
  commandText: 'G1 X999',
  errorCode: -1,
  severity: ValidationSeverity.blocking,
  stage: ValidationStage.envelope,
);

/// A task its factory states is not dismissible renders no dismiss button,
/// and keeps an action that resolves it (§spec:user-tasks "Dismissal").
void main() {
  Future<void> pumpCard(WidgetTester tester, UserTask task) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          extensions: <ThemeExtension>[defaultTestWorkbenchTheme],
        ),
        home: Scaffold(body: UserTaskItem(userTask: task)),
      ),
    );
  }

  final undismissibleTasks = {
    'alarm': UserTaskFactory.stateMachineAlarm(),
    'tool change': UserTaskFactory.programExecutionToolChange(),
    'envelope violation': UserTaskFactory.validationEnvelopeViolation(
      violations: const [_violation],
    ),
    'blocking controller validation': UserTaskFactory.validationParserError(
      errors: const [_violation],
    ),
    'completion timeout': UserTaskFactory.executionCompletionTimeout(),
    'homing timeout': UserTaskFactory.homingTimeout(),
    'stale transport': UserTaskFactory.transportStale(),
  };

  for (final MapEntry(key: name, value: task) in undismissibleTasks.entries) {
    testWidgets('the $name card offers its action and no Dismiss', (
      tester,
    ) async {
      await pumpCard(tester, task);

      expect(find.text('Dismiss'), findsNothing);
      expect(find.text(task.defaultAction.label), findsOneWidget);
    });
  }

  testWidgets('the card reads the task, not its actions: a dismiss action '
      'on an undismissible task is not offered', (tester) async {
    await pumpCard(
      tester,
      UserTaskFactory.transportStale().copyWith(
        additionalActions: const [dismissAction],
      ),
    );

    expect(find.text('Dismiss'), findsNothing);
    expect(find.text(resetAction.label), findsOneWidget);
  });

  testWidgets('an error card that records an event offers Dismiss', (
    tester,
  ) async {
    await pumpCard(
      tester,
      UserTaskFactory.streamingError(
        lineIndex: 0,
        errorCode: 20,
        commandText: 'G5',
      ),
    );

    expect(find.text('Dismiss'), findsOneWidget);
  });
}
