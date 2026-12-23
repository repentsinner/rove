import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/use_cases/homing_use_case.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class MockHomingUseCase extends Mock implements HomingUseCase {}

class MockSystemLifecycleCubit extends Mock implements SystemLifecycleCubit {
  final _controller = StreamController<SystemLifecycleState>.broadcast();

  @override
  Stream<SystemLifecycleState> get stream => _controller.stream;

  void emitLifecycleState(SystemLifecycleState newState) {
    when(() => state).thenReturn(newState);
    _controller.add(newState);
  }

  Future<void> dispose() async => _controller.close();
}

class MockUserTasksRepository extends Mock implements UserTasksRepository {}

/// A distributor whose home-command answers a test delivers.
class FakeHomeAnswers extends Mock implements MessageDistributor {
  final _answers = StreamController<HomeCommandAnswered>.broadcast();

  @override
  Stream<HomeCommandAnswered> get homeCommandAnswers => _answers.stream;

  void deliver(HomeCommandAnswered answer) => _answers.add(answer);

  Future<void> dispose() => _answers.close();
}

class FakeHomingRequest extends Fake implements HomingRequest {}

/// The number of the first attempt a bloc requests.
const int _firstAttempt = 1;

/// The number of an attempt a test starts the bloc in.
const int _seededAttempt = 7;

void main() {
  setUpAll(() {
    registerFallbackValue(FakeHomingRequest());
    registerFallbackValue(<UserTask>[]);
    registerFallbackValue(
      UserTask(
        id: 'test',
        type: .warning,
        source: .jogging,
        title: 'test',
        description: 'test',
        defaultAction: dismissAction,
      ),
    );
  });

  group('HomingBloc', () {
    late MockHomingUseCase mockHomingUseCase;
    late MockSystemLifecycleCubit mockLifecycleCubit;
    late MockUserTasksRepository mockUserTasksRepository;
    late EventJournal journal;

    /// The tasks the bloc published for the operator to review, oldest first.
    List<UserTask> reported() => [
      for (final entry in journal.state.entries) ?entry.event.attention,
    ];
    late FakeHomeAnswers homeAnswers;

    setUp(() {
      homeAnswers = FakeHomeAnswers();
      mockHomingUseCase = MockHomingUseCase();
      when(() => mockHomingUseCase.homedTrailsAnswer).thenReturn(true);
      mockLifecycleCubit = MockSystemLifecycleCubit();
      mockUserTasksRepository = MockUserTasksRepository();
      journal = EventJournal();
      addTearDown(journal.close);
    });

    tearDown(() async {
      await mockLifecycleCubit.dispose();
      await homeAnswers.dispose();
    });

    HomingBloc buildBloc() => HomingBloc(
      homingUseCase: mockHomingUseCase,
      systemLifecycleCubit: mockLifecycleCubit,
      messageDistributor: homeAnswers,
      userTasksRepository: mockUserTasksRepository,
      eventJournal: journal,
    );

    test('initial state is HomingIdle', () {
      when(() => mockLifecycleCubit.state).thenReturn(
        SystemLifecycleState(
          SystemLifecycle.operational(
            capabilities: const {
              MachineCapability.canJog,
              MachineCapability.canRunProgram,
              MachineCapability.canMdi,
              MachineCapability.canHome,
              MachineCapability.canOverrideFeed,
              MachineCapability.canOverrideRapid,
              MachineCapability.canOverrideSpindle,
            },
          ),
        ),
      );
      final bloc = buildBloc();
      expect(bloc.state, isA<HomingIdle>());
      bloc.close();
    });

    group('HomingRequested', () {
      blocTest<HomingBloc, HomingState>(
        'stays in progress after the send, because the cycle has not run',
        setUp: () {
          when(() => mockLifecycleCubit.state).thenReturn(
            SystemLifecycleState(
              SystemLifecycle.operational(
                capabilities: const {
                  MachineCapability.canJog,
                  MachineCapability.canRunProgram,
                  MachineCapability.canMdi,
                  MachineCapability.canHome,
                  MachineCapability.canOverrideFeed,
                  MachineCapability.canOverrideRapid,
                  MachineCapability.canOverrideSpindle,
                },
              ),
            ),
          );
          when(() => mockHomingUseCase.execute(any())).thenAnswer(
            (_) async =>
                const Result.success(HomingResult(commandSent: 'Home All')),
          );
        },
        build: buildBloc,
        act: (bloc) => bloc.add(const HomingRequested()),
        expect: () => [const HomingInProgress(attempt: _firstAttempt)],
      );

      blocTest<HomingBloc, HomingState>(
        'emits nothing when canHome is false (running)',
        setUp: () {
          when(() => mockLifecycleCubit.state).thenReturn(
            SystemLifecycleState(
              SystemLifecycle.operational(
                activityState: const ActivityExecuting(
                  context: ExecutionContext.program,
                ),
              ),
            ),
          );
        },
        build: buildBloc,
        act: (bloc) => bloc.add(const HomingRequested()),
        expect: () => <HomingState>[],
        verify: (_) {
          verifyNever(() => mockHomingUseCase.execute(any()));
        },
      );

      blocTest<HomingBloc, HomingState>(
        'emits nothing when disconnected',
        setUp: () {
          when(
            () => mockLifecycleCubit.state,
          ).thenReturn(SystemLifecycleState(SystemLifecycle.disconnected()));
        },
        build: buildBloc,
        act: (bloc) => bloc.add(const HomingRequested()),
        expect: () => <HomingState>[],
        verify: (_) {
          verifyNever(() => mockHomingUseCase.execute(any()));
        },
      );

      blocTest<HomingBloc, HomingState>(
        'allows homing from alarm state',
        setUp: () {
          when(() => mockLifecycleCubit.state).thenReturn(
            SystemLifecycleState(
              SystemLifecycle.operational(
                safetyState: const SafetyAlarm(),
                capabilities: const {
                  MachineCapability.canClearAlarm,
                  MachineCapability.canHome,
                },
              ),
            ),
          );
          when(() => mockHomingUseCase.execute(any())).thenAnswer(
            (_) async =>
                const Result.success(HomingResult(commandSent: 'Home All')),
          );
        },
        build: buildBloc,
        act: (bloc) => bloc.add(const HomingRequested()),
        expect: () => [const HomingInProgress(attempt: _firstAttempt)],
      );

      // The request and the homing control read one predicate
      // (HomingPolicy.canHome).
      blocTest<HomingBloc, HomingState>(
        'allows homing while initializing in alarm',
        setUp: () {
          when(() => mockLifecycleCubit.state).thenReturn(
            SystemLifecycleState(
              SystemLifecycle.initializing(),
              lastKnownSafetyState: const SafetyAlarm(code: 11),
            ),
          );
          when(() => mockHomingUseCase.execute(any())).thenAnswer(
            (_) async =>
                const Result.success(HomingResult(commandSent: 'Home All')),
          );
        },
        build: buildBloc,
        act: (bloc) => bloc.add(const HomingRequested()),
        expect: () => [const HomingInProgress(attempt: _firstAttempt)],
      );

      blocTest<HomingBloc, HomingState>(
        'refuses homing while initializing without an alarm',
        setUp: () {
          when(() => mockLifecycleCubit.state).thenReturn(
            SystemLifecycleState(
              SystemLifecycle.initializing(),
              lastKnownSafetyState: const SafetyOk(),
            ),
          );
        },
        build: buildBloc,
        act: (bloc) => bloc.add(const HomingRequested()),
        expect: () => <HomingState>[],
        verify: (_) {
          verifyNever(() => mockHomingUseCase.execute(any()));
        },
      );

      blocTest<HomingBloc, HomingState>(
        'emits [InProgress, Failed, Idle] on use case failure',
        setUp: () {
          when(() => mockLifecycleCubit.state).thenReturn(
            SystemLifecycleState(
              SystemLifecycle.operational(
                capabilities: const {
                  MachineCapability.canJog,
                  MachineCapability.canRunProgram,
                  MachineCapability.canMdi,
                  MachineCapability.canHome,
                  MachineCapability.canOverrideFeed,
                  MachineCapability.canOverrideRapid,
                  MachineCapability.canOverrideSpindle,
                },
              ),
            ),
          );
          when(() => mockHomingUseCase.execute(any())).thenAnswer(
            (_) async => const Result.failure(
              HomingError(type: .communicationFailed, message: 'Send failed'),
            ),
          );
        },
        build: buildBloc,
        act: (bloc) => bloc.add(const HomingRequested()),
        expect: () => [
          isA<HomingInProgress>(),
          isA<HomingFailed>().having(
            (s) => s.message,
            'message',
            'Send failed',
          ),
          isA<HomingIdle>(),
        ],
        verify: (_) {
          expect(reported(), hasLength(1));
        },
      );
    });

    group('transition table audit', () {
      /// @spec §spec:fsm-type-safety — Exhaustive sealed-type transition validation
      test('valid transitions match spec', () {
        const idle = HomingIdle();
        const inProgress = HomingInProgress();
        const cycleReported = HomingInProgress(cycleReported: true);
        const completed = HomingCompleted();
        const failed = HomingFailed(message: 'test');

        // Idle -> InProgress
        expect(HomingBloc.isValidTransition(idle, inProgress), isTrue);
        expect(HomingBloc.isValidTransition(idle, completed), isFalse);

        // InProgress -> InProgress (cycle reported), Completed, Failed, Idle
        expect(HomingBloc.isValidTransition(inProgress, cycleReported), isTrue);
        expect(HomingBloc.isValidTransition(inProgress, completed), isTrue);
        expect(HomingBloc.isValidTransition(inProgress, failed), isTrue);
        expect(HomingBloc.isValidTransition(inProgress, idle), isTrue);

        // Completed -> Idle
        expect(HomingBloc.isValidTransition(completed, idle), isTrue);
        expect(HomingBloc.isValidTransition(completed, inProgress), isFalse);

        // Failed -> Idle
        expect(HomingBloc.isValidTransition(failed, idle), isTrue);
        expect(HomingBloc.isValidTransition(failed, inProgress), isFalse);
      });
    });

    group('how the attempt ends', () {
      final idle = SystemLifecycleState(
        SystemLifecycle.operational(
          capabilities: const {MachineCapability.canHome},
        ),
        isHomed: false,
      );

      blocTest<HomingBloc, HomingState>(
        "a refused home fails the request with the controller's reason",
        setUp: () {
          when(() => mockLifecycleCubit.state).thenReturn(idle);
        },
        build: buildBloc,
        seed: () => const HomingInProgress(attempt: _seededAttempt),
        act: (_) => homeAnswers.deliver(
          const HomeCommandAnswered(
            accepted: false,
            code: 5,
            reason: 'Homing is not enabled.',
            attempt: _seededAttempt,
          ),
        ),
        expect: () => [
          const HomingFailed(message: 'Homing is not enabled.'),
          const HomingIdle(),
        ],
        verify: (_) {
          final task = reported().single;
          expect(task.id, UserTaskIds.joggingHomingFailed);
        },
      );

      blocTest<HomingBloc, HomingState>(
        'where the homed flag does not trail the answer, an idle machine '
        'reported unhomed after the cycle has failed to home',
        setUp: () {
          when(() => mockHomingUseCase.homedTrailsAnswer).thenReturn(false);
          when(() => mockLifecycleCubit.state).thenReturn(
            SystemLifecycleState(
              SystemLifecycle.operational(
                activityState: const ActivityHoming(),
              ),
              isHomed: false,
            ),
          );
        },
        build: buildBloc,
        seed: () => const HomingInProgress(cycleReported: true),
        act: (_) => mockLifecycleCubit.emitLifecycleState(idle),
        expect: () => [
          const HomingFailed(
            message: 'The controller reports the machine not homed',
          ),
          const HomingIdle(),
        ],
      );

      blocTest<HomingBloc, HomingState>(
        'where the homed flag trails the answer, the attempt waits for it '
        'after the idle',
        setUp: () {
          when(() => mockLifecycleCubit.state).thenReturn(
            SystemLifecycleState(
              SystemLifecycle.operational(
                activityState: const ActivityHoming(),
              ),
              isHomed: false,
            ),
          );
        },
        build: buildBloc,
        seed: () => const HomingInProgress(
          cycleReported: true,
          attempt: _seededAttempt,
        ),
        act: (_) async {
          mockLifecycleCubit.emitLifecycleState(idle);
          await pumpEventQueue();
          homeAnswers.deliver(
            const HomeCommandAnswered(accepted: true, attempt: _seededAttempt),
          );
          await pumpEventQueue();
          mockLifecycleCubit.emitLifecycleState(
            SystemLifecycleState(idle.lifecycle, isHomed: true),
          );
        },
        expect: () => [
          const HomingInProgress(
            cycleReported: true,
            answer: HomeAnswer.accepted,
            attempt: _seededAttempt,
          ),
          const HomingCompleted(),
          const HomingIdle(),
        ],
      );

      // LinuxCNC's bridge answers after the snapshot that shows the
      // outcome. A machine already at its switches homes between two
      // snapshots, so no report shows the cycle (§spec:homing).
      blocTest<HomingBloc, HomingState>(
        'where the homed flag does not trail the answer, an accepted home '
        'with the machine idle and homed completes with no cycle seen',
        setUp: () {
          when(() => mockHomingUseCase.homedTrailsAnswer).thenReturn(false);
          when(
            () => mockLifecycleCubit.state,
          ).thenReturn(SystemLifecycleState(idle.lifecycle, isHomed: true));
        },
        build: buildBloc,
        seed: () => const HomingInProgress(attempt: _seededAttempt),
        act: (_) => homeAnswers.deliver(
          const HomeCommandAnswered(accepted: true, attempt: _seededAttempt),
        ),
        expect: () => [const HomingCompleted(), const HomingIdle()],
        verify: (_) {
          expect(reported(), isEmpty);
        },
      );

      blocTest<HomingBloc, HomingState>(
        'where the homed flag does not trail the answer, an accepted home '
        'with the machine idle and unhomed has failed to home',
        setUp: () {
          when(() => mockHomingUseCase.homedTrailsAnswer).thenReturn(false);
          when(() => mockLifecycleCubit.state).thenReturn(idle);
        },
        build: buildBloc,
        seed: () => const HomingInProgress(attempt: _seededAttempt),
        act: (_) => homeAnswers.deliver(
          const HomeCommandAnswered(accepted: true, attempt: _seededAttempt),
        ),
        expect: () => [
          const HomingFailed(
            message: 'The controller reports the machine not homed',
          ),
          const HomingIdle(),
        ],
      );

      /// A refusal of the home an earlier attempt sent.
      const refusal = HomeCommandAnswered(
        accepted: false,
        code: 5,
        reason: 'Homing is not enabled.',
        attempt: _seededAttempt - 1,
      );

      /// @spec §spec:memoized-derivations — an answer carries the key of
      /// the command it answers, and an answer with another key is
      /// discarded.
      blocTest<HomingBloc, HomingState>(
        'a refusal of another attempt leaves the attempt in progress',
        setUp: () {
          when(() => mockLifecycleCubit.state).thenReturn(idle);
        },
        build: buildBloc,
        seed: () => const HomingInProgress(attempt: _seededAttempt),
        act: (_) => homeAnswers.deliver(refusal),
        expect: () => <HomingState>[],
        verify: (_) {
          expect(reported(), isEmpty);
        },
      );

      blocTest<HomingBloc, HomingState>(
        'a refusal of another attempt does not fail a cycle another source '
        'started',
        setUp: () {
          when(() => mockLifecycleCubit.state).thenReturn(
            SystemLifecycleState(
              SystemLifecycle.operational(
                activityState: const ActivityHoming(),
              ),
              isHomed: false,
            ),
          );
        },
        build: buildBloc,
        seed: () => const HomingInProgress(cycleReported: true),
        act: (_) => homeAnswers.deliver(refusal),
        expect: () => <HomingState>[],
        verify: (_) {
          expect(reported(), isEmpty);
        },
      );

      blocTest<HomingBloc, HomingState>(
        'the home command carries the number of its attempt',
        setUp: () {
          when(() => mockLifecycleCubit.state).thenReturn(idle);
          when(() => mockHomingUseCase.execute(any())).thenAnswer(
            (_) async =>
                const Result.success(HomingResult(commandSent: 'Home All')),
          );
        },
        build: buildBloc,
        act: (bloc) => bloc.add(const HomingRequested()),
        verify: (bloc) {
          final request =
              verify(
                    () => mockHomingUseCase.execute(captureAny()),
                  ).captured.single
                  as HomingRequest;
          expect(bloc.state, HomingInProgress(attempt: request.attempt));
        },
      );

      late Completer<Result<HomingResult, HomingError>> sent;

      blocTest<HomingBloc, HomingState>(
        'a send that fails after the cycle is reported leaves the cycle '
        'running and reports nothing',
        setUp: () {
          when(() => mockLifecycleCubit.state).thenReturn(idle);
          sent = Completer();
          when(
            () => mockHomingUseCase.execute(any()),
          ).thenAnswer((_) => sent.future);
        },
        build: buildBloc,
        act: (bloc) async {
          bloc.add(const HomingRequested());
          await pumpEventQueue();
          // The controller starts the cycle before the send returns.
          mockLifecycleCubit.emitLifecycleState(
            SystemLifecycleState(
              SystemLifecycle.operational(
                activityState: const ActivityHoming(),
              ),
            ),
          );
          await pumpEventQueue();
          sent.complete(
            const Result.failure(
              HomingError(type: .communicationFailed, message: 'lost'),
            ),
          );
        },
        expect: () => [
          const HomingInProgress(attempt: _firstAttempt),
          const HomingInProgress(cycleReported: true, attempt: _firstAttempt),
        ],
        verify: (_) {
          expect(reported(), isEmpty);
        },
      );
    });

    group('request gate', () {
      blocTest<HomingBloc, HomingState>(
        'refuses a request while a pendant holds the controller',
        setUp: () {
          when(() => mockLifecycleCubit.state).thenReturn(
            SystemLifecycleState(
              SystemLifecycle.initializing(),
              lastKnownSafetyState: const SafetyAlarm(code: 11),
              mpgMode: true,
            ),
          );
        },
        build: buildBloc,
        act: (bloc) => bloc.add(const HomingRequested()),
        expect: () => <HomingState>[],
        verify: (_) {
          verifyNever(() => mockHomingUseCase.execute(any()));
        },
      );

      blocTest<HomingBloc, HomingState>(
        'refuses a request while an attempt is in progress',
        setUp: () {
          when(() => mockLifecycleCubit.state).thenReturn(
            SystemLifecycleState(
              SystemLifecycle.operational(
                capabilities: const {
                  MachineCapability.canJog,
                  MachineCapability.canRunProgram,
                  MachineCapability.canMdi,
                  MachineCapability.canHome,
                  MachineCapability.canOverrideFeed,
                  MachineCapability.canOverrideRapid,
                  MachineCapability.canOverrideSpindle,
                },
              ),
            ),
          );
          when(() => mockHomingUseCase.execute(any())).thenAnswer(
            (_) async =>
                const Result.success(HomingResult(commandSent: 'Home All')),
          );
        },
        build: buildBloc,
        seed: () => const HomingInProgress(cycleReported: true),
        act: (bloc) => bloc.add(const HomingRequested()),
        expect: () => <HomingState>[],
        verify: (_) {
          verifyNever(() => mockHomingUseCase.execute(any()));
        },
      );
    });

    group('lifecycle subscription (§spec:feature-bloc-reconciliation)', () {
      blocTest<HomingBloc, HomingState>(
        'reconciles to HomingCompleted when machine exits Home → Idle',
        setUp: () {
          when(() => mockLifecycleCubit.state).thenReturn(
            SystemLifecycleState(
              SystemLifecycle.operational(
                activityState: const ActivityHoming(),
              ),
            ),
          );
        },
        build: buildBloc,
        seed: () => const HomingInProgress(cycleReported: true),
        act: (bloc) {
          // Machine transitions from Home → Idle
          mockLifecycleCubit.emitLifecycleState(
            SystemLifecycleState(
              SystemLifecycle.operational(
                capabilities: const {
                  MachineCapability.canJog,
                  MachineCapability.canRunProgram,
                  MachineCapability.canMdi,
                  MachineCapability.canHome,
                  MachineCapability.canOverrideFeed,
                  MachineCapability.canOverrideRapid,
                  MachineCapability.canOverrideSpindle,
                },
              ),
            ),
          );
        },
        expect: () => [isA<HomingCompleted>(), isA<HomingIdle>()],
      );

      blocTest<HomingBloc, HomingState>(
        'reconciles to HomingFailed when machine exits Home → Alarm',
        setUp: () {
          when(() => mockLifecycleCubit.state).thenReturn(
            SystemLifecycleState(
              SystemLifecycle.operational(
                activityState: const ActivityHoming(),
              ),
            ),
          );
        },
        build: buildBloc,
        seed: () => const HomingInProgress(cycleReported: true),
        act: (bloc) {
          mockLifecycleCubit.emitLifecycleState(
            SystemLifecycleState(
              SystemLifecycle.operational(
                safetyState: const SafetyAlarm(),
                capabilities: const {
                  MachineCapability.canClearAlarm,
                  MachineCapability.canHome,
                },
              ),
            ),
          );
        },
        expect: () => [
          isA<HomingFailed>().having(
            (s) => s.message,
            'message',
            'Homing ended in alarm state',
          ),
          isA<HomingIdle>(),
        ],
      );

      // An e-stop stops the cycle short of home, and both backends report
      // an idle machine in e-stop: grblHAL clears it by a reset, LinuxCNC
      // by enabling the machine.
      for (final recovery in EStopRecovery.values) {
        blocTest<HomingBloc, HomingState>(
          'reconciles to HomingFailed when machine exits Home → E-stop '
          '(${recovery.name})',
          setUp: () {
            when(() => mockLifecycleCubit.state).thenReturn(
              SystemLifecycleState(
                SystemLifecycle.operational(
                  activityState: const ActivityHoming(),
                ),
              ),
            );
          },
          build: buildBloc,
          seed: () => const HomingInProgress(cycleReported: true),
          act: (bloc) {
            mockLifecycleCubit.emitLifecycleState(
              SystemLifecycleState(
                SystemLifecycle.operational(
                  safetyState: SafetyEStop(recovery: recovery),
                ),
              ),
            );
          },
          expect: () => [isA<HomingFailed>(), isA<HomingIdle>()],
        );
      }

      blocTest<HomingBloc, HomingState>(
        'tracks externally-initiated homing (Home mode entered while Idle)',
        setUp: () {
          when(() => mockLifecycleCubit.state).thenReturn(
            SystemLifecycleState(
              SystemLifecycle.operational(
                capabilities: const {
                  MachineCapability.canJog,
                  MachineCapability.canRunProgram,
                  MachineCapability.canMdi,
                  MachineCapability.canHome,
                  MachineCapability.canOverrideFeed,
                  MachineCapability.canOverrideRapid,
                  MachineCapability.canOverrideSpindle,
                },
              ),
            ),
          );
        },
        build: buildBloc,
        act: (bloc) {
          mockLifecycleCubit.emitLifecycleState(
            SystemLifecycleState(
              SystemLifecycle.operational(
                activityState: const ActivityHoming(),
              ),
            ),
          );
        },
        expect: () => [isA<HomingInProgress>()],
      );

      blocTest<HomingBloc, HomingState>(
        'resets to HomingIdle on disconnect while HomingInProgress',
        setUp: () {
          when(() => mockLifecycleCubit.state).thenReturn(
            SystemLifecycleState(
              SystemLifecycle.operational(
                activityState: const ActivityHoming(),
              ),
            ),
          );
        },
        build: buildBloc,
        seed: () => const HomingInProgress(cycleReported: true),
        act: (bloc) {
          mockLifecycleCubit.emitLifecycleState(
            SystemLifecycleState(SystemLifecycle.disconnected()),
          );
        },
        expect: () => [isA<HomingIdle>()],
      );

      test('surfaces UserTask after homing timeout', () async {
        when(() => mockLifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(
              capabilities: const {
                MachineCapability.canJog,
                MachineCapability.canRunProgram,
                MachineCapability.canMdi,
                MachineCapability.canHome,
                MachineCapability.canOverrideFeed,
                MachineCapability.canOverrideRapid,
                MachineCapability.canOverrideSpindle,
              },
            ),
          ),
        );
        when(() => mockHomingUseCase.execute(any())).thenAnswer(
          (_) async =>
              const Result.success(HomingResult(commandSent: 'Home All')),
        );

        // Short timeout for testing
        final bloc = HomingBloc(
          homingUseCase: mockHomingUseCase,
          systemLifecycleCubit: mockLifecycleCubit,
          messageDistributor: homeAnswers,
          userTasksRepository: mockUserTasksRepository,
          eventJournal: journal,
          homingTimeout: const Duration(milliseconds: 100),
        );

        // Manually trigger external homing (lifecycle enters Home mode)
        mockLifecycleCubit.emitLifecycleState(
          SystemLifecycleState(
            SystemLifecycle.operational(activityState: const ActivityHoming()),
          ),
        );

        // Wait past timeout
        await Future<void>.delayed(const Duration(milliseconds: 250));

        // The last set handed over holds the timeout task.
        final captured = verify(
          () => mockUserTasksRepository.replaceConditionTasks(
            .homing,
            captureAny(),
          ),
        ).captured;
        final task = (captured.last as Iterable<UserTask>).single;
        expect(task.id, UserTaskIds.homingTimeout);

        await bloc.close();
      });

      blocTest<HomingBloc, HomingState>(
        'no state change when already HomingIdle and machine remains Idle',
        setUp: () {
          when(() => mockLifecycleCubit.state).thenReturn(
            SystemLifecycleState(
              SystemLifecycle.operational(
                capabilities: const {
                  MachineCapability.canJog,
                  MachineCapability.canRunProgram,
                  MachineCapability.canMdi,
                  MachineCapability.canHome,
                  MachineCapability.canOverrideFeed,
                  MachineCapability.canOverrideRapid,
                  MachineCapability.canOverrideSpindle,
                },
              ),
            ),
          );
        },
        build: buildBloc,
        act: (bloc) {
          // Same status — no transition should occur
          mockLifecycleCubit.emitLifecycleState(
            SystemLifecycleState(
              SystemLifecycle.operational(
                capabilities: const {
                  MachineCapability.canJog,
                  MachineCapability.canRunProgram,
                  MachineCapability.canMdi,
                  MachineCapability.canHome,
                  MachineCapability.canOverrideFeed,
                  MachineCapability.canOverrideRapid,
                  MachineCapability.canOverrideSpindle,
                },
              ),
            ),
          );
        },
        expect: () => <HomingState>[],
      );
    });
  });

  // @spec §spec:derived-state — the homing-timeout task holds while an
  // attempt is in progress past its time on an open link, with no bloc
  // built.
  group('homingTimeoutHolds', () {
    test('holds for an attempt past its time on an open link', () {
      expect(
        homingTimeoutHolds(
          const HomingInProgress(cycleReported: true, pastDeadline: true),
          linkOpen: true,
        ),
        isTrue,
      );
    });

    test('does not hold for an attempt within its time', () {
      expect(
        homingTimeoutHolds(const HomingInProgress(), linkOpen: true),
        isFalse,
      );
    });

    test('does not hold once the attempt ends', () {
      for (final ended in const <HomingState>[
        HomingIdle(),
        HomingCompleted(),
        HomingFailed(message: 'x'),
      ]) {
        expect(homingTimeoutHolds(ended, linkOpen: true), isFalse);
      }
    });

    test('does not hold on a closed link', () {
      expect(
        homingTimeoutHolds(
          const HomingInProgress(pastDeadline: true),
          linkOpen: false,
        ),
        isFalse,
      );
    });
  });
}
