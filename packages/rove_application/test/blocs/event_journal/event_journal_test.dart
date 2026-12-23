import 'package:logging/logging.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

void main() {
  final connectionFailed = UserTaskFactory.communicationConnectionError(
    'No controller response',
  );

  OperatorEvent failed() => OperatorEvent(
    subject: const EventSubject(EventKind.connection),
    source: UserTaskSource.cncConnection,
    summary: 'Connection failed: no controller response',
    attention: connectionFailed,
  );

  const connected = OperatorEvent(
    subject: EventSubject(EventKind.connection),
    source: UserTaskSource.cncConnection,
    summary: 'Connected to the controller',
  );

  // @spec §spec:event-journal — the journal records each event once, with
  // the time it was published, and logs one line for it.
  group('EventJournal', () {
    late DateTime now;
    late EventJournal journal;

    setUp(() {
      now = DateTime(2026, 1, 1, 12);
      journal = EventJournal(clock: () => now);
    });

    tearDown(() => journal.close());

    test('records an event with the time it was published', () {
      journal.publish(failed());

      expect(journal.state.entries.single.event, failed());
      expect(journal.state.entries.single.time, now);
      expect(journal.state.entries.single.acknowledged, isFalse);
    });

    test('keeps every event, newest last', () {
      journal.publish(failed());
      now = now.add(const Duration(seconds: 5));
      journal.publish(connected);

      expect(journal.state.entries.map((entry) => entry.event), [
        failed(),
        connected,
      ]);
    });

    test('logs one line per event, naming its subject and source', () async {
      final records = <LogRecord>[];
      final previous = hierarchicalLoggingEnabled;
      hierarchicalLoggingEnabled = true;
      final logger = Logger('EventJournal')..level = Level.ALL;
      final subscription = logger.onRecord.listen(records.add);
      addTearDown(() async {
        await subscription.cancel();
        hierarchicalLoggingEnabled = previous;
      });

      journal.publish(failed());
      journal.publish(connected);

      expect(records, hasLength(2));
      expect(records.first.level, Level.SEVERE);
      expect(records.first.message, contains('subject=connection'));
      expect(records.first.message, contains('source=cncConnection'));
      expect(records.last.level, Level.INFO);
    });

    test('logs an event that asks nothing at the severity it states', () async {
      final records = <LogRecord>[];
      final previous = hierarchicalLoggingEnabled;
      hierarchicalLoggingEnabled = true;
      final logger = Logger('EventJournal')..level = Level.ALL;
      final subscription = logger.onRecord.listen(records.add);
      addTearDown(() async {
        await subscription.cancel();
        hierarchicalLoggingEnabled = previous;
      });

      journal.publish(
        const OperatorEvent(
          subject: EventSubject(EventKind.operation, 'jog'),
          source: UserTaskSource.jogging,
          summary: 'Jog refused at the limit',
          severity: UserTaskType.warning,
        ),
      );

      expect(records.single.level, Level.WARNING);
    });

    test('an acknowledgement marks the event it names', () {
      journal.publish(failed());

      journal.acknowledge(connectionFailed.id);

      expect(journal.state.entries.single.acknowledged, isTrue);
    });

    test('a supersession publishes under the held event\'s subject', () {
      journal.publish(failed());

      journal.supersedeTask(
        connectionFailed.id,
        source: UserTaskSource.cncConnection,
        summary: 'Retried the connection',
      );

      expect(journal.state.entries, hasLength(2));
      expect(
        journal.state.entries.last.event.subject,
        const EventSubject(EventKind.connection),
      );
      expect(journal.state.entries.last.event.needsAttention, isFalse);
      expect(attentionTasks(journal.state.entries), isEmpty);
    });

    test('a supersession with no held event publishes nothing', () {
      journal.supersedeTask(
        connectionFailed.id,
        source: UserTaskSource.cncConnection,
        summary: 'Retried the connection',
      );
      journal.publish(failed());
      journal.acknowledge(connectionFailed.id);
      journal.supersedeTask(
        connectionFailed.id,
        source: UserTaskSource.cncConnection,
        summary: 'Retried the connection',
      );

      expect(journal.state.entries, hasLength(1));
    });

    test('a subject supersession publishes only while it holds a task', () {
      journal.supersedeSubject(
        const EventSubject(EventKind.connection),
        source: UserTaskSource.cncConnection,
        summary: 'Nothing to close',
      );
      journal.publish(failed());
      journal.supersedeSubject(
        const EventSubject(EventKind.connection),
        source: UserTaskSource.cncConnection,
        summary: 'Closed the failure',
      );

      expect(journal.state.entries, hasLength(2));
      expect(attentionTasks(journal.state.entries), isEmpty);
    });

    test('an acknowledgement of an unknown task changes nothing', () {
      journal.publish(failed());
      final before = journal.state;

      journal.acknowledge('no_such_task');

      expect(journal.state, before);
    });
  });

  // @spec §spec:derived-state — an event task is derived from the journal:
  // present while its attention event is unacknowledged and no later event
  // of the same subject supersedes it.
  group('attentionTasks', () {
    final at = DateTime(2026, 1, 1, 12);

    JournalEntry entry(
      OperatorEvent event, {
      int second = 0,
      bool acknowledged = false,
    }) => JournalEntry(
      event: event,
      time: at.add(Duration(seconds: second)),
      acknowledged: acknowledged,
    );

    test('shows an unacknowledged attention event, stamped with its time', () {
      final tasks = attentionTasks([entry(failed(), second: 3)]);

      expect(tasks.single.id, connectionFailed.id);
      expect(tasks.single.createdAt, at.add(const Duration(seconds: 3)));
    });

    test('shows nothing for an event that asks no attention', () {
      expect(attentionTasks([entry(connected)]), isEmpty);
    });

    test('shows nothing once the operator acknowledges it', () {
      expect(attentionTasks([entry(failed(), acknowledged: true)]), isEmpty);
    });

    test('a later event of the same subject supersedes it', () {
      final tasks = attentionTasks([
        entry(failed()),
        entry(connected, second: 1),
      ]);

      expect(tasks, isEmpty);
    });

    test('attention events of one subject accumulate until one that asks '
        'nothing closes them', () {
      final refused = UserTaskFactory.joggingDiscreteOperationFailed('one');
      final streaming = UserTaskFactory.joggingHomingFailed('two');
      OperatorEvent run(UserTask? task) => OperatorEvent(
        subject: const EventSubject(EventKind.operation, 'run'),
        source: UserTaskSource.programExecution,
        summary: 'run event',
        attention: task,
      );

      final both = attentionTasks([
        entry(run(refused)),
        entry(run(streaming), second: 1),
      ]);
      final closed = attentionTasks([
        entry(run(refused)),
        entry(run(streaming), second: 1),
        entry(run(null), second: 2),
      ]);

      expect(both.map((task) => task.id), [refused.id, streaming.id]);
      expect(closed, isEmpty);
    });

    test('a re-report of a task replaces the earlier one', () {
      final first = UserTaskFactory.communicationConnectionError('first');
      final second = UserTaskFactory.communicationConnectionError('second');
      OperatorEvent failure(UserTask task) => OperatorEvent(
        subject: const EventSubject(EventKind.connection),
        source: UserTaskSource.cncConnection,
        summary: 'failed',
        attention: task,
      );

      final tasks = attentionTasks([
        entry(failure(first)),
        entry(failure(second), second: 1),
      ]);

      expect(tasks.single.description, second.description);
    });

    test('repeats of a task show once, with their count and the latest '
        'time', () {
      final refused = UserTaskFactory.joggingDiscreteOperationFailed('limit');
      OperatorEvent jog() => OperatorEvent(
        subject: EventSubject(EventKind.operation, refused.id),
        source: UserTaskSource.jogging,
        summary: 'Jog refused',
        attention: refused,
      );

      final tasks = attentionTasks([
        entry(jog()),
        entry(jog(), second: 4),
        entry(jog(), second: 9),
      ]);

      expect(tasks.single.occurrences, 3);
      expect(tasks.single.createdAt, at.add(const Duration(seconds: 9)));
    });

    test('a repeat after an acknowledgement counts from one again', () {
      final refused = UserTaskFactory.joggingDiscreteOperationFailed('limit');
      OperatorEvent jog() => OperatorEvent(
        subject: EventSubject(EventKind.operation, refused.id),
        source: UserTaskSource.jogging,
        summary: 'Jog refused',
        attention: refused,
      );

      final tasks = attentionTasks([
        entry(jog(), acknowledged: true),
        entry(jog(), second: 1, acknowledged: true),
        entry(jog(), second: 2),
      ]);

      expect(tasks.single.occurrences, 1);
    });

    test('a later event of another subject does not', () {
      const other = OperatorEvent(
        subject: EventSubject(EventKind.operation, 'file'),
        source: UserTaskSource.fileManager,
        summary: 'Loaded part.ngc',
      );

      final tasks = attentionTasks([entry(failed()), entry(other, second: 1)]);

      expect(tasks.single.id, connectionFailed.id);
    });
  });
}
