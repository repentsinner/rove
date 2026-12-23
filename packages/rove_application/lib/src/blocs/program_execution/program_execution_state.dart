part of 'program_execution_bloc.dart';

/// States for the Program Execution BLoC
@immutable
sealed class ProgramExecutionState extends Equatable {
  /// Whether a run holds the link in this state: it is starting, feeding
  /// or running, paused, in a tool change, or being stopped. A query sent
  /// then would take turns with the run's lines (§spec:derived-state).
  bool get holdsLink => switch (this) {
    ProgramExecutionStarting() ||
    ProgramExecutionRunning() ||
    ProgramExecutionPaused() ||
    ProgramExecutionToolChange() ||
    ProgramExecutionAborting() ||
    ProgramExecutionStopping() => true,
    ProgramExecutionInitial() ||
    ProgramExecutionIdle() ||
    ProgramExecutionStopped() ||
    ProgramExecutionInterrupted() ||
    ProgramExecutionError() ||
    ProgramExecutionCompleted() => false,
  };

  /// Whether this state keeps the run it follows: where the run started
  /// and how far it got. A run in progress, one being started or stopped,
  /// and one that ended short in an alarm or a closed link keep it, so
  /// the operator sees where it stopped. A completed or stopped run, and
  /// no run, keep none.
  bool get keepsRun => switch (this) {
    ProgramExecutionCompleted() ||
    ProgramExecutionStopped() ||
    ProgramExecutionIdle() ||
    ProgramExecutionInitial() => false,
    ProgramExecutionStarting() ||
    ProgramExecutionRunning() ||
    ProgramExecutionPaused() ||
    ProgramExecutionToolChange() ||
    ProgramExecutionAborting() ||
    ProgramExecutionStopping() ||
    ProgramExecutionInterrupted() ||
    ProgramExecutionError() => true,
  };

  const ProgramExecutionState();

  @override
  List<Object?> get props => [];
}

/// Line-based execution progress in [0, 1] (§spec:execution-time-estimation).
///
/// [currentLineIndex] is a 0-based file-line index on both backends, so the
/// denominator must be the program's file-line count — not [totalCommands],
/// which is an executable-command count on grbl and would clamp progress to
/// 1.0 before the job ends on any file with comments/blank lines. The count
/// drops a single trailing empty element from a final newline. Falls back to
/// [totalCommands] when [programLines] is unavailable (e.g. unit fixtures),
/// and to the acknowledged-command ratio when no line index is known.
double _lineBasedProgress({
  required int? currentLineIndex,
  required int commandsAcknowledged,
  required int totalCommands,
  required List<String> programLines,
}) {
  final lineCount = programLines.isEmpty
      ? totalCommands
      : (programLines.last.isEmpty
            ? programLines.length - 1
            : programLines.length);

  if (currentLineIndex case final lineIdx? when lineCount > 0) {
    return ((lineIdx + 1) / lineCount).clamp(0.0, 1.0);
  }
  if (totalCommands == 0) return 0.0;
  return (commandsAcknowledged / totalCommands).clamp(0.0, 1.0);
}

/// A per-state list frozen by [_freezeList].
final class _FrozenList<E> extends UnmodifiableListView<E> {
  _FrozenList(super.source);
}

/// Freeze [list] once. A list this function already froze passes through,
/// so a state derived from another (copyWith, pause, resume) shares the
/// program's lines and streaming errors instead of copying them on every
/// acknowledgement, and the overlay can key its rebuild on the lines'
/// identity (§spec:widget-rebuild-scope).
List<E> _freezeList<E>(List<E> list) =>
    list is _FrozenList<E> ? list : _FrozenList(List.of(list));

/// A line or motion index map frozen by [_freezeIndex].
final class _FrozenIndex extends UnmodifiableMapView<int, int> {
  _FrozenIndex(super.source);
}

/// Freeze [index] once. As with [_freezeList], a map this function already
/// froze passes through, so the program's index maps are shared by every
/// state derived from the first instead of copied on each acknowledgement.
Map<int, int> _freezeIndex(Map<int, int> index) =>
    index is _FrozenIndex ? index : _FrozenIndex(Map.of(index));

/// Initial state - no program execution activity
final class ProgramExecutionInitial extends ProgramExecutionState {
  const ProgramExecutionInitial();
}

/// Program execution is idle and ready
final class ProgramExecutionIdle extends ProgramExecutionState {
  const ProgramExecutionIdle();

  @override
  List<Object?> get props => [];
}

/// Program is starting
final class ProgramExecutionStarting extends ProgramExecutionState {
  final GCodeFile programFile;
  final DateTime startTime;

  const ProgramExecutionStarting({
    required this.programFile,
    required this.startTime,
  });

  @override
  List<Object?> get props => [programFile, startTime];
}

/// Program is actively running
final class ProgramExecutionRunning extends ProgramExecutionState {
  final GCodeFile programFile;
  final int totalCommands;
  final int commandsSent;
  final int commandsAcknowledged;
  final List<StreamingError> streamingErrors;
  final DateTime startTime;
  // owns: the time of the run's latest report, a fact of the run in progress
  final DateTime lastUpdate;

  /// 0-based index of the currently executing command, derived from Ln: reports.
  final int? currentLineIndex;

  /// N-word to command index mapping for line number lookups.
  final Map<int, int> nWordToLineIndex;

  /// Original G-code file lines for display in the file view.
  final List<String> programLines;

  /// Whether all commands have been sent to and acknowledged by the controller.
  /// When true, the machine is still executing from its planner buffer.
  final bool streamingComplete;

  /// Maps file line index (0-based) to 0-based motion command index.
  /// Only executable lines have entries. Used by SceneManager to align
  /// execution cursor with vertex progress.
  final Map<int, int> commandToMotionIndex;

  /// Count of motion commands (G0/G1/G2/G3) — denominator for cursor progress.
  final int totalMotionCommands;

  ProgramExecutionRunning({
    required this.programFile,
    required this.totalCommands,
    required this.commandsSent,
    required this.commandsAcknowledged,
    required this.startTime,
    required this.lastUpdate,
    List<StreamingError> streamingErrors = const [],
    this.currentLineIndex,
    Map<int, int> nWordToLineIndex = const {},
    List<String> programLines = const [],
    this.streamingComplete = false,
    Map<int, int> commandToMotionIndex = const {},
    this.totalMotionCommands = 0,
  }) : streamingErrors = _freezeList(streamingErrors),
       nWordToLineIndex = _freezeIndex(nWordToLineIndex),
       programLines = _freezeList(programLines),
       commandToMotionIndex = _freezeIndex(commandToMotionIndex);

  @override
  List<Object?> get props => [
    programFile,
    totalCommands,
    commandsSent,
    commandsAcknowledged,
    streamingErrors,
    startTime,
    currentLineIndex,
    streamingComplete,
  ];

  /// Calculate execution progress.
  ///
  /// Prefers line-based progress from Ln: reports when available,
  /// falls back to acknowledged-commands ratio.
  double get progress => _lineBasedProgress(
    currentLineIndex: currentLineIndex,
    commandsAcknowledged: commandsAcknowledged,
    totalCommands: totalCommands,
    programLines: programLines,
  );

  /// Returns the estimated time remaining, given [profileTotal], the total
  /// of this program's run time profile.
  ///
  /// The caller reads the total from the profile's owner
  /// ([ProgramExecutionBloc.timeProfileFor]) when it shows the estimate, so
  /// a machine definition that arrives during the run reaches it
  /// (§spec:memoized-derivations). Falls back to the naive command-rate
  /// extrapolation when [profileTotal] is null. [moveProgress], the
  /// progress through the program's motion the active move included,
  /// stands in for the line-based [progress] when the caller has it.
  Duration? estimatedTimeRemaining({
    required Duration? profileTotal,
    double? moveProgress,
  }) {
    // Physics-based profile: scale the total estimate by remaining progress.
    // The cursor is file-line-indexed while the profile's per-segment table is
    // motion-command-indexed, so a direct cumulative lookup misaligns; the
    // fraction-of-total form is endpoint-correct and basis-independent.
    // Per-segment remaining is a fidelity upgrade (§road:execution-time-estimate-fidelity).
    if (profileTotal != null) {
      return profileTotal * (1 - (moveProgress ?? progress));
    }
    // Fallback to naive estimation if no profile
    if (commandsSent == 0 || totalCommands == 0) return null;
    final elapsed = lastUpdate.difference(startTime);
    if (elapsed.inSeconds <= 0) return null;
    final commandsPerSecond = commandsSent / elapsed.inSeconds;
    if (commandsPerSecond <= 0) return null;
    final remaining = totalCommands - commandsSent;

    return Duration(seconds: (remaining / commandsPerSecond).round());
  }

  /// Create a copy with updated fields
  ProgramExecutionRunning copyWith({
    GCodeFile? programFile,
    int? totalCommands,
    int? commandsSent,
    int? commandsAcknowledged,
    List<StreamingError>? streamingErrors,
    DateTime? startTime,
    required DateTime lastUpdate,
    int? currentLineIndex,
    Map<int, int>? nWordToLineIndex,
    List<String>? programLines,
    bool? streamingComplete,
    Map<int, int>? commandToMotionIndex,
    int? totalMotionCommands,
  }) {
    return ProgramExecutionRunning(
      programFile: programFile ?? this.programFile,
      totalCommands: totalCommands ?? this.totalCommands,
      commandsSent: commandsSent ?? this.commandsSent,
      commandsAcknowledged: commandsAcknowledged ?? this.commandsAcknowledged,
      streamingErrors: streamingErrors ?? this.streamingErrors,
      startTime: startTime ?? this.startTime,
      lastUpdate: lastUpdate,
      currentLineIndex: currentLineIndex ?? this.currentLineIndex,
      nWordToLineIndex: nWordToLineIndex ?? this.nWordToLineIndex,
      programLines: programLines ?? this.programLines,
      streamingComplete: streamingComplete ?? this.streamingComplete,
      commandToMotionIndex: commandToMotionIndex ?? this.commandToMotionIndex,
      totalMotionCommands: totalMotionCommands ?? this.totalMotionCommands,
    );
  }
}

/// A run aborting through the committed-motion drain
/// (§spec:linuxcnc-program-execution).
///
/// A LinuxCNC interpreter fault (G-code error, absent-tool M6) stops the
/// interpreter and discards its un-issued buffer, but does not halt the
/// machine instantly: motion already committed to the planner drains to
/// rest while the interpreter sits idle ahead of it. The fault is surfaced
/// immediately, yet the cursor must keep tracking the executing line as the
/// machine cuts on to its resting position. This phase sits between
/// [ProgramExecutionRunning] and the terminal [ProgramExecutionError]; the
/// resting line is captured at Idle (finalize), not at the fault.
///
/// A distinct state (not a flag on Running) keeps the FSM contract explicit:
/// the run is committed to failing, no new lines stream, and the visualizer
/// treats it like Running only for cursor and look-ahead.
final class ProgramExecutionAborting extends ProgramExecutionState {
  final GCodeFile programFile;
  final DateTime startTime;
  final List<StreamingError> streamingErrors;

  /// 0-based executing line, updated by `Ln:` reports through the drain so
  /// the cursor follows the machine to its resting line.
  final int? currentLineIndex;

  /// 0-based interpreter read frontier where the interpreter faulted — the
  /// *error location*, ahead of motion by the read-ahead depth.
  final int? readFrontierLineIndex;

  /// Drained controller/operator message that triggered the abort, if any.
  // owns: the message that started the abort in progress, its evidence
  final String? controllerMessage;

  final Map<int, int> nWordToLineIndex;
  final List<String> programLines;
  final Map<int, int> commandToMotionIndex;
  final int totalMotionCommands;

  ProgramExecutionAborting({
    required this.programFile,
    required this.startTime,
    this.currentLineIndex,
    this.readFrontierLineIndex,
    this.controllerMessage,
    List<StreamingError> streamingErrors = const [],
    Map<int, int> nWordToLineIndex = const {},
    List<String> programLines = const [],
    Map<int, int> commandToMotionIndex = const {},
    this.totalMotionCommands = 0,
  }) : streamingErrors = _freezeList(streamingErrors),
       nWordToLineIndex = _freezeIndex(nWordToLineIndex),
       programLines = _freezeList(programLines),
       commandToMotionIndex = _freezeIndex(commandToMotionIndex);

  @override
  List<Object?> get props => [
    programFile,
    startTime,
    streamingErrors,
    currentLineIndex,
    readFrontierLineIndex,
    controllerMessage,
    totalMotionCommands,
  ];

  ProgramExecutionAborting copyWith({int? currentLineIndex}) {
    return ProgramExecutionAborting(
      programFile: programFile,
      startTime: startTime,
      currentLineIndex: currentLineIndex ?? this.currentLineIndex,
      readFrontierLineIndex: readFrontierLineIndex,
      controllerMessage: controllerMessage,
      streamingErrors: streamingErrors,
      nWordToLineIndex: nWordToLineIndex,
      programLines: programLines,
      commandToMotionIndex: commandToMotionIndex,
      totalMotionCommands: totalMotionCommands,
    );
  }
}

/// What a state that holds a run keeps of it, so the run can go on from
/// where it was held: [ProgramExecutionPaused] and
/// [ProgramExecutionToolChange].
abstract interface class _HeldRun {
  GCodeFile get programFile;
  int get totalCommands;
  int get commandsSent;
  int get commandsAcknowledged;
  List<StreamingError> get streamingErrors;
  DateTime get startTime;
  int? get currentLineIndex;
  Map<int, int> get nWordToLineIndex;
  List<String> get programLines;
  Map<int, int> get commandToMotionIndex;
  int get totalMotionCommands;
}

/// Program is paused (feed hold)
final class ProgramExecutionPaused extends ProgramExecutionState
    implements _HeldRun {
  @override
  final GCodeFile programFile;
  @override
  final int totalCommands;
  @override
  final int commandsSent;
  @override
  final int commandsAcknowledged;
  @override
  final List<StreamingError> streamingErrors;
  @override
  final DateTime startTime;
  @override
  final int? currentLineIndex;
  @override
  final Map<int, int> nWordToLineIndex;
  @override
  final List<String> programLines;
  @override
  final Map<int, int> commandToMotionIndex;
  @override
  final int totalMotionCommands;

  ProgramExecutionPaused({
    required this.programFile,
    required this.totalCommands,
    required this.commandsSent,
    required this.commandsAcknowledged,
    required this.startTime,
    List<StreamingError> streamingErrors = const [],
    this.currentLineIndex,
    Map<int, int> nWordToLineIndex = const {},
    List<String> programLines = const [],
    Map<int, int> commandToMotionIndex = const {},
    this.totalMotionCommands = 0,
  }) : streamingErrors = _freezeList(streamingErrors),
       nWordToLineIndex = _freezeIndex(nWordToLineIndex),
       programLines = _freezeList(programLines),
       commandToMotionIndex = _freezeIndex(commandToMotionIndex);

  @override
  List<Object?> get props => [
    programFile,
    totalCommands,
    commandsSent,
    commandsAcknowledged,
    streamingErrors,
    startTime,
    currentLineIndex,
  ];

  /// Calculate execution progress.
  ///
  /// Prefers line-based progress from Ln: reports when available,
  /// falls back to acknowledged-commands ratio.
  double get progress => _lineBasedProgress(
    currentLineIndex: currentLineIndex,
    commandsAcknowledged: commandsAcknowledged,
    totalCommands: totalCommands,
    programLines: programLines,
  );
}

/// Controller entered Tool state (M6 tool change) — waiting for operator
/// confirmation before resuming.
///
/// Dedicated sealed state (not a flag on Running) because control affordances
/// differ: pause is meaningless, jog is refused (§spec:program-execution),
/// and the primary action is "confirm tool change." Forces every UI consumer
/// to handle tool change explicitly.
final class ProgramExecutionToolChange extends ProgramExecutionState
    implements _HeldRun {
  @override
  final GCodeFile programFile;
  @override
  final int totalCommands;
  @override
  final int commandsSent;
  @override
  final int commandsAcknowledged;
  @override
  final List<StreamingError> streamingErrors;
  @override
  final DateTime startTime;
  @override
  final int? currentLineIndex;
  @override
  final Map<int, int> nWordToLineIndex;
  @override
  final List<String> programLines;
  @override
  final Map<int, int> commandToMotionIndex;
  @override
  final int totalMotionCommands;

  /// T word from the M6 line, if known.
  final int? targetToolNumber;

  /// Machine position at the moment M6 was encountered. Used for
  /// return routing after tool change.
  final MachinePosition? preChangePosition;

  ProgramExecutionToolChange({
    required this.programFile,
    required this.totalCommands,
    required this.commandsSent,
    required this.commandsAcknowledged,
    required this.startTime,
    List<StreamingError> streamingErrors = const [],
    this.currentLineIndex,
    Map<int, int> nWordToLineIndex = const {},
    List<String> programLines = const [],
    Map<int, int> commandToMotionIndex = const {},
    this.totalMotionCommands = 0,
    this.targetToolNumber,
    this.preChangePosition,
  }) : streamingErrors = _freezeList(streamingErrors),
       nWordToLineIndex = _freezeIndex(nWordToLineIndex),
       programLines = _freezeList(programLines),
       commandToMotionIndex = _freezeIndex(commandToMotionIndex);

  @override
  List<Object?> get props => [
    programFile,
    totalCommands,
    commandsSent,
    commandsAcknowledged,
    streamingErrors,
    startTime,
    currentLineIndex,
    targetToolNumber,
    preChangePosition,
  ];

  /// Calculate execution progress.
  double get progress => _lineBasedProgress(
    currentLineIndex: currentLineIndex,
    commandsAcknowledged: commandsAcknowledged,
    totalCommands: totalCommands,
    programLines: programLines,
  );
}

/// A stop was sent and the controller has not yet shown the machine at
/// rest (§spec:program-execution "Run Control Routing").
final class ProgramExecutionStopping extends ProgramExecutionState {
  /// The run being stopped, or null for a stop sent to the controller with
  /// no run of Rove's in progress.
  final GCodeFile? programFile;
  final DateTime stopTime;

  const ProgramExecutionStopping({
    required this.programFile,
    required this.stopTime,
  });

  @override
  List<Object?> get props => [programFile, stopTime];
}

/// Program was stopped by the operator before completion
final class ProgramExecutionStopped extends ProgramExecutionState {
  /// The run that stopped, or null for a stop sent to the controller with
  /// no run of Rove's in progress.
  final GCodeFile? programFile;
  final Duration elapsedTime;
  final int? lineReached;
  final int errorCount;

  /// Whether the controller showed the machine at rest after the stop.
  /// False when the stop's window passed with the controller still showing
  /// motion or a hold, so the stop may have been missed.
  final bool confirmed;

  const ProgramExecutionStopped({
    required this.programFile,
    required this.elapsedTime,
    this.lineReached,
    this.errorCount = 0,
    this.confirmed = true,
  });

  @override
  List<Object?> get props => [
    programFile,
    elapsedTime,
    lineReached,
    errorCount,
    confirmed,
  ];
}

/// The link closed under a run its runner reports interrupted
/// (§spec:derived-state).
///
/// Nothing holds the rest of the run, so it is over and cannot be picked
/// up where it left off. The outcome is published as the state is
/// entered.
final class ProgramExecutionInterrupted extends ProgramExecutionState {
  final GCodeFile programFile;
  final Duration elapsedTime;

  /// 0-based file line the run had reached, null when none was reported.
  final int? lineReached;
  final int errorCount;

  const ProgramExecutionInterrupted({
    required this.programFile,
    required this.elapsedTime,
    this.lineReached,
    this.errorCount = 0,
  });

  @override
  List<Object?> get props => [
    programFile,
    elapsedTime,
    lineReached,
    errorCount,
  ];
}

/// Program interrupted by alarm during execution.
///
/// Entered when an alarm fires while the FSM is in Running or Paused. The
/// run's outcome is published as it is entered, and the state returns to
/// Idle in the same step (§spec:derived-state, run outcomes).
final class ProgramExecutionError extends ProgramExecutionState {
  final GCodeFile programFile;
  final int? alarmCode;

  /// Whether an emergency stop ended the run. The outcome stays until the
  /// operator resets it, as an abort's does.
  final bool eStopped;

  /// Whether the machine turning off ended the run. The outcome stays
  /// until the operator resets it, as an e-stop's does.
  final bool machineOff;
  final int? lineReached;
  final int errorCount;
  final DateTime startTime;

  const ProgramExecutionError({
    required this.programFile,
    this.alarmCode,
    this.eStopped = false,
    this.machineOff = false,
    this.lineReached,
    this.errorCount = 0,
    required this.startTime,
  });

  @override
  List<Object?> get props => [
    programFile,
    alarmCode,
    eStopped,
    machineOff,
    lineReached,
    errorCount,
    startTime,
  ];
}

/// Program completed successfully
final class ProgramExecutionCompleted extends ProgramExecutionState {
  final GCodeFile programFile;
  final int totalCommands;
  final List<StreamingError> streamingErrors;
  final DateTime startTime;
  final DateTime completionTime;
  final Duration executionDuration;

  ProgramExecutionCompleted({
    required this.programFile,
    required this.totalCommands,
    required this.startTime,
    required this.completionTime,
    required this.executionDuration,
    List<StreamingError> streamingErrors = const [],
  }) : streamingErrors = _freezeList(streamingErrors);

  @override
  List<Object?> get props => [
    programFile,
    totalCommands,
    streamingErrors,
    startTime,
    completionTime,
    executionDuration,
  ];
}

/// The run phase the execution rules reason about, for [state].
RunPhase runPhaseOf(ProgramExecutionState state) => switch (state) {
  ProgramExecutionInitial() || ProgramExecutionIdle() => RunPhase.notRunning,
  ProgramExecutionStarting() => RunPhase.starting,
  ProgramExecutionRunning() => RunPhase.running,
  ProgramExecutionPaused() => RunPhase.paused,
  ProgramExecutionToolChange() => RunPhase.toolChange,
  ProgramExecutionAborting() => RunPhase.aborting,
  ProgramExecutionStopping() => RunPhase.stopping,
  ProgramExecutionStopped(confirmed: false) => RunPhase.stopUnconfirmed,
  ProgramExecutionStopped() ||
  ProgramExecutionCompleted() ||
  ProgramExecutionError() => RunPhase.ended,
  ProgramExecutionInterrupted() => RunPhase.interrupted,
};

/// Where a Stop and a Resume would go in [execution] with the controller
/// reporting [activity] and offering [capabilities]
/// (§spec:program-execution "Run Control Routing",
/// §spec:capability-provenance).
///
/// The execution bloc routes each request by it, and every run control
/// offers Stop and Resume by it, so a control is offered exactly when its
/// request would go somewhere.
({ControlRoute stop, ControlRoute resume}) runControlRoutes({
  required ProgramExecutionState execution,
  required ActivityState? activity,
  required Set<MachineCapability> capabilities,
}) => _routesIn(
  runPhaseOf(execution),
  activity: activity,
  capabilities: capabilities,
);

/// Where a Stop and a Resume would go while a stop is being written: the
/// stop reads as in flight whatever [runControlRoutes] says of the state
/// it was sent from.
({ControlRoute stop, ControlRoute resume}) runControlRoutesWhileStopping({
  required ActivityState? activity,
  required Set<MachineCapability> capabilities,
}) => _routesIn(
  RunPhase.stopping,
  activity: activity,
  capabilities: capabilities,
);

({ControlRoute stop, ControlRoute resume}) _routesIn(
  RunPhase phase, {
  required ActivityState? activity,
  required Set<MachineCapability> capabilities,
}) => (
  stop: ProgramExecutionPolicy.onStop(
    phase: phase,
    activity: activity,
    machineCanAbort: capabilities.contains(MachineCapability.canAbort),
  ),
  resume: ProgramExecutionPolicy.onResume(
    phase: phase,
    activity: activity,
    machineCanResume: capabilities.contains(MachineCapability.canResume),
  ),
);
