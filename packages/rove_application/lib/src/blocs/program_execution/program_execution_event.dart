part of 'program_execution_bloc.dart';

/// Events for the Program Execution BLoC
@immutable
sealed class ProgramExecutionEvent extends Equatable {
  const ProgramExecutionEvent();

  @override
  List<Object?> get props => [];
}

/// Start program execution.
///
/// The pre-run validation start gate (§spec:program-execution) is enforced by
/// the bloc against [PreRunValidationGate], whose override is owned reactively
/// by [PreRunValidationCubit] — the start request carries no validation flag,
/// so no start surface can diverge from the shared decision.
final class ProgramExecutionStartRequested extends ProgramExecutionEvent {
  const ProgramExecutionStartRequested();
}

/// Pause program execution
final class ProgramExecutionPauseRequested extends ProgramExecutionEvent {
  const ProgramExecutionPauseRequested();
}

/// Resume program execution
final class ProgramExecutionResumeRequested extends ProgramExecutionEvent {
  const ProgramExecutionResumeRequested();
}

/// Stop program execution
final class ProgramExecutionStopRequested extends ProgramExecutionEvent {
  const ProgramExecutionStopRequested();
}

/// Internal event: streaming progress update from the streaming service
final class _StreamingProgressUpdated extends ProgramExecutionEvent {
  final StreamingProgress progress;

  const _StreamingProgressUpdated(this.progress);

  @override
  List<Object?> get props => [progress];
}

/// Internal event: the feed stopped at a line of the run before the
/// program's end.
final class _ProgramFeedEnded extends ProgramExecutionEvent {
  /// The line the feed stopped at, and why.
  final ProgramFeedEnded ending;

  const _ProgramFeedEnded(this.ending);

  @override
  List<Object?> get props => [ending];
}

/// Line number update from machine real-time report (Ln: field)
final class ProgramLineNumberUpdated extends ProgramExecutionEvent {
  final int nWord;

  /// Whether execution is held with motion drained at [nWord], without the
  /// controller naming the held line (§spec:program-execution, held line).
  final bool held;

  /// Whether the controller's optional-stop switch is on, so an `M1` at a
  /// [held] line holds execution.
  final bool optionalStop;

  const ProgramLineNumberUpdated(
    this.nWord, {
    this.held = false,
    this.optionalStop = false,
  });

  @override
  List<Object?> get props => [nWord, held, optionalStop];
}

/// Internal event: a runner changed the status of its run, or the plan
/// under it (§spec:execution-pacing).
/// It carries no status: the handler reads the status as it stands when
/// the event is handled.
final class _RunStatusChanged extends ProgramExecutionEvent {
  const _RunStatusChanged();
}

/// Operator confirmed tool change — send cycle start and resume streaming
final class ProgramExecutionToolChangeConfirmed extends ProgramExecutionEvent {
  const ProgramExecutionToolChangeConfirmed();
}

/// Internal event: the machine reported its safety and activity, which
/// the run's runner judges.
final class _MachineStateChanged extends ProgramExecutionEvent {
  final SafetyState safetyState;
  final ActivityState activityState;

  const _MachineStateChanged({
    required this.safetyState,
    required this.activityState,
  });

  @override
  List<Object?> get props => [safetyState, activityState];
}

/// Internal event: completion timeout expired
final class _CompletionTimeoutExpired extends ProgramExecutionEvent {
  const _CompletionTimeoutExpired();
}

/// The program on screen changed: the operator's selection, or on a
/// controller-paced backend the program the controller reports open.
final class _SelectionChanged extends ProgramExecutionEvent {
  final GCodeFile? program;

  const _SelectionChanged(this.program);

  @override
  List<Object?> get props => [program];
}

/// Internal event: the lifecycle reported the link closed
/// (§spec:derived-state).
final class _LinkClosed extends ProgramExecutionEvent {
  const _LinkClosed();
}

/// Internal event: the controller showed the machine at rest, or the link
/// closed, while a stop was in flight.
final class _StopObserved extends ProgramExecutionEvent {
  const _StopObserved();
}

/// Internal event: a stop's window passed.
final class _StopWindowElapsed extends ProgramExecutionEvent {
  const _StopWindowElapsed();
}
