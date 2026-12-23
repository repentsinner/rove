import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

/// Mode the primary run control (sidebar Start/Resume button, visualizer FAB)
/// presents.
enum RunControlMode {
  start,
  resume,

  /// Resume of a hold no run of Rove's owns: motion another client
  /// started, or a run whose link closed. The control names the
  /// controller, so the operator knows Rove is not resuming its own job.
  resumeController,
  running,
  starting,
  stopping,
  toolChange,
}

/// Motion-control affordances for the execution control surfaces.
///
/// The mode comes from the **motion executor** ([ActivityState]), what the
/// machine is physically doing, with the program/interpreter FSM
/// ([ProgramExecutionState]) consulted only for the pre-motion "starting"
/// transient and terminal reset (§spec:program-execution). Pause/feed-hold,
/// Resume, and Stop therefore track motion, not the interpreter: a LinuxCNC
/// interpreter abort keeps motion executing through the read-ahead drain
/// (§spec:linuxcnc-program-execution), so these controls stay live until the
/// machine actually reaches Idle.
///
/// Whether each control is enabled comes from the capability its command
/// needs (§spec:capability-provenance): [MachineCapability.canPause],
/// [MachineCapability.canResume] and [MachineCapability.canAbort].
class ExecutionControlAffordances {
  final bool canFeedHold;
  final bool canResume;
  final bool canStop;
  final RunControlMode mode;

  const ExecutionControlAffordances({
    this.canFeedHold = false,
    this.canResume = false,
    this.canStop = false,
    this.mode = RunControlMode.start,
  });
}

/// Resolve the motion-control affordances from the motion executor, the
/// program FSM and the [capabilities] the controller offers. The single
/// source both the run-job sidebar and the FAB use, so they cannot
/// disagree.
///
/// Stop and Resume are offered exactly when the execution policy would send
/// them ([runControlRoutes], §spec:program-execution "Run Control Routing"),
/// so a control is never offered that would do nothing, and never withheld
/// when its request would be honoured. The policy reads
/// [MachineCapability.canResume], and [MachineCapability.canAbort] for a
/// Stop with no run of the app's. Pause is offered while the machine runs
/// and the controller offers [MachineCapability.canPause].
ExecutionControlAffordances resolveExecutionControls({
  required ActivityState? activity,
  required ProgramExecutionState exec,
  required Set<MachineCapability> capabilities,
}) {
  final routes = runControlRoutes(
    execution: exec,
    activity: activity,
    capabilities: capabilities,
  );
  final canStop = _sends(routes.stop);
  final canResume = _sends(routes.resume);
  final canPause = capabilities.contains(MachineCapability.canPause);

  // Program transients: a start awaiting the controller can still be
  // stopped; a stop in flight shows as Stopping until the controller
  // shows the machine at rest.
  if (exec is ProgramExecutionStarting) {
    return ExecutionControlAffordances(
      canStop: canStop,
      mode: RunControlMode.starting,
    );
  }
  if (exec is ProgramExecutionStopping) {
    return const ExecutionControlAffordances(mode: RunControlMode.stopping);
  }

  // Motion-sourced steady states — the machine's actual activity decides
  // the mode.
  switch (activity) {
    case ActivityHolding():
      return ExecutionControlAffordances(
        canResume: canResume,
        canStop: canStop,
        mode: !canResume
            // A hold still decelerating, a hold the controller offers no
            // resume for, or a stop not confirmed: motion may still be in
            // progress.
            ? RunControlMode.running
            : routes.resume == ControlRoute.controller
            ? RunControlMode.resumeController
            : RunControlMode.resume,
      );
    case ActivityExecuting() || ActivityWaiting():
      // A wait is the program still running, stalled on a condition. The
      // controller says whether it takes a pause there.
      return ExecutionControlAffordances(
        canFeedHold: canPause,
        canStop: canStop,
        mode: RunControlMode.running,
      );
    case ActivityToolChanging():
      return ExecutionControlAffordances(
        canStop: canStop,
        mode: RunControlMode.toolChange,
      );
    default:
      // Idle, Jogging, Homing, Checking, or disconnected (null).
      break;
  }

  // A run in progress while the controller reports no motion (a report
  // between moves, or none yet) is still stoppable and still running.
  if (canStop) {
    return const ExecutionControlAffordances(
      canStop: true,
      mode: RunControlMode.running,
    );
  }

  // Motion idle (fresh file or ready): a run can start, and the start
  // control applies the lifecycle and validation gates.
  return const ExecutionControlAffordances();
}

/// Whether a request routed to [route] is sent.
bool _sends(ControlRoute route) =>
    route == ControlRoute.run || route == ControlRoute.controller;
