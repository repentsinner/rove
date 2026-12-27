import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    show
        ActivityExecuting,
        ActivityHolding,
        ActivityState,
        ActivityToolChanging,
        ActivityWaiting,
        GCodeFile,
        HoldPhase;
import 'package:gcode_core/gcode_core.dart' show GCodeComments;

/// Where a program run is, as far as the execution rules care.
enum RunPhase {
  /// No run in progress and no outcome showing: a run may start.
  notRunning,

  /// A start was requested and the run has not been seen executing.
  starting,
  running,
  paused,

  /// Waiting on the operator to change a tool.
  toolChange,

  /// The interpreter faulted and committed motion is draining to rest.
  aborting,

  /// A stop was sent and the controller has not yet shown the machine at
  /// rest. Every rule but Resume and Stop reads it as [ended].
  stopping,

  /// A stop's window passed while the controller still showed motion or a
  /// hold, so the stop may have been missed. Every rule but Resume and
  /// Stop reads it as [ended].
  stopUnconfirmed,

  /// A run has ended and its outcome is still showing. A reset, a start, or
  /// a change of program clears it.
  ended,

  /// The link closed under a sender-paced run. The outcome shows until a
  /// reset, or until a link is operational again.
  interrupted,
}

/// How a run reads the line numbers its controller reports
/// (§spec:backend-seam).
///
/// The runner that plans a run knows what the controller will report, so
/// it chooses the reading, and nothing above the seam infers it from who
/// paces the run.
final class ReportedLines {
  /// The 0-based file line each reported number stands for, or null when
  /// the number is the file line itself.
  final Map<int, int>? _byNumber;

  /// The controller reports the 1-based line of the file.
  const ReportedLines.ofFile() : _byNumber = null;

  /// The controller reports the number a line was sent with, and
  /// [byNumber] maps it to the 0-based file line.
  ReportedLines.numbered(Map<int, int> byNumber)
    : _byNumber = Map.unmodifiable(byNumber);

  /// The 0-based file line [reported] names, or null when it names none.
  int? fileLineIndex(int reported) {
    final byNumber = _byNumber;

    return byNumber == null
        ? ProgramExecutionPolicy.reportedLineIndex(reported)
        : byNumber[reported];
  }
}

/// Why a start request is refused.
enum StartRefusal {
  /// A run is in progress, or the last run's outcome has not been cleared.
  notIdle,

  /// The machine cannot run a program now (not operational, in alarm,
  /// busy).
  machineNotReady,

  /// The machine is ready, and the controller has not reported its
  /// configuration on this connection, so the program cannot be checked
  /// against the machine.
  configurationOwed,

  /// The machine is ready, and the controller reports positions in
  /// inches, which every check of the program would read as millimetres
  /// (§spec:machine-state-abstraction).
  inchReports,

  /// A jog of the operator's is in progress.
  jogActive,

  /// Pre-run validation holds no verdict for the selected program: the
  /// program is being read, could not be read, or its verdict has not
  /// replaced the previous program's.
  programNotValidated,

  /// Pre-run validation found blocking problems the operator has not
  /// overridden.
  validationBlocked,
}

/// What a report of the machine's activity means for a run the sender
/// feeds ([ProgramExecutionPolicy.onSenderActivity]).
enum SenderActivityReaction {
  /// Nothing changes.
  none,

  /// Something outside the app reset the controller, so the run is over:
  /// the machine went idle under a run that was not executing, or the
  /// report came from a controller that restarted under the run.
  stopAfterExternalReset,

  /// The controller is waiting for a tool change.
  enterToolChange,

  /// The feed has finished and the machine is idle.
  complete,
}

/// What a report of the machine's activity means for a run the controller
/// paces ([ProgramExecutionPolicy.onControllerActivity]).
enum ControllerActivityReaction {
  /// Nothing changes.
  none,

  /// The abort's drain has finished: the machine is at rest.
  finalizeAbort,

  /// Something outside the app reset the controller, so the run is over:
  /// the machine went idle under a run that was not executing.
  stopAfterExternalReset,

  /// The controller is waiting for a tool change.
  enterToolChange,

  /// The machine went idle before the program's end: the controller
  /// aborted the run.
  failAtIdle,

  /// The program ran to its end.
  complete,
}

/// What a halt of the machine means for a run the sender feeds
/// ([ProgramExecutionPolicy.onSenderHalt]).
enum SenderHaltReaction {
  /// Nothing changes.
  none,

  /// The halt came from a controller that restarted under the run. The
  /// restart ended the run, and the halt is the state the controller came
  /// up in.
  stopAfterExternalReset,

  /// The run failed with the halt.
  fail,
}

/// What a halt of the machine means for a run the controller paces
/// ([ProgramExecutionPolicy.onControllerHalt]).
enum ControllerHaltReaction {
  /// Nothing changes.
  none,

  /// The run failed with the halt.
  fail,

  /// The halt stopped a program the controller was running or holding. It
  /// ends as an abort, with the line the interpreter read and the line
  /// the machine rests at.
  abort,

  /// The halt stopped the drain of an abort: the machine is at rest.
  finalizeAbort,
}

/// Where an operator's Resume or Stop goes.
enum ControlRoute {
  /// To the run in progress, which moves to its next phase.
  run,

  /// To the controller alone. No run of the app's owns the motion, as when
  /// the app connects to a machine held under a run whose link closed, so
  /// the request changes no run state.
  controller,

  /// Nowhere, because the same request is already being carried out.
  inFlight,

  /// Nowhere: the request is refused.
  refused,
}

/// The rules of program execution, as pure decisions (§spec:program-execution,
/// §spec:execution-pacing).
///
/// Each function takes the facts and returns a verdict. It reads no clock,
/// holds no state, and performs no effect, so every branch is testable as
/// a table. The caller gathers the facts and carries out the verdict.
abstract final class ProgramExecutionPolicy {
  /// Whether a start request is refused, and why. Null when it may start.
  ///
  /// Checks run in a fixed order, so the operator hears the most basic
  /// obstacle first: an alarm before settings that have not loaded.
  ///
  /// [canRunProgram] is whether the controller reports that it can run a
  /// program, before the lifecycle withholds that for
  /// [configurationOwed] or [reportInches]. The lifecycle withholds the
  /// capability for either, so each is refused here by name.
  ///
  /// [jogActive] is whether a jog is active (§spec:jogging). The controller
  /// reports idle for a moment after a jog line goes, so its state alone
  /// does not show the jog, and a run fed under it would hold the buffer
  /// the jog cancel discards.
  ///
  /// [selectedProgram] is the program the file repository holds selected,
  /// and [validatedProgram] the program the validation verdict is for
  /// ([verdictCoversSelection]). [validationBlocksStart] describes that
  /// verdict, so it is read only once the verdict is for the selection.
  static StartRefusal? refuseStart({
    required RunPhase phase,
    required bool configurationOwed,
    required bool reportInches,
    required bool canRunProgram,
    required bool jogActive,
    required GCodeFile? selectedProgram,
    required GCodeFile? validatedProgram,
    required bool validationBlocksStart,
  }) {
    // An ended run is a record of the last run, not a run in progress, and
    // a start over it ends the record (§spec:derived-state).
    if (phase != RunPhase.notRunning && phase != RunPhase.ended) {
      return StartRefusal.notIdle;
    }
    if (!canRunProgram) return StartRefusal.machineNotReady;
    if (configurationOwed) return StartRefusal.configurationOwed;
    if (reportInches) return StartRefusal.inchReports;
    if (jogActive) return StartRefusal.jogActive;
    if (!verdictCoversSelection(
      selectedProgram: selectedProgram,
      validatedProgram: validatedProgram,
    )) {
      return StartRefusal.programNotValidated;
    }
    if (validationBlocksStart) return StartRefusal.validationBlocked;
    return null;
  }

  /// Whether a run in [phase] holds its program (§spec:program-library).
  ///
  /// From its start until it ends, a run is running its program, holding
  /// it, or bringing it to rest, so another program shall not replace it
  /// on screen or, on a controller-paced backend, on the controller. An
  /// ended or interrupted run is a record of a run and holds nothing.
  static bool runHoldsProgram(RunPhase phase) => switch (phase) {
    RunPhase.notRunning || RunPhase.ended || RunPhase.interrupted => false,
    RunPhase.starting ||
    RunPhase.running ||
    RunPhase.paused ||
    RunPhase.toolChange ||
    RunPhase.aborting ||
    RunPhase.stopping ||
    RunPhase.stopUnconfirmed => true,
  };

  /// Whether the validation verdict is for the selected program
  /// (§spec:pre-run-validation).
  ///
  /// A program is its path and its bytes, so the same path read again
  /// after an edit is another program. [validatedProgram] is null while
  /// the selected program is read, after it could not be read, and when
  /// no verdict stands. With nothing selected there is no program to
  /// refuse, and the start finds no file to run.
  static bool verdictCoversSelection({
    required GCodeFile? selectedProgram,
    required GCodeFile? validatedProgram,
  }) => selectedProgram == null || selectedProgram == validatedProgram;

  /// What the machine's reported activity means for a run the sender
  /// feeds, in [phase].
  ///
  /// [machineIdle] and [toolChanging] describe the report. The run ends
  /// when the feed has finished ([feedDone]) and the machine returns to
  /// idle, because the controller still has buffered motion to drain. The
  /// caller completes it only once the link's record confirms the rest
  /// (§spec:program-execution "Completion rule").
  ///
  /// [controllerRestarted] is true when the controller started up after
  /// the run began. It is judged before anything the report says, as it
  /// is for a halt ([onSenderHalt]) and for the banner itself, so the
  /// verdict is the same whichever of the three is handled first: the
  /// idle after a reset reads the same as the idle after the last line.
  ///
  /// A sender-paced run is running, paused, or waiting on a tool change.
  /// Its runner reports no other phase, and none other is judged.
  static SenderActivityReaction onSenderActivity({
    required RunPhase phase,
    required bool machineIdle,
    required bool toolChanging,
    required bool feedDone,
    required bool controllerRestarted,
  }) {
    switch (phase) {
      case RunPhase.running:
        if (controllerRestarted) {
          return SenderActivityReaction.stopAfterExternalReset;
        }
        if (toolChanging) return SenderActivityReaction.enterToolChange;
        return feedDone && machineIdle
            ? SenderActivityReaction.complete
            : SenderActivityReaction.none;
      case RunPhase.paused:
      case RunPhase.toolChange:
        return controllerRestarted || machineIdle
            ? SenderActivityReaction.stopAfterExternalReset
            : SenderActivityReaction.none;
      case RunPhase.notRunning:
      case RunPhase.starting:
      case RunPhase.aborting:
      case RunPhase.stopping:
      case RunPhase.stopUnconfirmed:
      case RunPhase.ended:
      case RunPhase.interrupted:
        return SenderActivityReaction.none;
    }
  }

  /// What the machine's reported activity means for a run the controller
  /// paces, in [phase].
  ///
  /// [machineIdle] and [toolChanging] describe the report. The run has no
  /// feed: it ends at idle, and completes only if the controller read the
  /// program to its end ([readFrontierReachedEnd]). An interpreter abort
  /// returns to idle exactly as a clean finish does, so idle alone proves
  /// nothing.
  ///
  /// A start waits for the controller to be seen executing, so an idle
  /// report under it means "not started yet". The controller reports the
  /// state of its own interpreter after a restart, so a restart is no
  /// input here.
  static ControllerActivityReaction onControllerActivity({
    required RunPhase phase,
    required bool machineIdle,
    required bool toolChanging,
    required bool readFrontierReachedEnd,
  }) {
    switch (phase) {
      case RunPhase.running:
        if (toolChanging) return ControllerActivityReaction.enterToolChange;
        if (!machineIdle) return ControllerActivityReaction.none;
        return readFrontierReachedEnd
            ? ControllerActivityReaction.complete
            : ControllerActivityReaction.failAtIdle;
      case RunPhase.aborting:
        return machineIdle
            ? ControllerActivityReaction.finalizeAbort
            : ControllerActivityReaction.none;
      case RunPhase.paused:
      case RunPhase.toolChange:
        return machineIdle
            ? ControllerActivityReaction.stopAfterExternalReset
            : ControllerActivityReaction.none;
      case RunPhase.notRunning:
      case RunPhase.starting:
      case RunPhase.stopping:
      case RunPhase.stopUnconfirmed:
      case RunPhase.ended:
      case RunPhase.interrupted:
        return ControllerActivityReaction.none;
    }
  }

  /// What a halt of the machine means for a run the sender feeds, in
  /// [phase]: an alarm, an e-stop, or the machine turning off.
  ///
  /// A restart is judged first ([controllerRestarted]): a controller reset
  /// under motion comes up in alarm, and that alarm is a consequence of
  /// the restart, not a failure of the program. So a reset reads as
  /// stopped whether its banner or its alarm is handled first
  /// (§spec:program-execution "External State Reconciliation").
  ///
  /// Otherwise the run failed. Every halt ends a sender's run the same
  /// way, because the sender has no line of the controller's to report
  /// for one that stops all motion.
  static SenderHaltReaction onSenderHalt({
    required RunPhase phase,
    required bool controllerRestarted,
  }) => switch (phase) {
    RunPhase.running || RunPhase.paused || RunPhase.toolChange =>
      controllerRestarted
          ? SenderHaltReaction.stopAfterExternalReset
          : SenderHaltReaction.fail,
    RunPhase.notRunning ||
    RunPhase.starting ||
    RunPhase.aborting ||
    RunPhase.stopping ||
    RunPhase.stopUnconfirmed ||
    RunPhase.ended ||
    RunPhase.interrupted => SenderHaltReaction.none,
  };

  /// What a halt of the machine means for a run the controller paces, in
  /// [phase].
  ///
  /// An alarm under a run that is executing, paused, or waiting on a tool
  /// change is a failed run. In any other phase the alarm is not an
  /// execution concern.
  ///
  /// [stopsAllMotion] is true for an e-stop and for the machine turning
  /// off. Such a halt also ends a start not yet confirmed and an abort's
  /// drain. Under a program the controller was running or holding it ends
  /// the run as an abort, because only the abort reports the lines the
  /// controller reached (§spec:linuxcnc-program-execution).
  static ControllerHaltReaction onControllerHalt({
    required RunPhase phase,
    required bool stopsAllMotion,
  }) => switch (phase) {
    RunPhase.running || RunPhase.paused || RunPhase.toolChange =>
      stopsAllMotion
          ? ControllerHaltReaction.abort
          : ControllerHaltReaction.fail,
    RunPhase.starting =>
      stopsAllMotion
          ? ControllerHaltReaction.fail
          : ControllerHaltReaction.none,
    RunPhase.aborting =>
      stopsAllMotion
          ? ControllerHaltReaction.finalizeAbort
          : ControllerHaltReaction.none,
    // A stop in flight reads as ended (§spec:program-execution).
    RunPhase.notRunning ||
    RunPhase.stopping ||
    RunPhase.stopUnconfirmed ||
    RunPhase.ended ||
    RunPhase.interrupted => ControllerHaltReaction.none,
  };

  /// Whether the machine is overdue to come to rest: the completion window
  /// closed with the feed finished and the run still executing.
  static bool completionOverdue({
    required RunPhase phase,
    required bool streamingComplete,
  }) => phase == RunPhase.running && streamingComplete;

  /// Whether a jog cancel may be sent (§spec:jogging).
  ///
  /// [jogActive] is whether a jog of the operator's is in progress. A jog
  /// in motion is always cancelled: stopping the machine outranks the
  /// program lines a cancel discards. A start is refused while a jog is
  /// active ([refuseStart]), so the two meet only if that rule fails.
  ///
  /// With no jog to stop, the cancel is withheld while lines of a run wait
  /// in the receive buffer: [unansweredRunLines] fed and not answered.
  /// grblHAL discards that whole buffer at a jog cancel and answers none of
  /// it, so a run in progress would wait for replies that never come, and
  /// a run that ended in error would lose lines the controller still
  /// executes.
  ///
  /// The link's record counts only the lines a sender-paced run fed, so the
  /// count says by itself that such lines wait there. The rule takes no
  /// pacing: a run that has ended is paced by no one, and its lines still
  /// hold the buffer.
  static bool mayCancelJog({
    required bool jogActive,
    required int unansweredRunLines,
  }) => jogActive || unansweredRunLines == 0;

  /// Whether a jog may start (§spec:jogging).
  ///
  /// [machineCanJog] is whether the controller is in a state a jog may
  /// start from. [runExcludesJog] is whether a run excludes one: a run
  /// whose runner says so, or a start past the gate that has not yet shown
  /// its run, whose pacing is not yet known.
  ///
  /// Whatever the run, a jog does not start while [unansweredRunLines] of
  /// a run are in the controller's buffer: a run that ended in error
  /// leaves its lines there, the controller still executes them, and the
  /// jog's cancel would discard them along with the jog.
  static bool mayJog({
    required bool machineCanJog,
    required bool runExcludesJog,
    required int unansweredRunLines,
  }) => machineCanJog && unansweredRunLines == 0 && !runExcludesJog;

  /// Whether [activity] shows the machine moving, held, or waiting: a
  /// report Stop has something to stop in.
  static bool machineInMotion(ActivityState? activity) => switch (activity) {
    ActivityExecuting() ||
    ActivityHolding() ||
    ActivityToolChanging() ||
    ActivityWaiting() => true,
    _ => false,
  };

  /// Where a Resume request goes in [phase], with the controller reporting
  /// [activity], null when it reports none.
  ///
  /// [machineCanResume] is whether the controller offers the resume now
  /// (§spec:capability-provenance). A controller that reports a hold and
  /// offers no resume would ignore the request, so that hold refuses
  /// Resume in every phase, as a decelerating one does.
  ///
  /// The controller ignores a cycle start while a hold decelerates, and a
  /// stop in flight or not yet confirmed is not to be undone, so all three
  /// refuse Resume rather than show it taken. Otherwise a paused run
  /// resumes, as does a running run the controller holds. With no run in
  /// progress, a hold that has stopped the machine
  /// is released by the controller, because the controller owns the hold
  /// and it outlives the link that set it. Anything else is refused.
  static ControlRoute onResume({
    required RunPhase phase,
    required ActivityState? activity,
    required bool machineCanResume,
  }) {
    final hold = activity is ActivityHolding ? activity.phase : null;
    if (hold == HoldPhase.decelerating) return ControlRoute.refused;
    if (hold == HoldPhase.complete && !machineCanResume) {
      return ControlRoute.refused;
    }
    return switch (phase) {
      RunPhase.paused => ControlRoute.run,
      // A hold from the controller's own button or console reaches a
      // running run only as a report, so the run still reads running.
      RunPhase.running =>
        hold == HoldPhase.complete ? ControlRoute.run : ControlRoute.refused,
      RunPhase.notRunning || RunPhase.ended || RunPhase.interrupted =>
        hold == HoldPhase.complete
            ? ControlRoute.controller
            : ControlRoute.refused,
      RunPhase.starting ||
      RunPhase.toolChange ||
      RunPhase.aborting ||
      RunPhase.stopping ||
      RunPhase.stopUnconfirmed => ControlRoute.refused,
    };
  }

  /// Where a Stop request goes in [phase], with the controller reporting
  /// [activity], null when it reports none.
  ///
  /// Stop is honoured whenever the machine may move. A run in progress
  /// stops in every phase, a start not yet confirmed and an abort still
  /// draining included, whatever the last report says. With no run in
  /// progress, or after a stop the controller did not confirm, a machine
  /// in motion, held, or waiting ([machineInMotion]) is stopped by the
  /// controller, for the reason [onResume] gives, while the controller
  /// offers the abort ([machineCanAbort], §spec:capability-provenance). A
  /// second Stop while one is in flight sends nothing more. Only a machine
  /// at rest with no run, or one whose controller offers no abort, refuses
  /// it.
  ///
  /// A run in progress does not read [machineCanAbort]: the run is the
  /// app's own record that the machine may move, and the last report can
  /// be older than the run.
  static ControlRoute onStop({
    required RunPhase phase,
    required ActivityState? activity,
    required bool machineCanAbort,
  }) => switch (phase) {
    RunPhase.starting ||
    RunPhase.running ||
    RunPhase.paused ||
    RunPhase.toolChange ||
    RunPhase.aborting => ControlRoute.run,
    RunPhase.stopping => ControlRoute.inFlight,
    RunPhase.notRunning ||
    RunPhase.ended ||
    RunPhase.interrupted ||
    RunPhase.stopUnconfirmed =>
      machineInMotion(activity) && machineCanAbort
          ? ControlRoute.controller
          : ControlRoute.refused,
  };

  /// The read frontier after the controller reports [reportedReadLine]
  /// (1-based, null when the controller reports none), or null when the
  /// report does not advance it.
  ///
  /// The frontier only moves forward: a report at or behind [current]
  /// (0-based, null when unknown) is ignored, as is a non-positive line or
  /// none. A run's frontier records how far the interpreter read, so the
  /// controller dropping its read line at Idle leaves it in place for the
  /// end-of-file test.
  static int? advancedReadFrontier({
    required int? current,
    required int? reportedReadLine,
  }) => _ifAhead(reportedLineIndex(reportedReadLine), current: current);

  /// [line] when it is ahead of [current], or the first line known.
  /// Otherwise null.
  static int? _ifAhead(int? line, {required int? current}) =>
      line != null && (current == null || line > current) ? line : null;

  /// The 0-based file line index of [reportedLine], a line a controller
  /// reports 1-based, or null when it reports none: null or a non-positive
  /// value.
  static int? reportedLineIndex(int? reportedLine) =>
      (reportedLine != null && reportedLine > 0) ? reportedLine - 1 : null;

  /// Whether the controller's read frontier reached the program's last
  /// line (§spec:linuxcnc-program-execution).
  ///
  /// [frontierLineIndex] is the 0-based line the interpreter has read up
  /// to, or null when unknown. The last line is the highest non-blank line
  /// of [programLines]: trailing blanks from a final newline never become
  /// a read frontier.
  static bool readFrontierReachedEnd(
    int? frontierLineIndex,
    List<String> programLines,
  ) {
    final lastLineIndex = lastProgramLineIndex(programLines);
    if (lastLineIndex == null) return false;
    return readFrontierReachedLine(frontierLineIndex, lastLineIndex);
  }

  /// Whether the controller's read frontier reached [lastLineIndex], the
  /// program's last line of code ([lastProgramLineIndex]), for a caller
  /// that has already found it. False while the frontier is unknown.
  static bool readFrontierReachedLine(
    int? frontierLineIndex,
    int lastLineIndex,
  ) => frontierLineIndex != null && frontierLineIndex >= lastLineIndex;

  /// 0-based index of the last non-blank line in [lines], or null when the
  /// program has no code.
  static int? lastProgramLineIndex(List<String> lines) {
    for (var i = lines.length - 1; i >= 0; i--) {
      if (lines[i].trim().isNotEmpty) return i;
    }
    return null;
  }

  /// The line a run's cursor stands on after the controller reports
  /// [reported], from [current], the line it stands on now. Null when
  /// neither names a line.
  ///
  /// The cursor stands on the line the run reads the report as
  /// ([reportedLines]). While execution is [held], it stands on the
  /// holding command after that line ([heldLineIndex], which reads
  /// [programLines], [motionIndexByFileLine] and [optionalStop]). A report
  /// that names no line, or one behind the cursor, leaves it in place.
  static int? cursorAfterReport({
    required int? current,
    required int reported,
    required ReportedLines reportedLines,
    required bool held,
    required bool optionalStop,
    required List<String> programLines,
    required Map<int, int> motionIndexByFileLine,
  }) {
    final line = reportedLines.fileLineIndex(reported);
    if (line == null) return current;
    final executing = held
        ? heldLineIndex(
            motionLineIndex: line,
            programLines: programLines,
            motionIndexByFileLine: motionIndexByFileLine,
            optionalStop: optionalStop,
          )
        : line;
    return furthestLineIndex(executing, current: current);
  }

  /// The further of [line] and [current], or the one that is known. A run's
  /// cursor only moves on, because reports and the lines inferred from
  /// replies can arrive after a later line was shown.
  static int? furthestLineIndex(int? line, {required int? current}) =>
      _ifAhead(line, current: current) ?? current;

  /// The executing line during a hold the backend reports without its
  /// line (§spec:program-execution, held line).
  ///
  /// Returns the first holding command (`M0`, `M6`, `M60`, and `M1` while
  /// [optionalStop] is on) after [motionLineIndex], the 0-based line motion
  /// is executing, and before the next motion line, or [motionLineIndex]
  /// when none lies between them. [motionIndexByFileLine]
  /// maps each line of [programLines] to its motion command, so the next
  /// motion line is the first whose index differs. A line it does not map
  /// ends the search.
  static int heldLineIndex({
    required int motionLineIndex,
    required List<String> programLines,
    required Map<int, int> motionIndexByFileLine,
    bool optionalStop = false,
  }) {
    final motion = motionIndexByFileLine[motionLineIndex];
    if (motion == null) return motionLineIndex;
    for (var i = motionLineIndex + 1; i < programLines.length; i++) {
      if (motionIndexByFileLine[i] != motion) break;
      if (_holdsExecution(programLines[i], optionalStop: optionalStop)) {
        return i;
      }
    }
    return motionLineIndex;
  }

  /// Whether [line] runs a command that holds execution without moving
  /// the machine: a program pause or a tool change.
  ///
  /// An `M1` holds only while [optionalStop] is on, which the controller
  /// reports with the hold (§spec:linuxcnc-program-execution).
  static bool _holdsExecution(String line, {required bool optionalStop}) {
    final code = GCodeComments.withoutBlockDelete(GCodeComments.strip(line));
    return _mWord.allMatches(code).any((match) {
      final number = int.parse(match.group(1)!);
      return _holdingMCodes.contains(number) ||
          (optionalStop && number == _optionalStopMCode);
    });
  }

  /// The M code of the optional stop, which holds only while optional stop
  /// is on.
  static const int _optionalStopMCode = 1;

  /// An M word and its number.
  static final RegExp _mWord = RegExp(r'M\s*(\d+)', caseSensitive: false);

  /// The M codes that hold execution whatever the controller's switches:
  /// `M0` pauses the program, `M6` changes the tool, and `M60` pauses for
  /// a pallet change.
  static const Set<int> _holdingMCodes = {0, 6, 60};
}
