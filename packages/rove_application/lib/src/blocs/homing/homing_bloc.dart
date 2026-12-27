import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';
import 'package:rove_domain/rove_domain.dart';

import '../../services/timer_factory.dart';
import '../../use_cases/homing_use_case.dart';
import '../event_journal/event_journal.dart';
import '../system_lifecycle/system_lifecycle_cubit.dart';
import '../system_lifecycle/system_lifecycle_state.dart';

final _log = Logger('HomingBloc');

// -- Bloc --

/// Follows the homing cycle from the controller's reports (§spec:homing).
///
/// [HomingPolicy] decides each phase from the controller's activity,
/// safety, and homed fact, which the bloc reads from the lifecycle when it
/// changes. The bloc holds the phase it reached, which the policy takes as
/// an input, and carries out the verdict.
class HomingBloc extends Bloc<HomingEvent, HomingState> {
  final HomingUseCase _homingUseCase;
  final SystemLifecycleCubit _systemLifecycleCubit;
  final UserTasksRepository _userTasksRepository;
  final EventJournal _journal;
  final TimerFactory _timerFactory;

  StreamSubscription<SystemLifecycleState>? _lifecycleSubscription;
  StreamSubscription<HomeCommandAnswered>? _answerSubscription;
  Timer? _homingTimer;

  /// Counts the attempts this bloc has requested, so each one's home
  /// command carries a number of its own.
  int _attemptsRequested = 0;

  /// How long a homing cycle may take unless the constructor is told.
  static const Duration defaultHomingTimeout = Duration(seconds: 120);

  /// Timeout duration for homing to complete.
  final Duration _homingTimeout;

  /// Whether [next] is a valid transition from [current].
  ///
  /// Exhaustive switch on sealed [HomingState] — adding a new
  /// subtype without updating this function is a compile error.
  @visibleForTesting
  static bool isValidTransition(HomingState current, HomingState next) =>
      switch (current) {
        HomingIdle() => next is HomingInProgress,
        // A request moves on when the controller reports its cycle.
        HomingInProgress() =>
          next is HomingInProgress ||
              next is HomingCompleted ||
              next is HomingFailed ||
              next is HomingIdle,
        HomingCompleted() => next is HomingIdle,
        HomingFailed() => next is HomingIdle,
      };

  /// Whether the operator may request homing, given the lifecycle and the
  /// homing state. The homing request and every homing control read this
  /// one predicate ([HomingPolicy.canHome]).
  static bool canHome(
    SystemLifecycleState lifecycleState,
    HomingState homing,
  ) => HomingPolicy.canHome(
    systemPhase: lifecycleState.lifecycle.phase,
    safety: _safetyOf(lifecycleState),
    capabilities: lifecycleState.lifecycle.capabilities,
    homing: homing.phase,
    pendantHoldsInput: lifecycleState.mpgMode ?? false,
  );

  /// The controller's last reported safety state. The lifecycle carries it
  /// on the operational phase, and as the last known state while
  /// initializing.
  static SafetyState? _safetyOf(SystemLifecycleState lifecycleState) =>
      lifecycleState.lifecycle.safetyState ??
      lifecycleState.lastKnownSafetyState;

  /// The controller's last reported activity, read as [_safetyOf] is.
  static ActivityState? _activityOf(SystemLifecycleState lifecycleState) =>
      lifecycleState.lifecycle.activityState ??
      lifecycleState.lastKnownActivityState;

  HomingBloc({
    required HomingUseCase homingUseCase,
    required SystemLifecycleCubit systemLifecycleCubit,
    required MessageDistributor messageDistributor,
    required UserTasksRepository userTasksRepository,
    required EventJournal eventJournal,
    TimerFactory timerFactory = const DefaultTimerFactory(),
    Duration homingTimeout = defaultHomingTimeout,
  }) : _homingTimeout = homingTimeout,
       _homingUseCase = homingUseCase,
       _systemLifecycleCubit = systemLifecycleCubit,
       _userTasksRepository = userTasksRepository,
       _journal = eventJournal,
       _timerFactory = timerFactory,
       super(const HomingIdle()) {
    on<HomingRequested>(_onHomingRequested);
    on<_HomingFactsChanged>(_onFactsChanged);
    on<_HomeCommandAnswered>(_onHomeCommandAnswered);
    on<_HomingTimeoutExpired>(_onHomingTimeoutExpired);

    _lifecycleSubscription = _systemLifecycleCubit.stream.listen((
      lifecycleState,
    ) {
      _syncHomingTimeoutTask(state, lifecycleState.lifecycle);
      add(const _HomingFactsChanged());
    });
    _answerSubscription = messageDistributor.homeCommandAnswers.listen(
      (answer) => add(_HomeCommandAnswered(answer)),
    );
  }

  void _emitValidated(Emitter<HomingState> emit, HomingState nextState) {
    if (isValidTransition(state, nextState)) {
      emit(nextState);
      return;
    }
    assert(
      false,
      'Invalid HomingBloc transition: '
      '${state.runtimeType} → ${nextState.runtimeType}',
    );
    _log.warning(
      'Invalid HomingBloc transition: '
      '${state.runtimeType} → ${nextState.runtimeType}',
    );
  }

  Future<void> _onHomingRequested(
    HomingRequested event,
    Emitter<HomingState> emit,
  ) async {
    if (!canHome(_systemLifecycleCubit.state, state)) {
      _log.warning('Homing rejected: machine not in homeable state');

      return;
    }

    // The attempt is in progress from the request on. The controller's
    // reports decide when it ends, because the send returns before the
    // cycle starts.
    final attempt = ++_attemptsRequested;
    _emitValidated(emit, HomingInProgress(attempt: attempt));

    final result = await _homingUseCase.execute(
      HomingRequest(attempt: attempt),
    );
    if (result.isSuccess) return;

    // The link may have closed while the send was in flight, and a cycle
    // the controller reports is running whatever the send returned.
    if (state case HomingInProgress(
      cycleReported: false,
      attempt: final current,
    ) when current == attempt) {
      _fail(emit, result.error.message);
    }
  }

  /// Ends the attempt as failed, and publishes the failure for the
  /// operator to review.
  void _fail(Emitter<HomingState> emit, String message) {
    _log.warning('Homing failed: $message');
    final task = UserTaskFactory.joggingHomingFailed(message);
    _journal.publish(
      OperatorEvent(
        subject: EventSubject(EventKind.operation, task.id),
        source: .homing,
        summary: 'Homing failed: $message',
        attention: task,
      ),
    );
    _emitValidated(emit, HomingFailed(message: message));
    _emitValidated(emit, const HomingIdle());
  }

  /// Recomputes the homing phase from the lifecycle's current facts
  /// (§spec:derived-state, §spec:feature-bloc-reconciliation). A cycle
  /// another source starts is tracked as a requested one is.
  void _onFactsChanged(_HomingFactsChanged event, Emitter<HomingState> emit) =>
      _recompute(emit);

  /// Takes the controller's answer to the attempt's home command into the
  /// attempt, and recomputes the phase with it.
  ///
  /// An answer to any other home command is ignored: one typed at the
  /// console, or one an earlier attempt sent before it timed out. The
  /// controller answers lines in order, so such an answer can arrive while
  /// this attempt waits for its own (§spec:memoized-derivations,
  /// long-running derivations).
  void _onHomeCommandAnswered(
    _HomeCommandAnswered event,
    Emitter<HomingState> emit,
  ) {
    final answer = event.answer;
    final attempt = switch (state) {
      HomingInProgress(:final attempt) => attempt,
      _ => null,
    };
    if (answer.attempt != attempt) {
      _log.fine('Home answer ignored: it answers another command');
      return;
    }
    _recompute(
      emit,
      answer: answer.accepted ? HomeAnswer.accepted : HomeAnswer.rejected,
      refusal:
          answer.reason ??
          'The controller refused homing (error ${answer.code})',
    );
  }

  /// Applies [HomingPolicy.next] to the current facts. [answer] is a new
  /// answer to the attempt's home command, and [refusal] the controller's
  /// reason when it refused.
  void _recompute(
    Emitter<HomingState> emit, {
    HomeAnswer? answer,
    String? refusal,
  }) {
    final lifecycleState = _systemLifecycleCubit.state;
    final linkOpen = lifecycleState.lifecycle.isLinkOpen;
    final current = state;
    final pastDeadline = current is HomingInProgress && current.pastDeadline;
    final (attempt, attemptAnswer) = switch (current) {
      HomingInProgress(:final attempt, answer: final held) => (
        attempt,
        answer ?? held,
      ),
      _ => (null, null),
    };
    final safety = _safetyOf(lifecycleState);
    final next = HomingPolicy.next(
      current: current.phase,
      linkOpen: linkOpen,
      safety: safety,
      activity: _activityOf(lifecycleState),
      homed: lifecycleState.isHomed,
      answer: attemptAnswer,
      homedTrailsAnswer: _homingUseCase.homedTrailsAnswer,
    );

    switch (next) {
      case HomingPhase.idle:
        if (current is! HomingIdle) _emitValidated(emit, const HomingIdle());
      case HomingPhase.requested:
        _emitValidated(
          emit,
          HomingInProgress(
            answer: attemptAnswer,
            attempt: attempt,
            pastDeadline: pastDeadline,
          ),
        );
      case HomingPhase.homing:
        _emitValidated(
          emit,
          HomingInProgress(
            cycleReported: true,
            answer: attemptAnswer,
            attempt: attempt,
            pastDeadline: pastDeadline,
          ),
        );
      case HomingPhase.completed:
        _log.info('Homing cycle ended homed');
        _emitValidated(emit, const HomingCompleted());
        _emitValidated(emit, const HomingIdle());
      case HomingPhase.failed:
        if (attemptAnswer == HomeAnswer.rejected) {
          _fail(emit, refusal ?? _refusedMessage);
        } else if (safety is SafetyAlarm || safety is SafetyEStop) {
          // The alarm tasks name the alarm and its recovery.
          _log.info('Homing cycle ended in alarm');
          _emitValidated(emit, const HomingFailed(message: _alarmMessage));
          _emitValidated(emit, const HomingIdle());
        } else {
          _fail(emit, _notHomedMessage);
        }
    }
  }

  static const String _alarmMessage = 'Homing ended in alarm state';
  static const String _refusedMessage = 'The controller refused homing';
  static const String _notHomedMessage =
      'The controller reports the machine not homed';

  /// Handle homing timeout expiry (§spec:operation-timeout).
  void _onHomingTimeoutExpired(
    _HomingTimeoutExpired event,
    Emitter<HomingState> emit,
  ) {
    final current = state;
    if (current is! HomingInProgress || current.pastDeadline) return;

    _log.warning(
      'Homing timeout — machine has not finished homing after '
      '${_homingTimeout.inSeconds}s',
    );
    // The deadline passing is an event. The attempt goes on, and the
    // condition the deadline suggests holds while it does.
    _journal.publish(
      OperatorEvent(
        subject: const EventSubject(EventKind.homingDeadline),
        source: .homing,
        summary:
            'Homing ran past its ${_homingTimeout.inSeconds}s limit '
            'without finishing',
      ),
    );
    _emitValidated(
      emit,
      HomingInProgress(
        cycleReported: current.cycleReported,
        answer: current.answer,
        attempt: current.attempt,
        pastDeadline: true,
      ),
    );
  }

  /// Hands over the homing-timeout task while its condition holds
  /// (§spec:derived-state, [homingTimeoutHolds]). Runs after every homing
  /// state and lifecycle change, so no path out of the condition can skip
  /// it.
  void _syncHomingTimeoutTask(HomingState homing, SystemLifecycle lifecycle) {
    _userTasksRepository.replaceConditionTasks(.homing, [
      if (homingTimeoutHolds(homing, linkOpen: lifecycle.isLinkOpen))
        UserTaskFactory.homingTimeout(),
    ]);
  }

  @override
  void onChange(Change<HomingState> change) {
    super.onChange(change);
    // The timeout runs while an attempt is in progress.
    if (change.nextState is! HomingInProgress) {
      _cancelHomingTimer();
    } else if (change.currentState is! HomingInProgress) {
      _startHomingTimer();
    }
    _syncHomingTimeoutTask(
      change.nextState,
      _systemLifecycleCubit.state.lifecycle,
    );
  }

  void _startHomingTimer() {
    _cancelHomingTimer();
    _homingTimer = _timerFactory.create(_homingTimeout, () {
      add(const _HomingTimeoutExpired());
    });
  }

  void _cancelHomingTimer() {
    _homingTimer?.cancel();
    _homingTimer = null;
  }

  @override
  Future<void> close() async {
    await _lifecycleSubscription?.cancel();
    await _answerSubscription?.cancel();
    _cancelHomingTimer();

    return super.close();
  }
}

/// Whether the homing-timeout task holds (§spec:derived-state): an attempt
/// is still in progress past its time, on an open link. It clears when the
/// attempt ends, whether the machine homed late, the cycle failed, or the
/// link closed.
bool homingTimeoutHolds(HomingState homing, {required bool linkOpen}) =>
    linkOpen && homing is HomingInProgress && homing.pastDeadline;

// -- Events --

@immutable
sealed class HomingEvent extends Equatable {
  const HomingEvent();

  @override
  List<Object?> get props => [];
}

final class HomingRequested extends HomingEvent {
  const HomingRequested();
}

/// Internal event: homing timeout expired.
final class _HomingTimeoutExpired extends HomingEvent {
  const _HomingTimeoutExpired();
}

/// Internal event: the controller answered a home command.
final class _HomeCommandAnswered extends HomingEvent {
  final HomeCommandAnswered answer;

  const _HomeCommandAnswered(this.answer);

  @override
  List<Object?> get props => [answer];
}

/// Internal event: the lifecycle changed, so the homing phase is
/// recomputed from its current facts.
final class _HomingFactsChanged extends HomingEvent {
  const _HomingFactsChanged();
}

// -- States --

@immutable
sealed class HomingState extends Equatable {
  const HomingState();

  /// The phase [HomingPolicy] reads for this state.
  HomingPhase get phase;

  @override
  List<Object?> get props => [];
}

final class HomingIdle extends HomingState {
  const HomingIdle();

  @override
  HomingPhase get phase => HomingPhase.idle;
}

final class HomingInProgress extends HomingState {
  /// Whether the controller has reported the homing cycle. False from the
  /// request until then.
  final bool cycleReported;

  /// The controller's answer to the attempt's home command, null until it
  /// answers.
  final HomeAnswer? answer;

  /// The number the attempt's home command carries, which the answer to
  /// it carries back. Null for a cycle another source started, which has
  /// no command of this bloc's to be answered.
  final int? attempt;

  /// Whether this attempt has run past its time
  /// (§spec:operation-timeout). It belongs to the attempt, so it ends
  /// with it.
  final bool pastDeadline;

  const HomingInProgress({
    this.cycleReported = false,
    this.answer,
    this.attempt,
    this.pastDeadline = false,
  });

  @override
  HomingPhase get phase =>
      cycleReported ? HomingPhase.homing : HomingPhase.requested;

  @override
  List<Object?> get props => [cycleReported, answer, attempt, pastDeadline];
}

/// The controller reported the cycle ended with the machine homed.
final class HomingCompleted extends HomingState {
  const HomingCompleted();

  @override
  HomingPhase get phase => HomingPhase.completed;
}

final class HomingFailed extends HomingState {
  // owns: why the attempt failed; idle replaces this state at once
  final String message;

  const HomingFailed({required this.message});

  @override
  HomingPhase get phase => HomingPhase.failed;

  @override
  List<Object?> get props => [message];
}
