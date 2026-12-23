import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:test/test.dart';

void main() {
  OperatorEvent event(UserTaskSource source, String summary) => OperatorEvent(
    subject: EventSubject(EventKind.operation, summary),
    source: source,
    summary: summary,
  );

  // @spec §spec:event-journal — the History panel lists the journal's
  // events newest first, filtered by Machine, Run and Application.
  group('historyCategoryOf', () {
    test('sorts each source into one category', () {
      expect(
        historyCategoryOf(UserTaskSource.cncConnection),
        HistoryCategory.machine,
      );
      expect(historyCategoryOf(UserTaskSource.homing), HistoryCategory.machine);
      expect(
        historyCategoryOf(UserTaskSource.jogging),
        HistoryCategory.machine,
      );
      expect(
        historyCategoryOf(UserTaskSource.programExecution),
        HistoryCategory.run,
      );
      expect(
        historyCategoryOf(UserTaskSource.programValidation),
        HistoryCategory.run,
      );
      expect(
        historyCategoryOf(UserTaskSource.fileManager),
        HistoryCategory.application,
      );
      expect(
        historyCategoryOf(UserTaskSource.profileManager),
        HistoryCategory.application,
      );
    });

    test('gives every source a category', () {
      for (final source in UserTaskSource.values) {
        expect(HistoryCategory.values, contains(historyCategoryOf(source)));
      }
    });
  });

  group('HistoryViewCubit', () {
    late DateTime now;
    late EventJournal journal;
    late HistoryViewCubit history;

    setUp(() {
      now = DateTime(2026, 1, 1, 12);
      journal = EventJournal(clock: () => now);
      history = HistoryViewCubit(journal);
    });

    tearDown(() async {
      await history.close();
      await journal.close();
    });

    Future<void> publish(UserTaskSource source, String summary) async {
      journal.publish(event(source, summary));
      now = now.add(const Duration(seconds: 1));
      await pumpEventQueue();
    }

    test('lists the events newest first, with all categories shown', () async {
      await publish(UserTaskSource.cncConnection, 'Connected');
      await publish(UserTaskSource.fileManager, 'Loaded part.ngc');

      expect(history.state.filter, HistoryCategory.values.toSet());
      expect(history.state.rows.map((row) => row.summary), [
        'Loaded part.ngc',
        'Connected',
      ]);
      expect(history.state.rows.first.time, DateTime(2026, 1, 1, 12, 0, 1));
    });

    test('lists events the journal held before the view was built', () async {
      await publish(UserTaskSource.cncConnection, 'Connected');
      final late = HistoryViewCubit(journal);
      addTearDown(late.close);

      expect(late.state.rows.single.summary, 'Connected');
    });

    test('hides a category the operator turns off', () async {
      await publish(UserTaskSource.cncConnection, 'Connected');
      await publish(UserTaskSource.programExecution, 'Started another run');

      history.toggle(HistoryCategory.machine);

      expect(history.state.rows.map((row) => row.summary), [
        'Started another run',
      ]);
      expect(history.state.filter, {
        HistoryCategory.run,
        HistoryCategory.application,
      });
    });

    test(
      'shows the category again when the operator turns it back on',
      () async {
        await publish(UserTaskSource.cncConnection, 'Connected');
        history
          ..toggle(HistoryCategory.machine)
          ..toggle(HistoryCategory.machine);

        expect(history.state.rows, hasLength(1));
      },
    );

    test('marks an event that asked for attention', () async {
      journal.publish(
        OperatorEvent(
          subject: const EventSubject(EventKind.operation, 'connection'),
          source: UserTaskSource.cncConnection,
          summary: 'Connection failed',
          attention: UserTaskFactory.communicationConnectionError('refused'),
        ),
      );
      await pumpEventQueue();

      expect(history.state.rows.single.askedForAttention, isTrue);
    });
  });
}
