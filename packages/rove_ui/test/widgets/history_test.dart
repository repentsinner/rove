import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:rove_ui/rove_ui.dart';

import '../helpers/mock_blocs.dart';
import '../helpers/pump_helpers.dart';

void main() {
  late EventJournal journal;
  late HistoryViewCubit history;

  setUp(() {
    journal = EventJournal(clock: () => DateTime(2026, 1, 1, 14, 32, 5));
    history = HistoryViewCubit(journal);
  });

  tearDown(() async {
    await history.close();
    await journal.close();
  });

  Future<void> pumpHistory(
    WidgetTester tester, {
    MockGCodeOverlayViewCubit? overlay,
  }) => pumpWithProviders(
    tester,
    BlocProvider<HistoryViewCubit>.value(
      value: history,
      child: const History(),
    ),
    gCodeOverlayViewCubit: overlay,
  );

  void publish(UserTaskSource source, String summary) => journal.publish(
    OperatorEvent(
      subject: EventSubject(EventKind.operation, summary),
      source: source,
      summary: summary,
    ),
  );

  // @spec §spec:event-journal — the History panel lists the journal's
  // events newest first, with Machine, Run and Application filters.
  testWidgets('says nothing has happened before the first event', (
    tester,
  ) async {
    await pumpHistory(tester);

    expect(find.text('Nothing has happened yet'), findsOneWidget);
  });

  testWidgets('lists each event with its time and source', (tester) async {
    publish(UserTaskSource.cncConnection, 'Connected to the controller');
    await pumpHistory(tester);

    expect(find.text('Connected to the controller'), findsOneWidget);
    expect(find.text('14:32:05'), findsOneWidget);
    expect(find.text('CNC Connection'), findsOneWidget);
  });

  testWidgets('hides a category when its filter is turned off', (tester) async {
    publish(UserTaskSource.cncConnection, 'Connected to the controller');
    publish(UserTaskSource.fileManager, 'Failed to select part.ngc');
    await pumpHistory(tester);

    await tester.tap(find.text('Machine'));
    await tester.pump();

    expect(find.text('Connected to the controller'), findsNothing);
    expect(find.text('Failed to select part.ngc'), findsOneWidget);
  });

  // @spec §spec:event-journal — a History entry offers its task's next
  // steps that move nothing, so an acknowledged event can still show its
  // line.
  testWidgets('an entry offers to show the line its event names', (
    tester,
  ) async {
    journal.publish(
      OperatorEvent(
        subject: runOutcomeSubject,
        source: UserTaskSource.programExecution,
        summary: 'Stopped part.ngc at line 20',
        attention: UserTask(
          id: runOutcomeTaskId,
          type: UserTaskType.info,
          source: UserTaskSource.programExecution,
          title: 'Run Stopped',
          description: 'Stopped part.ngc at line 20.',
          defaultAction: dismissAction,
          additionalActions: [showLineAction(19)],
        ),
      ),
    );
    final overlay = MockGCodeOverlayViewCubit();
    await pumpHistory(tester, overlay: overlay);

    await tester.tap(find.text('Show line'));
    await tester.pump();

    verify(() => overlay.revealLine(19)).called(1);
  });
}
