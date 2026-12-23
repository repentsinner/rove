import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_ui/rove_ui.dart';

import '../helpers/pump_helpers.dart';

/// §spec:linuxcnc-program-execution — the visible surface for an aborted
/// controller-paced run. A LinuxCNC interpreter abort (e.g. an `M6 Tn` for a
/// tool absent from the tool table) is surfaced as a program-execution
/// UserTask, not a silent "complete." This asserts the task the bloc reports
/// renders to the operator with the controller's message and the interpreter
/// line where it faulted.
void main() {
  final theme = defaultTestWorkbenchTheme;

  Future<void> pumpCard(WidgetTester tester, UserTask task) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: <ThemeExtension>[theme]),
        home: Scaffold(body: UserTaskItem(userTask: task)),
      ),
    );
  }

  testWidgets('aborted-run task renders the controller error and interpreter '
      'line', (tester) async {
    final task = UserTaskFactory.programExecutionAborted(
      sourceLine: 2019,
      controllerMessage: 'Requested tool 2 not found in the tool table',
    );

    await pumpCard(tester, task);

    expect(find.textContaining('Program Aborted'), findsOneWidget);
    // The interpreter read frontier (error location).
    expect(find.textContaining('line 2019'), findsAtLeastNWidgets(1));
    expect(
      find.textContaining('Requested tool 2 not found in the tool table'),
      findsAtLeastNWidgets(1),
    );
  });

  testWidgets('finalized abort renders the resting line (halt position)', (
    tester,
  ) async {
    // At Idle the resting line is known: the machine finished committed
    // motion and came to rest there (the resume point).
    final task = UserTaskFactory.programExecutionAborted(
      sourceLine: 2019,
      restLine: 1015,
      controllerMessage: 'Requested tool 2 not found in the tool table',
    );

    await pumpCard(tester, task);

    expect(find.textContaining('line 2019'), findsAtLeastNWidgets(1));
    expect(
      find.textContaining('came to rest at line 1015'),
      findsAtLeastNWidgets(1),
    );
  });
}
