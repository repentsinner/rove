import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    show
        ActivityHoming,
        ActivityIdle,
        ActivityState,
        MachineCapability,
        SafetyAlarm,
        SafetyEStop,
        SafetyOk,
        SafetyState,
        SystemPhase;

/// Where a homing attempt is, as far as the homing rules care
/// (§spec:homing).
enum HomingPhase {
  /// No homing cycle is in progress: homing may be requested.
  idle,

  /// The app sent a home, and the controller has not yet reported its
  /// homing cycle.
  requested,

  /// The controller reports its homing cycle, or reported it and has not
  /// yet reported how it ended.
  homing,

  /// The controller reported the cycle ended with the machine homed.
  completed,

  /// The controller refused the home, the cycle ended in an alarm or an
  /// e-stop, or the controller reports the machine not homed after it.
  failed,
}

/// The controller's answer to the home command of an attempt.
enum HomeAnswer {
  /// The controller ran the command. grblHAL and LinuxCNC answer so when
  /// the cycle ends.
  accepted,

  /// The controller refused the command.
  rejected,
}

/// The rules of homing, as pure decisions (§spec:homing,
/// §spec:derived-state).
///
/// Each function takes the facts and returns a verdict. It reads no clock
/// and holds no state, so every branch is testable as a table.
abstract final class HomingPolicy {
  /// The phase that follows [current] given what the controller reports.
  ///
  /// [safety] and [activity] are the controller's last report, null
  /// before it has reported. [homed] is the controller's homed fact, null
  /// when it does not report one. [answer] is the controller's answer to
  /// the attempt's home command, null until it answers.
  /// [homedTrailsAnswer] is whether the controller can report the machine
  /// homed only after it answers the command.
  ///
  /// A request is not complete on an idle report alone: right after the
  /// send the machine is still idle, and may be homed from an earlier
  /// cycle. It completes once the controller reports its cycle, or answers
  /// the command, and then an idle machine with no safety condition that
  /// it does not report unhomed.
  ///
  /// An idle machine reported unhomed after the cycle has failed to home
  /// where the homed fact does not trail the answer (LinuxCNC, whose
  /// bridge answers after the snapshot that shows the outcome). Where it
  /// trails (grblHAL), the homed flag can follow the idle and the answer
  /// in a later report, so the attempt waits for it.
  static HomingPhase next({
    required HomingPhase current,
    required bool linkOpen,
    required SafetyState? safety,
    required ActivityState? activity,
    required bool? homed,
    required HomeAnswer? answer,
    required bool homedTrailsAnswer,
  }) {
    // A cycle the closed link ran is nobody's to report.
    if (!linkOpen) return HomingPhase.idle;
    final cycleReported = activity is ActivityHoming;

    switch (current) {
      case HomingPhase.idle:
      case HomingPhase.completed:
      case HomingPhase.failed:
        // A pendant, another sender, or the console may start the cycle,
        // and it is tracked the same way.
        return cycleReported ? HomingPhase.homing : HomingPhase.idle;
      case HomingPhase.requested:
      case HomingPhase.homing:
        break;
    }

    final seen = current == HomingPhase.homing;
    if (answer == HomeAnswer.rejected) return HomingPhase.failed;
    // An e-stop stops the cycle short of home. A missed switch or exceeded
    // travel ends it in an alarm. Homing is requested from an alarm to
    // clear it, so an alarm before the cycle is seen says nothing.
    if (safety is SafetyEStop) return HomingPhase.failed;
    if (seen && safety is SafetyAlarm) return HomingPhase.failed;
    if (cycleReported) return HomingPhase.homing;

    final atRest = activity is ActivityIdle && safety is SafetyOk;
    if (atRest && (seen || answer == HomeAnswer.accepted)) {
      if (homed != false) return HomingPhase.completed;
      if (!homedTrailsAnswer) return HomingPhase.failed;
    }

    return current;
  }

  /// Whether the operator may request homing. Every homing control and
  /// the homing request read this.
  ///
  /// An operational controller offers homing through
  /// [MachineCapability.canHome]. While initializing, the controller
  /// reports no capabilities: homing is offered when it stands in an
  /// alarm, because homing is the recovery from the alarm that gates
  /// initialization. [safety] is the controller's last reported safety
  /// state, null before it has reported.
  ///
  /// [pendantHoldsInput] is whether a pendant holds the controller's
  /// input. The controller does not read the app's lines then, so homing
  /// is refused in every phase.
  static bool canHome({
    required SystemPhase systemPhase,
    required SafetyState? safety,
    required Set<MachineCapability> capabilities,
    required HomingPhase homing,
    required bool pendantHoldsInput,
  }) {
    if (homing != HomingPhase.idle || pendantHoldsInput) return false;
    return switch (systemPhase) {
      SystemPhase.operational => capabilities.contains(
        MachineCapability.canHome,
      ),
      SystemPhase.initializing => safety is SafetyAlarm,
      SystemPhase.disconnected || SystemPhase.connecting => false,
    };
  }
}
