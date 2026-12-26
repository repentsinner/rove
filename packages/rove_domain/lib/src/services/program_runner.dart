import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:equatable/equatable.dart';

import 'program_execution_policy.dart';

/// Runs [callback] once [delay] has passed, and returns the call that
/// cancels it before then.
///
/// The app supplies it (§spec:layer-purity-enforcement): domain code
/// creates no timer, so a runner that has to wait on the controller takes
/// its waiting through this port.
typedef ScheduleOnce =
    void Function() Function(Duration delay, void Function() callback);

/// Runs a program on the connected controller (§spec:backend-seam).
///
/// One runner exists per [ProgramPacing], and the caller selects one by
/// the connected backend's pacing. That is all a caller knows of pacing:
/// the operator's run, pause, resume, and stop intent is the same for
/// every runner, and nothing below names how a runner carries it out.
///
/// A caller may rely on this:
///
/// - A runner drives one program at a time. [start] begins a run, the
///   control methods act on it, and [reset] forgets it. A run may also
///   appear with no start, when the runner finds one in progress on the
///   controller.
/// - The runner owns the run's [status] (§spec:execution-pacing). The
///   caller tells it what the machine reports ([observeMachine]) and when
///   the link closes ([linkClosed]), and shows the status the runner
///   makes of them. It judges none of them itself.
/// - A run the runner ends does so as an outcome, which stands until the
///   caller answers it ([runEnded]). A run the runner ended short of its
///   program feeds the controller nothing more.
abstract interface class ProgramRunner {
  /// Begin running [file].
  Future<Result<ProgramRunPlan, ProgramError>> start(GCodeFile file);

  /// Where the run stands.
  RunStatus get status;

  /// Emits [status] each time it changes, and again when [plan] changes
  /// under a status that stays. Delivered synchronously, so a listener
  /// reads the runner as the change left it.
  Stream<RunStatus> get statusChanges;

  /// What the run in progress consists of, or null with no run. A run the
  /// runner took up from the controller has a plan no start returned, and
  /// a run shown before its program's bytes were held takes a new plan
  /// once they are.
  ProgramRunPlan? get plan;

  /// Whether a jog may not start under the run as it stands
  /// (§spec:jogging). False with no run in progress.
  bool get excludesJog;

  /// Takes a report of the machine into the run's [status]: its [safety]
  /// and its [activity].
  ///
  /// The caller reports every one the controller shows on the open link,
  /// in the order it showed them, and withholds none. What a report means
  /// for the run is the runner's to decide, a halt of the machine
  /// included: the same idle report may complete a run, abort it, or
  /// change nothing.
  void observeMachine({
    required SafetyState safety,
    required ActivityState activity,
  });

  /// Tells the runner the link to the controller closed
  /// (§spec:derived-state).
  ///
  /// No run is in progress afterwards. A run that cannot be taken up
  /// again ends as [RunInterrupted], and any other clears to
  /// [RunNotRunning], as does an outcome still standing.
  void linkClosed();

  /// Tells the runner the caller ended the run for a reason of its own, as
  /// for a line the link did not send, or has shown the outcome the runner
  /// reported. The [status] returns to [RunNotRunning], and the control
  /// methods still reach the controller.
  void runEnded();

  /// Pause the run. Returns whether the controller accepted the request.
  Future<bool> pause();

  /// Resume a paused run. Returns whether the controller accepted the
  /// request.
  Future<bool> resume();

  /// Abort the run. Returns whether the controller accepted the request.
  Future<bool> stop();

  /// Acknowledge a manual tool change so the run continues. Returns
  /// whether the controller accepted the request.
  Future<bool> confirmToolChange();

  /// Forget the current run so the next one starts fresh.
  void reset();

  /// Stops following the controller and closes [statusChanges]. The runner
  /// is not used again.
  void dispose();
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

/// What a run consists of: one a start began, or one its runner took up
/// from the controller.
class ProgramRunPlan {
  /// Progress denominator: the number of commands fed when the app feeds
  /// the run, the file's line count when the controller runs its own
  /// copy.
  final int totalCommands;

  /// Progress of the run's feed. Empty when the app feeds nothing,
  /// because the controller then reports its own position.
  ///
  /// The feed runs while the caller listens, and its runner learns that
  /// the feed has finished as this stream closes, so the caller listens
  /// for the length of the run.
  final Stream<StreamingProgress> progress;

  /// Reads the line numbers the controller reports during the run.
  final ReportedLines reportedLines;

  /// Original program lines (including comments and blanks) for display.
  final List<String> programLines;

  /// Maps file line index (0-based) to 0-based motion command index.
  final Map<int, int> commandToMotionIndex;

  /// Count of motion commands in the program.
  final int totalMotionCommands;

  /// The program the plan was made from.
  final GCodeFile program;

  /// Where a start opened the program on the controller, or null when the
  /// runner opened nothing there (a run the app feeds, or one taken up).
  final String? controllerPath;

  const ProgramRunPlan({
    required this.program,
    required this.totalCommands,
    required this.progress,
    required this.programLines,
    required this.commandToMotionIndex,
    required this.totalMotionCommands,
    required this.reportedLines,
    this.controllerPath,
  });
}

/// Where a run stands, as its [ProgramRunner] reports it, without naming
/// who paces it (§spec:execution-pacing).
///
/// A run is not running, then in progress ([RunStarting], [RunRunning],
/// [RunPaused], [RunToolChange], [RunAborting]), then ended in one of the
/// outcomes ([RunCompleted], [RunStopped], [RunAborted], [RunFailed],
/// [RunInterrupted], [RunStartRefused]). An outcome stands until the
/// caller answers it with [ProgramRunner.runEnded] or
/// [ProgramRunner.reset], or another run begins.
sealed class RunStatus extends Equatable {
  const RunStatus();

  /// The run phase the execution rules read for this status
  /// ([ProgramExecutionPolicy]). An outcome is no run in progress.
  RunPhase get phase => switch (this) {
    RunStarting() => RunPhase.starting,
    RunRunning() => RunPhase.running,
    RunPaused() => RunPhase.paused,
    RunToolChange() => RunPhase.toolChange,
    RunAborting() => RunPhase.aborting,
    RunNotRunning() ||
    RunCompleted() ||
    RunStopped() ||
    RunAborted() ||
    RunFailed() ||
    RunInterrupted() ||
    RunStartRefused() => RunPhase.notRunning,
  };

  /// Whether a run is in progress.
  bool get inProgress => phase != RunPhase.notRunning;

  @override
  List<Object?> get props => const [];
}

/// No run, and no outcome waiting to be answered.
final class RunNotRunning extends RunStatus {
  const RunNotRunning();
}

/// A start was sent and the controller has not been seen executing the
/// program.
final class RunStarting extends RunStatus {
  const RunStarting();
}

/// The program is executing.
final class RunRunning extends RunStatus {
  /// Whether the controller holds all that is left of the program, so the
  /// run waits only on the machine coming to rest. False from a runner
  /// that cannot tell.
  final bool finishing;

  const RunRunning({this.finishing = false});

  @override
  List<Object?> get props => [finishing];
}

/// The run is held and may resume.
final class RunPaused extends RunStatus {
  const RunPaused();
}

/// The controller waits on the operator to change a tool.
final class RunToolChange extends RunStatus {
  const RunToolChange();
}

/// The controller stopped reading the program at a fault, and the motion
/// it had committed is draining to rest.
final class RunAborting extends RunStatus {
  /// The 0-based line the controller had read up to when it faulted, or
  /// null when unknown.
  final int? faultLineIndex;

  /// The controller's message for the fault, or null when it gave none.
  final String? controllerMessage;

  const RunAborting({this.faultLineIndex, this.controllerMessage});

  @override
  List<Object?> get props => [faultLineIndex, controllerMessage];
}

/// The program ran to its end and the machine is at rest.
final class RunCompleted extends RunStatus {
  const RunCompleted();
}

/// Something outside the app ended the run: the controller was reset, or
/// the program was closed on it.
final class RunStopped extends RunStatus {
  const RunStopped();
}

/// The controller ended the run short of the program's end, and the
/// machine is at rest. The runner reports the line the controller had
/// reached.
final class RunAborted extends RunStatus {
  /// The 0-based line the controller had read up to, or null when unknown.
  final int? faultLineIndex;

  /// The controller's message for the fault, or null when it gave none.
  final String? controllerMessage;

  /// The halt of the machine that stopped the run, or null when the
  /// controller ended it with the machine in order.
  final MachineHalt? haltedBy;

  const RunAborted({
    this.faultLineIndex,
    this.controllerMessage,
    this.haltedBy,
  });

  @override
  List<Object?> get props => [faultLineIndex, controllerMessage, haltedBy];
}

/// A halt of the machine ended the run, and the runner has no line of the
/// controller's to report for it.
final class RunFailed extends RunStatus {
  /// What halted the machine.
  final MachineHalt halt;

  /// The controller's code for an alarm, or null when it gave none and
  /// when [halt] is no alarm.
  final int? alarmCode;

  const RunFailed(this.halt, {this.alarmCode});

  @override
  List<Object?> get props => [halt, alarmCode];
}

/// The link closed under the run, and nothing holds the rest of it: the
/// run is over and cannot be taken up where it left off.
final class RunInterrupted extends RunStatus {
  const RunInterrupted();
}

/// What halted the machine under a run.
enum MachineHalt {
  /// The controller raised an alarm.
  alarm,

  /// An emergency stop.
  eStop,

  /// The machine turned off with no e-stop behind it.
  machineOff;

  /// Whether the halt stops all motion, whatever the run was doing: an
  /// e-stop does, and the machine turning off stops it as an e-stop does.
  /// An alarm is the controller's own verdict on the run it was executing.
  bool get stopsAllMotion => this != MachineHalt.alarm;
}

/// The controller accepted the start request and did not begin the
/// program.
final class RunStartRefused extends RunStatus {
  /// Why, as far as the runner can tell, for the operator.
  final String message;

  const RunStartRefused(this.message);

  @override
  List<Object?> get props => [message];
}

/// Program execution error types
enum ProgramErrorType {
  machineNotReady,
  noFileSelected,
  invalidFile,
  communicationFailed,
  executionFailed,
}

/// Program execution error: its kind and its account
class ProgramError {
  final ProgramErrorType type;
  final String message;

  const ProgramError({required this.type, required this.message});

  @override
  String toString() => 'ProgramError($type): $message';
}
