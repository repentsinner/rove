import 'package:flutter_test/flutter_test.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/repositories/user_tasks_repository_impl.dart';

void main() {
  late UserTasksRepositoryImpl repository;

  setUp(() {
    repository = UserTasksRepositoryImpl();
  });

  tearDown(() {
    repository.dispose();
  });

  group('reportUserTask sets createdAt', () {
    test('stamps createdAt on new task when not already set', () {
      final before = DateTime.now();

      repository.reportUserTask(
        UserTask(
          id: 'test_1',
          type: .error,
          source: .machineState,
          title: 'Test Error',
          description: 'Description',
          defaultAction: dismissAction,
        ),
      );

      final after = DateTime.now();
      final tasks = repository.getCurrentUserTasks();

      expect(tasks, hasLength(1));
      expect(tasks.first.createdAt, isNotNull);
      expect(
        tasks.first.createdAt!.isAfter(before) ||
            tasks.first.createdAt!.isAtSameMomentAs(before),
        isTrue,
      );
      expect(
        tasks.first.createdAt!.isBefore(after) ||
            tasks.first.createdAt!.isAtSameMomentAs(after),
        isTrue,
      );
    });

    test('preserves existing createdAt on task update', () {
      final originalTime = DateTime(2024);
      repository.reportUserTask(
        UserTask(
          id: 'test_1',
          type: .error,
          source: .machineState,
          title: 'Test Error',
          description: 'Description',
          createdAt: originalTime,
          defaultAction: dismissAction,
        ),
      );

      // Report same ID with different content but no createdAt
      repository.reportUserTask(
        UserTask(
          id: 'test_1',
          type: .error,
          source: .machineState,
          title: 'Updated Title',
          description: 'Updated description',
          defaultAction: dismissAction,
        ),
      );

      final tasks = repository.getCurrentUserTasks();
      expect(tasks, hasLength(1));
      expect(tasks.first.createdAt, equals(originalTime));
      expect(tasks.first.title, equals('Updated Title'));
    });
  });

  group('reportUserTask of a task already held', () {
    UserTask task({String title = 'Test Error'}) => UserTask(
      id: 'test_1',
      type: .error,
      source: .machineState,
      title: title,
      description: 'Description',
      defaultAction: dismissAction,
    );

    /// Counts the notifications [body] causes. The stream is synchronous
    /// here, and its first event is the current list.
    Future<int> notificationsDuring(void Function() body) async {
      var notifications = 0;
      final sub = repository.getUserTasksStream().listen((_) {
        notifications++;
      });
      await pumpEventQueue();
      final before = notifications;
      body();
      await pumpEventQueue();
      await sub.cancel();
      return notifications - before;
    }

    test('notifies no one when the task is unchanged', () async {
      // A reporter builds its task without a creation time, and the
      // repository stamps one. The stamp is not a change to the task.
      repository.reportUserTask(task());

      final notifications = await notificationsDuring(
        () => repository.reportUserTask(task()),
      );

      expect(notifications, 0);
    });

    test('notifies when the task changed', () async {
      repository.reportUserTask(task());

      final notifications = await notificationsDuring(
        () => repository.reportUserTask(task(title: 'Updated Title')),
      );

      expect(notifications, 1);
    });
  });

  group('getCurrentUserTasks sort order', () {
    test('sorts by priority descending first', () {
      final t = DateTime(2024);

      repository.reportUserTask(
        UserTask(
          id: 'optional_1',
          type: .guidance,
          source: .fileManager,
          title: 'Optional',
          description: 'Desc',
          createdAt: t,
          defaultAction: dismissAction,
        ),
      );
      repository.reportUserTask(
        UserTask(
          id: 'error_1',
          type: .error,
          source: .machineState,
          title: 'Error',
          description: 'Desc',
          createdAt: t,
          defaultAction: dismissAction,
        ),
      );
      repository.reportUserTask(
        UserTask(
          id: 'required_1',
          type: .warning,
          source: .cncCommunication,
          title: 'Required',
          description: 'Desc',
          createdAt: t,
          defaultAction: dismissAction,
        ),
      );

      final tasks = repository.getCurrentUserTasks();
      expect(tasks[0].type, equals(UserTaskType.error));
      expect(tasks[1].type, equals(UserTaskType.warning));
      expect(tasks[2].type, equals(UserTaskType.guidance));
    });

    test('sorts by createdAt ascending within same priority (FIFO)', () {
      final earlier = DateTime(2024);
      final later = DateTime(2024, 6);

      repository.reportUserTask(
        UserTask(
          id: 'error_later',
          type: .error,
          source: .machineState,
          title: 'Later Error',
          description: 'Desc',
          createdAt: later,
          defaultAction: dismissAction,
        ),
      );
      repository.reportUserTask(
        UserTask(
          id: 'error_earlier',
          type: .error,
          source: .machineState,
          title: 'Earlier Error',
          description: 'Desc',
          createdAt: earlier,
          defaultAction: dismissAction,
        ),
      );

      final tasks = repository.getCurrentUserTasks();
      expect(tasks[0].id, equals('error_earlier'));
      expect(tasks[1].id, equals('error_later'));
    });

    test('sorts by id ascending as tertiary tiebreaker', () {
      final sameTime = DateTime(2024);

      repository.reportUserTask(
        UserTask(
          id: 'error_z',
          type: .error,
          source: .machineState,
          title: 'Z Error',
          description: 'Desc',
          createdAt: sameTime,
          defaultAction: dismissAction,
        ),
      );
      repository.reportUserTask(
        UserTask(
          id: 'error_a',
          type: .error,
          source: .machineState,
          title: 'A Error',
          description: 'Desc',
          createdAt: sameTime,
          defaultAction: dismissAction,
        ),
      );

      final tasks = repository.getCurrentUserTasks();
      expect(tasks[0].id, equals('error_a'));
      expect(tasks[1].id, equals('error_z'));
    });

    test('full three-level sort: priority, createdAt, id', () {
      final t1 = DateTime(2024);
      final t2 = DateTime(2024, 6);

      repository.reportUserTask(
        UserTask(
          id: 'opt_1',
          type: .guidance,
          source: .fileManager,
          title: 'Optional',
          description: 'Desc',
          createdAt: t1,
          defaultAction: dismissAction,
        ),
      );
      repository.reportUserTask(
        UserTask(
          id: 'err_b',
          type: .error,
          source: .machineState,
          title: 'Error B',
          description: 'Desc',
          createdAt: t1,
          defaultAction: dismissAction,
        ),
      );
      repository.reportUserTask(
        UserTask(
          id: 'err_a',
          type: .error,
          source: .machineState,
          title: 'Error A',
          description: 'Desc',
          createdAt: t1,
          defaultAction: dismissAction,
        ),
      );
      repository.reportUserTask(
        UserTask(
          id: 'err_c',
          type: .error,
          source: .machineState,
          title: 'Error C',
          description: 'Desc',
          createdAt: t2,
          defaultAction: dismissAction,
        ),
      );

      final tasks = repository.getCurrentUserTasks();

      // Errors first (priority 3), then optional (priority 1)
      expect(tasks[0].id, equals('err_a')); // same time as err_b, id < err_b
      expect(tasks[1].id, equals('err_b')); // same time as err_a, id > err_a
      expect(tasks[2].id, equals('err_c')); // later time
      expect(tasks[3].id, equals('opt_1')); // lower priority
    });
  });
}
