import 'package:rove_domain/rove_domain.dart';

import 'program_execution_bloc.dart';

/// What follows a run's status, for the state shown when it arrives.
final class RunStateTransition {
  /// The states to show, in order. Empty when the status changes nothing.
  final List<ProgramExecutionState> states;

  /// Whether the status is the outcome of a run no state shows any more.
  /// The app ended that run itself, so the outcome is answered and
  /// dropped.
  final bool answersEndedRun;

  const RunStateTransition(this.states) : answersEndedRun = false;

  const RunStateTransition.answersEndedRun()
    : states = const [],
      answersEndedRun = true;
}

/// The facts an outcome keeps of a run in progress.
typedef RunFacts = ({
  GCodeFile programFile,
  DateTime startTime,
  int? lineReached,
  int errorCount,
});

/// The states that follow [current] once the run's runner reports [status]
/// (§spec:execution-pacing).
///
/// The status is a standing fact, so one [current] already shows changes
/// nothing. A runner can change its status twice between two reads of it:
/// release a hold and finish, or confirm a start and abort. What follows a
/// running run is shown from the running state, so the states name that
/// step too.
///
/// [startedPlan] is the plan of the start in progress, null until the
/// start returns one. [runnerPlan] is the plan the runner holds. While
/// [startPending], a start past the gate shows its own run when it
/// returns. [at] is the moment a run first shown under way began, when the
/// caller knows it. Without it the run was already going, so its cursor
/// starts on [reportedLine].
RunStateTransition runStateTransition(
  ProgramExecutionState current,
  RunStatus status, {
  required ProgramRunPlan? startedPlan,
  required ProgramRunPlan? runnerPlan,
  required bool startPending,
  required LineNumberUpdate reportedLine,
  required DateTime now,
  DateTime? at,
}) {
  List<ProgramExecutionState> underWay({required bool running}) {
    final shown = _shownUnderWay(
      current,
      running: running,
      plan: switch (current) {
        ProgramExecutionStarting() => startedPlan,
        _ => startPending ? null : runnerPlan,
      },
      reportedLine: reportedLine,
      now: now,
      at: at,
    );
    if (shown == null) return const [];
    final updated = _withProgramOf(runnerPlan, shown, now: now);
    return [
      if (!identical(shown, current)) shown,
      if (!identical(updated, shown)) updated,
    ];
  }

  // The steps that bring a state behind the run up to running, and what
  // [next] makes of the running run.
  List<ProgramExecutionState> fromRunning(
    ProgramExecutionState Function(ProgramExecutionRunning run) next,
  ) {
    final steps = current is ProgramExecutionRunning
        ? const <ProgramExecutionState>[]
        : underWay(running: true);
    final run = steps.lastOrNull ?? current;
    return [...steps, if (run is ProgramExecutionRunning) next(run)];
  }

  final facts = runInProgress(current);
  RunStateTransition ending(
    List<ProgramExecutionState> Function(RunFacts run) states,
  ) => facts == null
      ? const RunStateTransition.answersEndedRun()
      : RunStateTransition(states(facts));

  return switch (status) {
    // An interrupted run is shown in the step that reports the closed link
    // to the runners, which is the only way a run ends so.
    RunNotRunning() ||
    RunStarting() ||
    RunInterrupted() => const RunStateTransition([]),
    RunRunning(:final finishing) => RunStateTransition(
      _finished(current, underWay(running: true), finishing, now: now),
    ),
    RunPaused() => RunStateTransition(underWay(running: false)),
    RunToolChange() => RunStateTransition([
      if (facts != null && current is! ProgramExecutionToolChange)
        ...fromRunning(_toolChangeFrom),
    ]),
    RunAborting() => RunStateTransition([
      if (facts != null) ...fromRunning((run) => _abortingFrom(run, status)),
    ]),
    RunCompleted() => ending(
      (_) => fromRunning((run) => _completedFrom(run, now: now)),
    ),
    RunStopped() => ending(
      (run) => [
        ProgramExecutionStopping(programFile: run.programFile, stopTime: now),
        ProgramExecutionStopped(
          programFile: run.programFile,
          elapsedTime: now.difference(run.startTime),
          lineReached: run.lineReached,
          errorCount: run.errorCount,
        ),
      ],
    ),
    RunAborted(:final haltedBy?) => ending(
      (run) => [_abortedFrom(run, haltedBy: haltedBy)],
    ),
    RunAborted() => ending(
      (run) => current is ProgramExecutionAborting
          ? [_abortedFrom(run)]
          : fromRunning((run) => _abortedFrom(runInProgress(run)!)),
    ),
    RunFailed(:final halt, :final alarmCode) => ending(
      (run) => [
        ProgramExecutionError(
          programFile: run.programFile,
          alarmCode: alarmCode,
          eStopped: halt == MachineHalt.eStop,
          machineOff: halt == MachineHalt.machineOff,
          lineReached: run.lineReached,
          errorCount: run.errorCount,
          startTime: run.startTime,
        ),
      ],
    ),
    RunStartRefused() => ending(
      (_) => [
        if (current is ProgramExecutionStarting) const ProgramExecutionIdle(),
      ],
    ),
  };
}

/// The facts an outcome keeps of the run in progress in [execution], or
/// null when no run is in progress.
RunFacts? runInProgress(ProgramExecutionState execution) => switch (execution) {
  ProgramExecutionStarting(:final programFile, :final startTime) => (
    programFile: programFile,
    startTime: startTime,
    lineReached: null,
    errorCount: 0,
  ),
  ProgramExecutionRunning(
    :final programFile,
    :final startTime,
    :final currentLineIndex,
    :final streamingErrors,
  ) ||
  ProgramExecutionPaused(
    :final programFile,
    :final startTime,
    :final currentLineIndex,
    :final streamingErrors,
  ) ||
  ProgramExecutionToolChange(
    :final programFile,
    :final startTime,
    :final currentLineIndex,
    :final streamingErrors,
  ) ||
  ProgramExecutionAborting(
    :final programFile,
    :final startTime,
    :final currentLineIndex,
    :final streamingErrors,
  ) => (
    programFile: programFile,
    startTime: startTime,
    lineReached: currentLineIndex,
    errorCount: streamingErrors.length,
  ),
  ProgramExecutionInitial() ||
  ProgramExecutionIdle() ||
  ProgramExecutionStopping() ||
  ProgramExecutionStopped() ||
  ProgramExecutionCompleted() ||
  ProgramExecutionError() ||
  ProgramExecutionInterrupted() => null,
};

/// The state a run its runner reports under way is shown in: running when
/// [running], otherwise paused. [current] when it shows that already, and
/// null when [current] follows no run that is under way.
///
/// A run not shown yet takes [plan], and is not shown without one. A run
/// already shown follows the runner between running and paused.
ProgramExecutionState? _shownUnderWay(
  ProgramExecutionState current, {
  required bool running,
  required ProgramRunPlan? plan,
  required LineNumberUpdate reportedLine,
  required DateTime now,
  required DateTime? at,
}) {
  switch (current) {
    case ProgramExecutionInitial() ||
        ProgramExecutionIdle() ||
        ProgramExecutionStarting():
      if (plan == null) return null;
      final run = _runningFromPlan(
        plan,
        reportedLine: reportedLine,
        now: now,
        at: at,
      );
      return running ? run : _pausedFrom(run);
    case ProgramExecutionRunning():
      return running ? current : _pausedFrom(current);
    case final HeldRun held:
      return running ? _runningFrom(held, now: now) : current;
    case ProgramExecutionAborting() ||
        ProgramExecutionStopping() ||
        ProgramExecutionStopped() ||
        ProgramExecutionCompleted() ||
        ProgramExecutionError() ||
        ProgramExecutionInterrupted():
      return null;
  }
}

/// [steps] with the end of the feed after them, when [finishing] and the
/// run they lead to, or [current], does not show it yet.
List<ProgramExecutionState> _finished(
  ProgramExecutionState current,
  List<ProgramExecutionState> steps,
  bool finishing, {
  required DateTime now,
}) {
  final run = steps.lastOrNull ?? current;
  return [
    ...steps,
    if (finishing && run is ProgramExecutionRunning && !run.streamingComplete)
      run.copyWith(streamingComplete: true, lastUpdate: now),
  ];
}

/// The state of a run of [plan] first shown under way.
///
/// [at] is the moment the run began, given when the run is shown as its
/// start returns: it has executed nothing. Without it the run was already
/// going when its status arrived, as one its runner took up from the
/// controller or a start the controller confirmed later. Such a run may be
/// well into the program, so its cursor starts on [reportedLine], or on
/// the holding command after it when the controller reports a hold with
/// motion drained (§spec:program-execution, held line).
ProgramExecutionRunning _runningFromPlan(
  ProgramRunPlan plan, {
  required LineNumberUpdate reportedLine,
  required DateTime now,
  required DateTime? at,
}) {
  final startTime = at ?? now;
  final reported = reportedLine.lineNumber;

  return ProgramExecutionRunning(
    programFile: plan.program,
    totalCommands: plan.totalCommands,
    commandsSent: 0,
    commandsAcknowledged: 0,
    startTime: startTime,
    lastUpdate: startTime,
    currentLineIndex: at != null || reported == null
        ? null
        : ProgramExecutionPolicy.cursorAfterReport(
            current: null,
            reported: reported,
            reportedLines: plan.reportedLines,
            held: reportedLine.held,
            optionalStop: reportedLine.optionalStop,
            programLines: plan.programLines,
            motionIndexByFileLine: plan.commandToMotionIndex,
          ),
    reportedLines: plan.reportedLines,
    programLines: plan.programLines,
    commandToMotionIndex: plan.commandToMotionIndex,
    totalMotionCommands: plan.totalMotionCommands,
  );
}

/// [shown] with the program data of [plan] when that is of another program
/// (§spec:execution-pacing, §spec:memoized-derivations): a run first shown
/// without its bytes takes them once the app holds them, and keeps its
/// start time and position. [shown] itself otherwise.
ProgramExecutionState _withProgramOf(
  ProgramRunPlan? plan,
  ProgramExecutionState shown, {
  required DateTime now,
}) {
  if (plan == null) return shown;

  ProgramExecutionRunning withProgram(ProgramExecutionRunning run) =>
      run.copyWith(
        programFile: plan.program,
        totalCommands: plan.totalCommands,
        programLines: plan.programLines,
        reportedLines: plan.reportedLines,
        commandToMotionIndex: plan.commandToMotionIndex,
        totalMotionCommands: plan.totalMotionCommands,
        lastUpdate: now,
      );
  return switch (shown) {
    ProgramExecutionRunning(:final programFile)
        when !identical(programFile, plan.program) =>
      withProgram(shown),
    ProgramExecutionPaused(:final programFile)
        when !identical(programFile, plan.program) =>
      _pausedFrom(withProgram(_runningFrom(shown, now: now))),
    _ => shown,
  };
}

/// A paused run with the program and cursor of [source].
ProgramExecutionPaused _pausedFrom(ProgramExecutionRunning source) =>
    ProgramExecutionPaused(
      programFile: source.programFile,
      totalCommands: source.totalCommands,
      commandsSent: source.commandsSent,
      commandsAcknowledged: source.commandsAcknowledged,
      streamingErrors: source.streamingErrors,
      startTime: source.startTime,
      currentLineIndex: source.currentLineIndex,
      reportedLines: source.reportedLines,
      programLines: source.programLines,
      commandToMotionIndex: source.commandToMotionIndex,
      totalMotionCommands: source.totalMotionCommands,
    );

/// A running run with the program and cursor of [source], a state that
/// held it.
ProgramExecutionRunning _runningFrom(HeldRun source, {required DateTime now}) =>
    ProgramExecutionRunning(
      lastUpdate: now,
      programFile: source.programFile,
      totalCommands: source.totalCommands,
      commandsSent: source.commandsSent,
      commandsAcknowledged: source.commandsAcknowledged,
      streamingErrors: source.streamingErrors,
      startTime: source.startTime,
      currentLineIndex: source.currentLineIndex,
      reportedLines: source.reportedLines,
      programLines: source.programLines,
      commandToMotionIndex: source.commandToMotionIndex,
      totalMotionCommands: source.totalMotionCommands,
    );

/// A tool change under [running]: the controller waits on the operator,
/// and the run's runner has stopped whatever feed it has.
ProgramExecutionToolChange _toolChangeFrom(ProgramExecutionRunning running) =>
    ProgramExecutionToolChange(
      programFile: running.programFile,
      totalCommands: running.totalCommands,
      commandsSent: running.commandsSent,
      commandsAcknowledged: running.commandsAcknowledged,
      streamingErrors: running.streamingErrors,
      startTime: running.startTime,
      currentLineIndex: running.currentLineIndex,
      reportedLines: running.reportedLines,
      programLines: running.programLines,
      commandToMotionIndex: running.commandToMotionIndex,
      totalMotionCommands: running.totalMotionCommands,
    );

/// The aborting phase of [running] (§spec:linuxcnc-program-execution): the
/// interpreter faulted, and committed motion drains to rest. The cursor
/// keeps tracking through the drain, so the state carries what it reads.
ProgramExecutionAborting _abortingFrom(
  ProgramExecutionRunning running,
  RunAborting aborting,
) => ProgramExecutionAborting(
  readFrontierLineIndex: aborting.faultLineIndex,
  controllerMessage: aborting.controllerMessage,
  programFile: running.programFile,
  startTime: running.startTime,
  currentLineIndex: running.currentLineIndex,
  streamingErrors: running.streamingErrors,
  reportedLines: running.reportedLines,
  programLines: running.programLines,
  commandToMotionIndex: running.commandToMotionIndex,
  totalMotionCommands: running.totalMotionCommands,
);

/// [running] run to the end of its program, with the machine at rest.
ProgramExecutionCompleted _completedFrom(
  ProgramExecutionRunning running, {
  required DateTime now,
}) => ProgramExecutionCompleted(
  programFile: running.programFile,
  totalCommands: running.totalCommands,
  streamingErrors: running.streamingErrors,
  startTime: running.startTime,
  completionTime: now,
  executionDuration: now.difference(running.startTime),
);

/// A run the controller ended short of the program's end, with the machine
/// at rest: by itself, or on a halt ([haltedBy]). The executing line is
/// the resting line, the true position the machine halted at.
ProgramExecutionError _abortedFrom(RunFacts run, {MachineHalt? haltedBy}) =>
    ProgramExecutionError(
      programFile: run.programFile,
      eStopped: haltedBy == MachineHalt.eStop,
      machineOff: haltedBy == MachineHalt.machineOff,
      lineReached: run.lineReached,
      errorCount: run.errorCount + 1,
      startTime: run.startTime,
    );
