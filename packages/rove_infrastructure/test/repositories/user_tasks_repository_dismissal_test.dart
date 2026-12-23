import 'package:flutter_test/flutter_test.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/repositories/user_tasks_repository_impl.dart';

UserTask _condition(
  String id, {
  String description = 'Description',
  UserTaskSource source = UserTaskSource.sanityCheck,
}) => UserTask(
  id: id,
  type: .warning,
  source: source,
  title: 'Condition',
  description: description,
  defaultAction: dismissAction,
);

UserTask _event(String id) => UserTask(
  id: id,
  type: .error,
  source: .sanityCheck,
  title: 'Event',
  description: 'Description',
  defaultAction: dismissAction,
);

const _blocking = ValidationError(
  lineIndex: 0,
  commandText: 'G1 X999',
  errorCode: -1,
  severity: ValidationSeverity.blocking,
  stage: ValidationStage.envelope,
);

/// The tasks the factories state the operator may not dismiss.
final _undismissibleTasks = {
  'alarm': UserTaskFactory.stateMachineAlarm(),
  'tool change': UserTaskFactory.programExecutionToolChange(),
  'homing timeout': UserTaskFactory.homingTimeout(),
  'completion timeout': UserTaskFactory.executionCompletionTimeout(),
  'stale transport': UserTaskFactory.transportStale(),
  'envelope violation': UserTaskFactory.validationEnvelopeViolation(
    violations: const [_blocking],
  ),
  'blocking controller validation': UserTaskFactory.validationParserError(
    errors: const [_blocking],
  ),
};

/// The dismissal rule the repository holds for every reporter
/// (§spec:user-tasks "Dismissal").
void main() {
  late UserTasksRepositoryImpl repository;

  List<String> ids() =>
      repository.getCurrentUserTasks().map((task) => task.id).toList();

  /// Counts the notifications [body] causes. The first event of the
  /// stream is the current list, and is not counted.
  Future<int> notificationsDuring(void Function() body) async {
    var notifications = 0;
    final subscription = repository.getUserTasksStream().listen((_) {
      notifications++;
    });
    await pumpEventQueue();
    final before = notifications;
    body();
    await pumpEventQueue();
    await subscription.cancel();
    return notifications - before;
  }

  setUp(() => repository = UserTasksRepositoryImpl());
  tearDown(() => repository.dispose());

  group('replaceConditionTasks', () {
    test('adds the tasks handed over and removes the ones left out', () async {
      final added = await notificationsDuring(
        () => repository.replaceConditionTasks(.sanityCheck, [
          _condition('a'),
          _condition('b'),
        ]),
      );
      expect(ids(), ['a', 'b']);
      expect(added, 1);

      final removed = await notificationsDuring(
        () => repository.replaceConditionTasks(.sanityCheck, [_condition('b')]),
      );
      expect(ids(), ['b']);
      expect(removed, 1);
    });

    test(
      'updates a task whose content changed and keeps its createdAt',
      () async {
        repository.replaceConditionTasks(.sanityCheck, [_condition('a')]);
        final created = repository.getCurrentUserTasks().single.createdAt;

        final notifications = await notificationsDuring(
          () => repository.replaceConditionTasks(.sanityCheck, [
            _condition('a', description: 'Changed'),
          ]),
        );

        final task = repository.getCurrentUserTasks().single;
        expect(task.description, 'Changed');
        expect(created, isNotNull);
        expect(task.createdAt, created);
        expect(notifications, 1);
      },
    );

    test('leaves the condition tasks of another source', () {
      repository.replaceConditionTasks(.sanityCheck, [_condition('a')]);
      repository.replaceConditionTasks(.guidance, [
        _condition('g', source: .guidance),
      ]);

      repository.replaceConditionTasks(.guidance, const []);

      expect(ids(), ['a']);
    });

    test('leaves the event tasks of its own source', () {
      repository.reportUserTask(_event('failed'));
      repository.replaceConditionTasks(.sanityCheck, [_condition('a')]);

      repository.replaceConditionTasks(.sanityCheck, const []);

      expect(ids(), ['failed']);
    });

    test('notifies no one when the same set is handed over again', () async {
      repository.replaceConditionTasks(.sanityCheck, [_condition('a')]);

      final notifications = await notificationsDuring(
        () => repository.replaceConditionTasks(.sanityCheck, [_condition('a')]),
      );

      expect(notifications, 0);
    });

    test('is not undone by a clear of the source or of the id', () async {
      repository.replaceConditionTasks(.sanityCheck, [_condition('a')]);

      final notifications = await notificationsDuring(() {
        repository.clearUserTasksBySource(.sanityCheck);
        repository.clearUserTask('a');
      });

      expect(ids(), ['a']);
      expect(notifications, 0);
    });
  });

  group('an id that arrives as an event and as a condition', () {
    test('ignores an event report while the condition holds', () async {
      repository.replaceConditionTasks(.sanityCheck, [_condition('a')]);

      final notifications = await notificationsDuring(
        () => repository.reportUserTask(_event('a')),
      );

      expect(repository.getCurrentUserTasks().single.title, 'Condition');
      expect(notifications, 0);

      // The task is still the reporter's to end.
      repository.replaceConditionTasks(.sanityCheck, const []);
      expect(ids(), isEmpty);
    });

    test('takes an event task over when its id is handed over', () {
      repository.reportUserTask(_event('a'));
      final created = repository.getCurrentUserTasks().single.createdAt;

      repository.replaceConditionTasks(.sanityCheck, [_condition('a')]);

      final task = repository.getCurrentUserTasks().single;
      expect(task.title, 'Condition');
      expect(task.createdAt, created);

      repository.clearUserTask('a');
      expect(ids(), ['a']);
      repository.replaceConditionTasks(.sanityCheck, const []);
      expect(ids(), isEmpty);
    });

    test('accepts an event report once the condition has ended', () {
      repository.replaceConditionTasks(.sanityCheck, [_condition('a')]);
      repository.replaceConditionTasks(.sanityCheck, const []);

      repository.reportUserTask(_event('a'));

      expect(repository.getCurrentUserTasks().single.title, 'Event');
    });
  });

  group('dismissUserTask', () {
    test('hides the occurrence', () async {
      repository.replaceConditionTasks(.sanityCheck, [
        _condition('a'),
        _condition('b'),
      ]);

      final notifications = await notificationsDuring(() {
        repository.dismissUserTask('a');
        repository.dismissUserTask('a');
      });

      expect(ids(), ['b']);
      expect(repository.userTaskCounts['warnings'], 1);
      expect(notifications, 1);
    });

    test('keeps the occurrence hidden while it is handed over again', () async {
      repository.replaceConditionTasks(.sanityCheck, [_condition('a')]);
      repository.dismissUserTask('a');

      final notifications = await notificationsDuring(() {
        for (var i = 0; i < 3; i++) {
          repository.replaceConditionTasks(.sanityCheck, [_condition('a')]);
        }
      });

      expect(ids(), isEmpty);
      expect(repository.hasUserTasks, isFalse);
      expect(notifications, 0);
    });

    test('ignores the createdAt of a task handed over', () {
      repository.replaceConditionTasks(.sanityCheck, [_condition('a')]);
      repository.dismissUserTask('a');

      repository.replaceConditionTasks(.sanityCheck, [
        _condition('a').copyWith(createdAt: DateTime(2024)),
      ]);

      expect(ids(), isEmpty);
    });

    test(
      'shows the task again when its condition ends and holds again',
      () async {
        repository.replaceConditionTasks(.sanityCheck, [_condition('a')]);
        repository.dismissUserTask('a');

        final ended = await notificationsDuring(
          () => repository.replaceConditionTasks(.sanityCheck, const []),
        );
        expect(ids(), isEmpty);
        expect(ended, 0);

        final holdsAgain = await notificationsDuring(
          () =>
              repository.replaceConditionTasks(.sanityCheck, [_condition('a')]),
        );
        expect(ids(), ['a']);
        expect(holdsAgain, 1);
      },
    );

    test('shows the task again when its content changes', () async {
      repository.replaceConditionTasks(.sanityCheck, [_condition('a')]);
      repository.dismissUserTask('a');

      final notifications = await notificationsDuring(
        () => repository.replaceConditionTasks(.sanityCheck, [
          _condition('a', description: 'Changed'),
        ]),
      );

      expect(repository.getCurrentUserTasks().single.description, 'Changed');
      expect(notifications, 1);
    });

    test('does not hide the earlier content when it comes back', () {
      repository.replaceConditionTasks(.sanityCheck, [_condition('a')]);
      repository.dismissUserTask('a');
      repository.replaceConditionTasks(.sanityCheck, [
        _condition('a', description: 'Changed'),
      ]);

      repository.replaceConditionTasks(.sanityCheck, [_condition('a')]);

      expect(ids(), ['a']);
    });

    test('shows the task again under a different session', () async {
      void handOver({required bool operational}) =>
          repository.replaceConditionTasks(.sanityCheck, [
            _condition('a'),
          ], session: operational);

      handOver(operational: false);
      repository.dismissUserTask('a');

      final sameSession = await notificationsDuring(
        () => handOver(operational: false),
      );
      expect(ids(), isEmpty);
      expect(sameSession, 0);

      final laterConnection = await notificationsDuring(
        () => handOver(operational: true),
      );
      expect(ids(), ['a']);
      expect(laterConnection, 1);
    });

    test('holds a dismissal made under the session in hand', () {
      void handOver({required bool operational}) =>
          repository.replaceConditionTasks(.sanityCheck, [
            _condition('a'),
          ], session: operational);

      handOver(operational: false);
      handOver(operational: true);
      repository.dismissUserTask('a');

      handOver(operational: true);

      expect(ids(), isEmpty);
    });

    test('is not persisted: a second repository shows the condition', () {
      repository.replaceConditionTasks(.sanityCheck, [_condition('a')]);
      repository.dismissUserTask('a');

      final restarted = UserTasksRepositoryImpl();
      addTearDown(restarted.dispose);
      restarted.replaceConditionTasks(.sanityCheck, [_condition('a')]);

      expect(restarted.getCurrentUserTasks().single.id, 'a');
    });

    test('removes an event task, which does not return', () async {
      repository.reportUserTask(_event('failed'));

      final notifications = await notificationsDuring(
        () => repository.dismissUserTask('failed'),
      );
      repository.replaceConditionTasks(.sanityCheck, const []);

      expect(ids(), isEmpty);
      expect(notifications, 1);
    });

    test('shows an event task that is reported again', () {
      repository.reportUserTask(_event('failed'));
      repository.dismissUserTask('failed');

      repository.reportUserTask(_event('failed'));

      expect(ids(), ['failed']);
    });
  });

  group('a task its factory states is not dismissible', () {
    for (final MapEntry(key: name, value: task)
        in _undismissibleTasks.entries) {
      test('the $name task stays in view as a condition', () async {
        repository.replaceConditionTasks(task.source, [task]);

        final notifications = await notificationsDuring(
          () => repository.dismissUserTask(task.id),
        );

        expect(ids(), [task.id]);
        expect(notifications, 0);
      });
    }

    test('stays in view as an event', () {
      final task = UserTaskFactory.transportStale();
      repository.reportUserTask(task);

      repository.dismissUserTask(task.id);

      expect(ids(), [task.id]);
    });
  });
}
