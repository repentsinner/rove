import 'dart:async';

import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:test/test.dart';

class _MockUserTasksRepository extends Mock implements UserTasksRepository {}

void main() {
  // @spec §spec:user-tasks — the panel combines the condition reporters
  // with the journal's unacknowledged attention events, and acknowledging
  // an event task records the acknowledgement in the journal.
  group('UserTasksCubit', () {
    late _MockUserTasksRepository repository;
    late StreamController<List<UserTask>> conditions;
    var current = <UserTask>[];
    late EventJournal journal;

    void showConditions(List<UserTask> tasks) {
      current = tasks;
      conditions.add(tasks);
    }

    late UserTasksCubit cubit;

    final homingNeeded = UserTask(
      id: 'home_needed',
      type: UserTaskType.guidance,
      source: UserTaskSource.guidance,
      title: 'Home the machine',
      description: 'Home before running.',
      defaultAction: dismissAction,
      createdAt: DateTime(2026, 1, 1, 11),
    );
    final connectionFailed = UserTaskFactory.communicationConnectionError(
      'No controller response',
    );
    final failed = OperatorEvent(
      subject: const EventSubject(EventKind.operation, 'connection'),
      source: UserTaskSource.cncConnection,
      summary: 'Connection failed: no controller response',
      attention: connectionFailed,
    );

    setUp(() async {
      repository = _MockUserTasksRepository();
      conditions = StreamController<List<UserTask>>.broadcast();
      when(
        () => repository.getUserTasksStream(),
      ).thenAnswer((_) => conditions.stream);
      current = [];
      when(() => repository.getCurrentUserTasks()).thenAnswer((_) => current);
      journal = EventJournal(clock: () => DateTime(2026, 1, 1, 12));
      cubit = UserTasksCubit(repository, journal);
      await pumpEventQueue();
    });

    tearDown(() async {
      await cubit.close();
      await journal.close();
      await conditions.close();
    });

    test('shows condition tasks and attention events, errors first', () async {
      showConditions([homingNeeded]);
      journal.publish(failed);
      await pumpEventQueue();

      expect(cubit.state.map((task) => task.id), [
        connectionFailed.id,
        homingNeeded.id,
      ]);
    });

    test('an event task leaves when a later event supersedes it', () async {
      journal.publish(failed);
      await pumpEventQueue();
      journal.publish(
        const OperatorEvent(
          subject: EventSubject(EventKind.operation, 'connection'),
          source: UserTaskSource.cncConnection,
          summary: 'Connected to the controller',
        ),
      );
      await pumpEventQueue();

      expect(cubit.state, isEmpty);
    });

    test('dismissing an event task acknowledges it in the journal', () async {
      journal.publish(failed);
      await pumpEventQueue();

      cubit.dismissTask(connectionFailed.id);
      await pumpEventQueue();

      expect(cubit.state, isEmpty);
      expect(journal.state.entries.single.acknowledged, isTrue);
      verifyNever(() => repository.dismissUserTask(any()));
    });

    test('dismissing a condition task goes to the repository', () async {
      showConditions([homingNeeded]);
      await pumpEventQueue();

      cubit.dismissTask(homingNeeded.id);

      verify(() => repository.dismissUserTask(homingNeeded.id)).called(1);
    });
  });
}
