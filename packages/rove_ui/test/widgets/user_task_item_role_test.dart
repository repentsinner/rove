import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_ui/rove_ui.dart';

import '../helpers/pump_helpers.dart';

/// §spec:task-action-button-roles — the vertical-slice surface assertion. A task card whose default
/// action is Start Job renders the amber caution slab; one whose default
/// action is Connect renders the accent-blue primary fill. The two are
/// visually distinct, restoring the §spec:action-button-semantic-roles machine-safety signal the old
/// one-container treatment erased.
void main() {
  final theme = defaultTestWorkbenchTheme;

  Color? buttonBackground(WidgetTester tester, String label) {
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, label),
    );
    return button.style?.backgroundColor?.resolve(<WidgetState>{});
  }

  Future<void> pumpCard(WidgetTester tester, UserTask task) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: <ThemeExtension>[theme]),
        home: Scaffold(body: UserTaskItem(userTask: task)),
      ),
    );
  }

  UserTask startJobTask() => UserTask(
    id: 'start',
    type: UserTaskType.guidance,
    source: UserTaskSource.guidance,
    title: 'Ready',
    description: 'Start the job.',
    defaultAction: const UserTaskAction(
      id: 'start_job',
      label: 'Start Job',
      type: UserTaskActionType.applicationAction,
      applicationActionId: ApplicationActionId.startJob,
    ),
  );

  UserTask connectTask() => UserTask(
    id: 'connect',
    type: UserTaskType.guidance,
    source: UserTaskSource.guidance,
    title: 'Connect',
    description: 'Connect to the controller.',
    defaultAction: reconnectAction,
  );

  testWidgets('Start Job default action renders the amber caution slab', (
    tester,
  ) async {
    await pumpCard(tester, startJobTask());
    expect(buttonBackground(tester, 'Start Job'), theme.warningForeground);
  });

  testWidgets('Connect default action renders the accent-blue primary fill', (
    tester,
  ) async {
    await pumpCard(tester, connectTask());
    expect(buttonBackground(tester, 'Reconnect'), theme.focusBorder);
  });

  testWidgets('Start Job and Connect are visually distinct', (tester) async {
    await pumpCard(tester, startJobTask());
    final startBg = buttonBackground(tester, 'Start Job');
    await pumpCard(tester, connectTask());
    final connectBg = buttonBackground(tester, 'Reconnect');
    expect(startBg, isNot(connectBg));
  });

  testWidgets('Home alarm action renders the caution outline (reposition)', (
    tester,
  ) async {
    await pumpCard(tester, UserTaskFactory.stateMachineAlarm());
    // Default action with a null alarm code is Home ($H) — repositionMotion:
    // neutral fill, amber label and border.
    expect(buttonBackground(tester, 'Home (\$H)'), theme.sideBarBackground);
  });

  testWidgets('action label carries no explicit text style (inherits role fg)', (
    tester,
  ) async {
    await pumpCard(tester, startJobTask());
    // §spec:task-action-button-roles: no per-call text customization. The label must inherit the
    // button's foreground from semanticButtonStyle — an explicit captionText
    // style would re-bake captionText's muted colour and wash the label out
    // relative to a regular button.
    final label = tester.widget<Text>(find.text('Start Job'));
    expect(label.style, isNull);
  });
}
