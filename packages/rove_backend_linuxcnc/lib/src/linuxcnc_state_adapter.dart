import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart' as lcnc;

/// Maps LinuxCNC native state to protocol-neutral domain state (§spec:machine-state-abstraction,
/// §spec:first-vertical-slice). Peer of [GrblhalStateAdapter] at the §spec:backend-seam seam.
///
/// LinuxCNC decomposes machine state across `task_state`,
/// `interp_state`, `task_mode`, and per-joint flags; this adapter
/// recombines them into the domain's (safety, activity, capabilities)
/// triple:
///
/// - `task_state` ESTOP → [SafetyEStop], cleared by enabling the machine.
///   The snapshot does not report the e-stop input apart from the state,
///   and a machine starts in a software e-stop with no switch pressed, so
///   the input is unknown (§spec:machine-state-abstraction).
/// - `task_state` ESTOP_RESET / OFF → [SafetySleep]: drives
///   de-energized, machine must be turned on. The domain's closest
///   "powered but not operable" state.
/// - Capabilities advertise [MachineCapability.canHome] when the machine
///   is on, enabled, and idle, and [MachineCapability.canJog],
///   [MachineCapability.canRunProgram], [MachineCapability.canSetWorkOffset],
///   and [MachineCapability.canMdi] when it is additionally homed
///   (§spec:linuxcnc-jog-control, §spec:linuxcnc-program-execution,
///   §spec:work-coordinate-control, §spec:mdi-console).
/// - Pause, resume, stop and the feed, rapid and spindle overrides are
///   each advertised where AXIS offers the control and the task layer
///   takes its command (§spec:capability-provenance).
abstract final class LinuxCncStateAdapter {
  /// Adapt a status snapshot's stat block to decomposed domain state.
  static (SafetyState, ActivityState, Set<MachineCapability>) adapt(
    lcnc.LinuxCncStat stat,
  ) => (_adaptSafety(stat), _adaptActivity(stat), _adaptCapabilities(stat));

  /// Machine-level homed status: ALL joints homed (§spec:first-vertical-slice).
  ///
  /// Derived over `stat.joints` (4 on the tandem-Y gantry), never the
  /// axis count (3) — the joint/axis asymmetry is deliberate.
  static bool isHomed(lcnc.LinuxCncStat stat) => stat.allJointsHomed;

  // ── Capabilities ────────────────────────────────────────────────────

  /// Advertise control capabilities for the machine's current state
  /// (§spec:linuxcnc-jog-control). Both jog and Home-All require the machine powered on,
  /// drives enabled, and idle; they differ on homing:
  ///
  /// - [MachineCapability.canHome]: offered while on/enabled/idle
  ///   regardless of homed state — Home-All is the action that *reaches*
  ///   the homed state, so it must be available before homing. The typed
  ///   homing command translates to a bridge `home` frame (§spec:linuxcnc-jog-control), so the
  ///   surface is live, not a dead `$H` leak (§spec:residual-grblhal-leakage).
  /// - [MachineCapability.canJog]: additionally requires the machine
  ///   homed — pre-home joint jogging is part of the deferred joint/axis
  ///   model (§spec:deferred-scope), so jog is offered only once the envelope is known.
  ///   It stays offered while a jog runs; the other operating capabilities
  ///   wait for rest.
  /// - [MachineCapability.canSetWorkOffset] (§spec:work-coordinate-control)
  ///   and [MachineCapability.canMdi] (§spec:mdi-console): both run through
  ///   the MDI interpreter, which LinuxCNC permits only from a homed, idle
  ///   machine — the same homed-and-idle gate the operable check enforces.
  ///
  /// The UI gate (§spec:jogging) greys each control whenever its capability is
  /// absent.
  ///
  /// The machine-power capability is advertised on *every* task_state,
  /// including the non-operable ones (estop/estopReset/off) the operable
  /// gate below returns empty for (§spec:machine-enable-power-control). Exactly one is present at all
  /// times: [MachineCapability.canPowerOff] when the machine is on,
  /// [MachineCapability.canPowerOn] otherwise — encoding both that the
  /// Machine Power control exists and which transition it offers. In
  /// E-stop the adapter still advertises `canPowerOn`; a hardware-latched
  /// E-stop is reported as live state, not gated as a missing capability.
  ///
  /// Each capability follows AXIS, LinuxCNC's reference display, and the
  /// task layer's command acceptance (§spec:capability-provenance):
  ///
  /// - Manual spindle and coolant join home in AXIS's manual group, enabled
  ///   only while the machine is on and the interpreter idle
  ///   (`axis.tcl` `update_state`). The task layer refuses them while not
  ///   ON, and the bridge's switch to manual mode would abort a running MDI
  ///   command. They are not gated on homed.
  /// - Limit override is AXIS's checkbox outside the manual group, enabled
  ///   while any limit is tripped, with an idle interpreter
  ///   (`axis.py` `toggle_override_limits`). It is offered in every
  ///   task_state, because a hard-limit trip takes the machine out of ON
  ///   and the task layer accepts the override there.
  /// - The run controls and the overrides: [_runCapabilities].
  /// - [MachineCapability.canClearAlarm] is never offered. LinuxCNC has no
  ///   unlock command: an e-stop clears by enabling the machine, which the
  ///   power capability covers.
  static Set<MachineCapability> _adaptCapabilities(lcnc.LinuxCncStat stat) => {
    ..._machineCapabilities(stat),
    ..._runCapabilities(stat),
  };

  /// The feed, rapid and spindle overrides, and the pause, resume and stop
  /// of whatever the interpreter runs (§spec:capability-provenance):
  ///
  /// - The overrides are offered in every state. AXIS never disables its
  ///   override sliders (`axis.tcl` builds them outside every group
  ///   `update_state` disables), and the task layer takes the scale
  ///   commands as immediate commands in every task state and mode,
  ///   e-stop and off included (`emctaskmain.cc` `emcTaskPlan`).
  /// - Stop is offered while the machine is on and the interpreter is not
  ///   idle, as AXIS enables its Stop control (`axis.tcl` `update_state`).
  ///   The task layer takes an abort in every state (`emcTaskPlan`).
  /// - Pause is offered while the machine is on and the interpreter reads
  ///   or waits, and resume while it is paused, as AXIS enables its Pause
  ///   and Resume controls (`axis.tcl` `update_state`).
  /// - Pause and resume are withheld outside auto mode. AXIS pauses an MDI
  ///   command too (`axis.py` `task_pauseresume`), but the bridge asserts
  ///   auto mode before either command, and entering auto mode aborts the
  ///   MDI command (`emctask.cc` `emcTaskSetMode`).
  static Set<MachineCapability> _runCapabilities(lcnc.LinuxCncStat stat) {
    final isOn = stat.taskStateValue == lcnc.LinuxCncTaskState.on;
    final interp = stat.interpStateValue;
    final paused =
        stat.paused != 0 || interp == lcnc.LinuxCncInterpState.paused;
    final reading =
        interp == lcnc.LinuxCncInterpState.reading ||
        interp == lcnc.LinuxCncInterpState.waiting;
    final auto = stat.taskModeValue == lcnc.LinuxCncTaskMode.auto;
    return {
      MachineCapability.canOverrideFeed,
      MachineCapability.canOverrideRapid,
      MachineCapability.canOverrideSpindle,
      if (isOn && (reading || paused)) MachineCapability.canAbort,
      if (isOn && auto && reading && !paused) MachineCapability.canPause,
      if (isOn && auto && paused) MachineCapability.canResume,
    };
  }

  static Set<MachineCapability> _machineCapabilities(lcnc.LinuxCncStat stat) {
    final isOn = stat.taskStateValue == lcnc.LinuxCncTaskState.on;
    final power = isOn
        ? MachineCapability.canPowerOff
        : MachineCapability.canPowerOn;

    final limitOverride =
        stat.limit.any((mask) => mask != 0) &&
        stat.interpStateValue == lcnc.LinuxCncInterpState.idle;
    final enabled = isOn && stat.enabled != 0;
    final activity = _adaptActivity(stat);
    final homed = isHomed(stat);
    // A jog may follow a jog: the task layer takes jog commands in
    // ON + MANUAL as immediate commands (`emctaskmain.cc` `emcTaskPlan`),
    // as grblHAL takes `$J=` in its Jog state. The rest wait for rest.
    if (enabled && activity is ActivityJogging) {
      return {
        power,
        if (limitOverride) MachineCapability.canOverrideLimits,
        if (homed) MachineCapability.canJog,
      };
    }
    final operable = enabled && activity is ActivityIdle;
    if (!operable) {
      return {power, if (limitOverride) MachineCapability.canOverrideLimits};
    }
    return {
      power,
      if (limitOverride) MachineCapability.canOverrideLimits,
      MachineCapability.canManualSpindle,
      MachineCapability.canManualCoolant,
      MachineCapability.canHome,
      if (homed) MachineCapability.canJog,
      // canRunProgram (§spec:linuxcnc-program-execution): a job needs a known envelope, so it is
      // offered only once homed — the same gate as jog. The run controls
      // upload the file, open it, and start it; LinuxCNC owns and paces
      // the program from there.
      if (homed) MachineCapability.canRunProgram,
      // canSetWorkOffset (§spec:work-coordinate-control) and canMdi
      // (§spec:mdi-console): work-zero, WCS select, and operator MDI console
      // send all run through the MDI interpreter, which LinuxCNC permits only
      // from a homed, idle machine — the same homed-and-idle gate as jog.
      if (homed) MachineCapability.canSetWorkOffset,
      if (homed) MachineCapability.canMdi,
    };
  }

  /// Whether [snapshot] carries a pending manual tool change
  /// (§spec:linuxcnc-display-supplant). The change is snapshot-level
  /// handshake state, not a stat field.
  static bool isToolChangePending(lcnc.StatusSnapshot snapshot) =>
      snapshot.hasToolChange() && snapshot.toolChange.pending;

  /// Map a stat block to the legacy [MachineStatus] enum (connection
  /// entry and status-driven UI surfaces).
  ///
  /// A pending tool change reads as [MachineStatus.tool], the status
  /// grblHAL reports at a tool change, so the connection and the status
  /// stream name it the same way on both backends. The stat alone shows
  /// the `M6` as a wait on iocontrol, which would read as running.
  static MachineStatus toDomainStatus(
    lcnc.LinuxCncStat stat, {
    required bool toolChangePending,
  }) => toolChangePending
      ? MachineStatus.tool
      : switch (stat.taskStateValue) {
          lcnc.LinuxCncTaskState.estop => MachineStatus.alarm,
          lcnc.LinuxCncTaskState.estopReset ||
          lcnc.LinuxCncTaskState.off => MachineStatus.sleep,
          lcnc.LinuxCncTaskState.on => switch (_adaptActivity(stat)) {
            ActivityHoming() => MachineStatus.homing,
            ActivityJogging() => MachineStatus.jogging,
            ActivityHolding() => MachineStatus.hold,
            // A controller WAIT (§road:execution-wait-reason) is the program
            // still running, stalled on an unsatisfied condition — not idle.
            ActivityExecuting() || ActivityWaiting() => MachineStatus.running,
            _ => MachineStatus.idle,
          },
          null => MachineStatus.unknown,
        };

  // ── Safety ──────────────────────────────────────────────────────────

  static SafetyState _adaptSafety(lcnc.LinuxCncStat stat) =>
      switch (stat.taskStateValue) {
        lcnc.LinuxCncTaskState.estop => const SafetyEStop(
          recovery: EStopRecovery.enable,
        ),
        lcnc.LinuxCncTaskState.estopReset ||
        lcnc.LinuxCncTaskState.off => const SafetySleep(),
        lcnc.LinuxCncTaskState.on || null => const SafetyOk(),
      };

  // ── Activity ────────────────────────────────────────────────────────

  static ActivityState _adaptActivity(lcnc.LinuxCncStat stat) {
    if (stat.taskStateValue != lcnc.LinuxCncTaskState.on) {
      return const ActivityIdle();
    }
    if (stat.joint.any((joint) => joint.homing != 0)) {
      return const ActivityHoming();
    }
    if (stat.paused != 0 ||
        stat.interpStateValue == lcnc.LinuxCncInterpState.paused) {
      return const ActivityHolding(phase: HoldPhase.complete);
    }
    return switch (stat.interpStateValue) {
      lcnc.LinuxCncInterpState.reading ||
      lcnc.LinuxCncInterpState.waiting => _executingOrWaiting(stat),
      _ when _isJogging(stat) => const ActivityJogging(),
      _ => const ActivityIdle(),
    };
  }

  /// Whether a jog moves the machine. A jog runs with the interpreter
  /// idle, so neither `interp_state` nor `exec_state` shows it; the
  /// manual-mode planners' velocities do.
  ///
  /// - `task_mode` MANUAL: jog commands are manual-mode commands
  ///   (`emctaskmain.cc` `emcTaskPlan`), and a program or MDI line moves
  ///   the joints in AUTO or MDI mode, so velocity outside MANUAL is not a
  ///   jog.
  /// - An axis `velocity` is the teleop planner's commanded velocity
  ///   (`taskintf.cc` `emcAxisUpdate`, `teleop_vel_cmd`), non-zero only
  ///   while a teleop jog runs.
  /// - A joint `velocity` is the joint's commanded velocity (`vel_cmd`),
  ///   which the free-mode planner drives in a joint jog
  ///   (`control.c`). Homing drives it too, and is matched first.
  static bool _isJogging(lcnc.LinuxCncStat stat) =>
      stat.taskModeValue == lcnc.LinuxCncTaskMode.manual &&
      (stat.axis.any((axis) => axis.velocity != 0) ||
          stat.joint.any((joint) => joint.velocity != 0));

  /// While the interpreter runs, `exec_state` names WHY the job is not
  /// advancing (§road:execution-wait-reason). A `WAITING_FOR_*` value is a
  /// controller WAIT on an unsatisfied condition (resume does nothing) —
  /// surfaced as [ActivityWaiting] with a typed [WaitReason]. The
  /// resume-able PAUSE branch is handled earlier as [ActivityHolding].
  /// `DONE`/`ERROR` (and any unknown value) are not waits → normal
  /// [ActivityExecuting]. grblHAL never reaches this path.
  static ActivityState _executingOrWaiting(lcnc.LinuxCncStat stat) {
    final reason = _waitReason(stat.execStateValue);
    if (reason != null) return ActivityWaiting(waitReason: reason);
    return ActivityExecuting(
      context: stat.taskModeValue == lcnc.LinuxCncTaskMode.mdi
          ? ExecutionContext.mdi
          : ExecutionContext.program,
    );
  }

  /// Map `EMC_TASK_EXEC` to a neutral [WaitReason], or null when the value
  /// is not a wait (`DONE`/`ERROR`/null). `WAITING_FOR_MOTION_AND_IO`
  /// collapses to [WaitReason.motion] — motion is the operator's lead
  /// concern when both are pending.
  static WaitReason? _waitReason(lcnc.LinuxCncExecState? execState) =>
      switch (execState) {
        lcnc.LinuxCncExecState.waitingForMotion ||
        lcnc.LinuxCncExecState.waitingForMotionQueue ||
        lcnc.LinuxCncExecState.waitingForMotionAndIo => WaitReason.motion,
        lcnc.LinuxCncExecState.waitingForIo => WaitReason.io,
        lcnc.LinuxCncExecState.waitingForSpindleOriented => WaitReason.spindle,
        lcnc.LinuxCncExecState.waitingForDelay => WaitReason.dwell,
        lcnc.LinuxCncExecState.waitingForSystemCmd => WaitReason.systemCommand,
        lcnc.LinuxCncExecState.error ||
        lcnc.LinuxCncExecState.done ||
        null => null,
      };
}
