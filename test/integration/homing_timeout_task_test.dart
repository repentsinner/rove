import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/repositories/user_tasks_repository_impl.dart';

import '../utils/test_mocks.dart';

const _timeout = Duration(seconds: 120);

final _idle = SystemLifecycleState(
  SystemLifecycle.operational(capabilities: const {MachineCapability.canHome}),
);

final _homing = SystemLifecycleState(
  SystemLifecycle.operational(activityState: const ActivityHoming()),
);

final _alarm = SystemLifecycleState(
  SystemLifecycle.operational(
    safetyState: const SafetyAlarm(code: 9),
    capabilities: const {MachineCapability.canHome},
  ),
);

final _disconnected = SystemLifecycleState(SystemLifecycle.disconnected());

final _homed = SystemLifecycleState(
  SystemLifecycle.operational(capabilities: const {MachineCapability.canHome}),
  isHomed: true,
);

/// The homing-timeout task is a condition task (§spec:derived-state): present
/// while a homing attempt is still in progress past its time on an open
/// link, so it clears when the attempt ends. The deadline passing is an
/// event the journal records. The bloc, the task repository and the journal
/// are the real components; the lifecycle cubit is a stand-in that emits
/// real lifecycle states.
void main() {
  late MockHomingUseCase useCase;
  late MockSystemLifecycleCubit lifecycle;
  late StreamController<SystemLifecycleState> lifecycleStates;
  late TestTimerFactory timers;
  late UserTasksRepositoryImpl tasks;
  late EventJournal journal;
  late HomingBloc bloc;

  setUpAll(() => registerFallbackValue(FakeHomingRequest()));

  setUp(() {
    useCase = MockHomingUseCase();
    when(() => useCase.homedTrailsAnswer).thenReturn(true);
    final distributor = MockMessageDistributor();
    when(
      () => distributor.homeCommandAnswers,
    ).thenAnswer((_) => const Stream.empty());
    lifecycle = MockSystemLifecycleCubit();
    lifecycleStates = StreamController.broadcast(sync: true);
    timers = TestTimerFactory();
    tasks = UserTasksRepositoryImpl();
    journal = EventJournal();

    when(() => lifecycle.stream).thenAnswer((_) => lifecycleStates.stream);
    when(() => lifecycle.state).thenReturn(_idle);

    bloc = HomingBloc(
      homingUseCase: useCase,
      systemLifecycleCubit: lifecycle,
      messageDistributor: distributor,
      userTasksRepository: tasks,
      eventJournal: journal,
      timerFactory: timers,
      homingTimeout: _timeout,
    );
  });

  tearDown(() async {
    await bloc.close();
    await lifecycleStates.close();
    await journal.close();
    tasks.dispose();
  });

  Future<void> setLifecycle(SystemLifecycleState state) async {
    when(() => lifecycle.state).thenReturn(state);
    lifecycleStates.add(state);
    await pumpEventQueue();
  }

  /// Leaves a homing attempt past its time with the machine still homing.
  Future<void> timeOutHoming() async {
    await setLifecycle(_homing);
    timers.elapse(_timeout);
    await pumpEventQueue();
  }

  bool hasTimeoutTask() =>
      tasks.getCurrentUserTasks().any((t) => t.id == UserTaskIds.homingTimeout);

  test(
    'an attempt past its time reports the task and stays in progress',
    () async {
      await timeOutHoming();

      expect(hasTimeoutTask(), isTrue);
      expect(
        bloc.state,
        const HomingInProgress(cycleReported: true, pastDeadline: true),
      );
    },
  );

  test('the deadline passing is published to the journal once', () async {
    await timeOutHoming();
    timers.elapse(_timeout);
    await pumpEventQueue();

    final homing = [
      for (final entry in journal.state.entries)
        if (entry.event.source == UserTaskSource.homing) entry.event,
    ];
    expect(homing, hasLength(1));
    expect(homing.single.needsAttention, isFalse);
  });

  test(
    'the task leaves when the late cycle ends with the machine homed',
    () async {
      await timeOutHoming();

      await setLifecycle(_homed);

      expect(hasTimeoutTask(), isFalse);
      expect(bloc.state, const HomingIdle());
    },
  );

  test('the task cannot be dismissed while it holds', () async {
    await timeOutHoming();

    tasks.dismissUserTask(UserTaskIds.homingTimeout);

    expect(hasTimeoutTask(), isTrue);
  });

  test('a clear of the jogging tasks leaves it', () async {
    await timeOutHoming();

    tasks.clearUserTasksBySource(UserTaskSource.jogging);

    expect(hasTimeoutTask(), isTrue);
    expect(tasks.getCurrentUserTasks().single.source, UserTaskSource.homing);
  });

  test('the task stays while the cycle runs on', () async {
    await timeOutHoming();

    await setLifecycle(_homing);

    expect(hasTimeoutTask(), isTrue);
  });

  test('the task leaves when the attempt ends in alarm', () async {
    await timeOutHoming();

    await setLifecycle(_alarm);

    // The alarm's own task names the alarm and its recovery.
    expect(hasTimeoutTask(), isFalse);
  });

  test('the task leaves when the machine homes again', () async {
    await timeOutHoming();
    await setLifecycle(_alarm);

    await setLifecycle(_homing);
    await setLifecycle(_idle);

    expect(hasTimeoutTask(), isFalse);
  });

  test('the task leaves when a requested homing succeeds', () async {
    await timeOutHoming();
    await setLifecycle(_alarm);
    when(() => useCase.execute(any())).thenAnswer(
      (_) async => const Result.success(HomingResult(commandSent: 'Home All')),
    );

    bloc.add(const HomingRequested());
    await pumpEventQueue();

    expect(hasTimeoutTask(), isFalse);
  });

  test('the task leaves when the link closes', () async {
    await timeOutHoming();

    await setLifecycle(_disconnected);

    expect(hasTimeoutTask(), isFalse);
  });

  test('a later connection does not bring the task back', () async {
    await timeOutHoming();
    await setLifecycle(_disconnected);
    expect(bloc.state, const HomingIdle());

    await setLifecycle(_idle);

    expect(hasTimeoutTask(), isFalse);
  });
}
