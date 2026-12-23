import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_ui/rove_ui.dart';

void main() {
  // @spec §spec:event-journal — a toast delivers an event marked for
  // delivery when it is published, with a severity read from the event.
  group('notificationSeverityOf', () {
    test('an event that asks nothing reads as a success', () {
      expect(
        notificationSeverityOf(
          const OperatorEvent(
            subject: EventSubject(EventKind.operation, 's'),
            source: UserTaskSource.profileManager,
            summary: 'Saved',
          ),
        ),
        NotificationSeverity.success,
      );
    });

    test('an event that asks nothing reads as the severity it states', () {
      expect(
        notificationSeverityOf(
          const OperatorEvent(
            subject: EventSubject(EventKind.operation, 's'),
            source: UserTaskSource.jogging,
            summary: 'At the limit',
            severity: UserTaskType.warning,
          ),
        ),
        NotificationSeverity.warning,
      );
    });

    test('a failure reads as its task\'s type', () {
      final task = UserTaskFactory.communicationConnectionError('refused');
      expect(
        notificationSeverityOf(
          OperatorEvent(
            subject: const EventSubject(EventKind.operation, 's'),
            source: UserTaskSource.cncConnection,
            summary: 'Failed',
            attention: task,
          ),
        ),
        NotificationSeverity.error,
      );
    });
  });

  group('JournalDelivery', () {
    late EventJournal journal;
    late NotificationService notifications;
    late _FakeAttention attention;

    setUp(() {
      journal = EventJournal();
      notifications = NotificationService();
      attention = _FakeAttention();
    });

    tearDown(() => journal.close());

    Future<void> pump(WidgetTester tester) => tester.pumpWidget(
      ChangeNotifierProvider<NotificationService>.value(
        value: notifications,
        child: BlocProvider<EventJournal>.value(
          value: journal,
          child: JournalDelivery(attention: attention, child: const SizedBox()),
        ),
      ),
    );

    List<String> shown() => [
      for (final notice in notifications.notifications) notice.message,
    ];

    testWidgets('delivers each event marked for delivery once', (tester) async {
      await pump(tester);

      journal.publish(
        const OperatorEvent(
          subject: EventSubject(EventKind.operation, 'profile'),
          source: UserTaskSource.profileManager,
          summary: 'Saved profile Shop',
          deliver: true,
        ),
      );
      await tester.pump();
      journal.publish(
        const OperatorEvent(
          subject: EventSubject(EventKind.operation, 'other'),
          source: UserTaskSource.profileManager,
          summary: 'Retried load',
        ),
      );
      await tester.pump();

      expect(shown(), ['Saved profile Shop']);
    });

    testWidgets('does not deliver events published before it was built', (
      tester,
    ) async {
      journal.publish(
        const OperatorEvent(
          subject: EventSubject(EventKind.operation, 'profile'),
          source: UserTaskSource.profileManager,
          summary: 'Saved profile Shop',
          deliver: true,
        ),
      );

      await pump(tester);
      await tester.pump();

      expect(shown(), isEmpty);
    });

    // @spec §spec:event-journal — while the window is not in front, an
    // attention event and the end of a run reach the operator with the
    // system alert.
    testWidgets('attracts the operator to an attention event while the '
        'window is behind', (tester) async {
      attention.inFront = false;
      await pump(tester);

      journal.publish(
        OperatorEvent(
          subject: const EventSubject(EventKind.connection),
          source: UserTaskSource.cncConnection,
          summary: 'Connection lost',
          attention: UserTaskFactory.communicationConnectionError('lost'),
        ),
      );
      await tester.pump();

      expect(attention.attracted, 1);
    });

    testWidgets('attracts the operator to the end of a run', (tester) async {
      attention.inFront = false;
      await pump(tester);

      journal.publish(
        const OperatorEvent(
          subject: EventSubject(EventKind.runOutcome),
          source: UserTaskSource.programExecution,
          summary: 'Completed part.ngc',
          deliver: true,
        ),
      );
      await tester.pump();

      expect(attention.attracted, 1);
    });

    testWidgets('leaves the operator alone while the window is in front, '
        'and for activity', (tester) async {
      await pump(tester);
      journal.publish(
        OperatorEvent(
          subject: const EventSubject(EventKind.connection),
          source: UserTaskSource.cncConnection,
          summary: 'Connection lost',
          attention: UserTaskFactory.communicationConnectionError('lost'),
        ),
      );
      await tester.pump();
      attention.inFront = false;
      journal.publish(
        const OperatorEvent(
          subject: EventSubject(EventKind.logCopy),
          source: UserTaskSource.workbench,
          summary: 'Copied 10 log lines',
          deliver: true,
        ),
      );
      await tester.pump();

      expect(attention.attracted, 0);
    });
  });
}

class _FakeAttention implements WindowAttention {
  bool inFront = true;
  int attracted = 0;

  @override
  Future<bool> isInFront() async => inFront;

  @override
  Future<void> attract() async => attracted++;
}
