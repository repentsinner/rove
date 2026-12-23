import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart' as grblhal;

/// Maps grblHAL protocol types to protocol-neutral domain state (§spec:machine-state-abstraction).
///
/// Exhaustive switch on all 13 [grblhal.MachineStatus] values. Adding a new
/// status value without updating this adapter is a compile error.
abstract final class GrblhalStateAdapter {
  /// Convert a grblHAL [grblhal.MachineStatus] to the domain [MachineStatus]
  /// by matching enum value names.
  static MachineStatus toDomainStatus(grblhal.MachineStatus s) =>
      MachineStatus.values.firstWhere((v) => v.name == s.name);

  /// Adapt a [grblhal.MachineStatus] and optional [grblhal.StatusSubcode]
  /// to decomposed domain state: (safety, activity, capabilities).
  ///
  /// [eStopInput] is whether the report shows the e-stop input asserted
  /// (`Pn:E`), null when the report carries no pin field to read. An
  /// asserted input is an e-stop whatever alarm code is held.
  ///
  /// While [pendantHoldsInput], a pendant (MPG) holds the controller's
  /// input, and no capability that sends a line is offered
  /// (§spec:machine-state-abstraction).
  static (SafetyState, ActivityState, Set<MachineCapability>) adapt(
    grblhal.MachineStatus status, {
    grblhal.StatusSubcode? subcode,
    bool? eStopInput,
    bool pendantHoldsInput = false,
  }) {
    final eStop =
        status == grblhal.MachineStatus.alarm &&
        (eStopInput == true || _isEStopCode(subcode));
    final safety = eStop
        ? SafetyEStop(recovery: EStopRecovery.reset, inputAsserted: eStopInput)
        : _adaptSafety(status, subcode);
    final activity = _adaptActivity(status, subcode);
    final capabilities = eStop
        ? const <MachineCapability>{}
        : _deriveCapabilities(
            status,
            subcode,
          ).difference({if (pendantHoldsInput) ..._lineCapabilities});
    return (safety, activity, capabilities);
  }

  /// The capabilities that send the controller a line. grblHAL stops
  /// reading the sender's stream while a pendant holds its input
  /// (`stream.c`, `stream_mpg_enable`), so each such line goes unread.
  static const Set<MachineCapability> _lineCapabilities = {
    MachineCapability.canJog,
    MachineCapability.canRunProgram,
    MachineCapability.canHome,
    MachineCapability.canMdi,
    MachineCapability.canSetWorkOffset,
    MachineCapability.canClearAlarm,
  };

  // ── Safety ──────────────────────────────────────────────────────────

  static SafetyState _adaptSafety(
    grblhal.MachineStatus status,
    grblhal.StatusSubcode? subcode,
  ) => switch (status) {
    grblhal.MachineStatus.idle ||
    grblhal.MachineStatus.running ||
    grblhal.MachineStatus.hold ||
    grblhal.MachineStatus.jogging ||
    grblhal.MachineStatus.homing ||
    grblhal.MachineStatus.check ||
    grblhal.MachineStatus.tool ||
    grblhal.MachineStatus.unknown ||
    grblhal.MachineStatus.paused => const SafetyOk(),

    grblhal.MachineStatus.alarm || grblhal.MachineStatus.error => SafetyAlarm(
      code: subcode is grblhal.AlarmSubcode ? subcode.code : null,
    ),

    grblhal.MachineStatus.door => SafetyDoor(
      substate: _mapDoorSubstate(subcode),
    ),

    grblhal.MachineStatus.sleep => const SafetySleep(),
  };

  /// grblHAL reports an emergency stop as an alarm with code 10. It holds
  /// the controller until the switch is released and the controller is
  /// reset, so neither an unlock nor homing clears it
  /// (§spec:machine-state-abstraction).
  static bool _isEStopCode(grblhal.StatusSubcode? subcode) =>
      subcode is grblhal.AlarmSubcode &&
      subcode.alarmCode == grblhal.GrblAlarmCode.eStop;

  static DoorSubstate _mapDoorSubstate(grblhal.StatusSubcode? subcode) {
    if (subcode is! grblhal.DoorSubcode) return DoorSubstate.holding;
    return switch (subcode.phase) {
      grblhal.DoorPhase.closed => DoorSubstate.closed,
      grblhal.DoorPhase.ajar => DoorSubstate.holding,
      grblhal.DoorPhase.retracting => DoorSubstate.retracting,
      grblhal.DoorPhase.cancel ||
      grblhal.DoorPhase.resuming => DoorSubstate.parking,
    };
  }

  // ── Activity ────────────────────────────────────────────────────────

  static ActivityState _adaptActivity(
    grblhal.MachineStatus status,
    grblhal.StatusSubcode? subcode,
  ) => switch (status) {
    grblhal.MachineStatus.idle ||
    grblhal.MachineStatus.alarm ||
    grblhal.MachineStatus.door ||
    grblhal.MachineStatus.sleep ||
    grblhal.MachineStatus.error ||
    grblhal.MachineStatus.unknown => const ActivityIdle(),

    grblhal.MachineStatus.running => const ActivityExecuting(
      context: ExecutionContext.program,
    ),

    grblhal.MachineStatus.hold || grblhal.MachineStatus.paused =>
      ActivityHolding(phase: _mapHoldPhase(subcode)),

    grblhal.MachineStatus.jogging => const ActivityJogging(),
    grblhal.MachineStatus.homing => const ActivityHoming(),
    grblhal.MachineStatus.check => const ActivityChecking(),
    grblhal.MachineStatus.tool => const ActivityToolChanging(),
  };

  static HoldPhase _mapHoldPhase(grblhal.StatusSubcode? subcode) {
    if (subcode is! grblhal.HoldSubcode) return HoldPhase.complete;
    return switch (subcode.phase) {
      // grblHAL HoldPhase.complete (code 0) = motion stopped
      grblhal.HoldPhase.complete => HoldPhase.complete,
      // grblHAL HoldPhase.inProgress (code 1) = still decelerating
      grblhal.HoldPhase.inProgress => HoldPhase.decelerating,
    };
  }

  // ── Capabilities ───────────────────────────────────────────────────

  /// Each capability is offered only in the states where grblHAL accepts
  /// its command, as read in grblHAL core (§spec:capability-provenance).
  /// The commands that go as a line come from [_lineCapabilitiesOf], and
  /// the ones that go as a real-time byte from [_realtimeCapabilitiesOf].
  static Set<MachineCapability> _deriveCapabilities(
    grblhal.MachineStatus status,
    grblhal.StatusSubcode? subcode,
  ) => {
    ..._lineCapabilitiesOf(status),
    ..._realtimeCapabilitiesOf(status, subcode),
  };

  /// The capabilities whose command is a line:
  ///
  /// - G-code lines ([MachineCapability.canMdi], run, work offset) are
  ///   refused with error 8 in Alarm, E-stop and Jog (`protocol.c`). In
  ///   Run and Hold they queue behind the program. In Tool state grblHAL
  ///   reads no input until the sender acknowledges the change
  ///   (`CMD_TOOL_ACK`, `stream.c`), which Rove does not send, so the
  ///   console is withheld there.
  /// - `$J=` is accepted in Idle, Jog and Tool (`system.c`, `jog`). Tool
  ///   needs the same acknowledgement, so jog is offered in Idle and Jog.
  /// - `$H` is accepted only in Idle or Alarm (`system.c`, `home`).
  /// - `$X` acts only in an alarm (`system.c`, `disable_lock`).
  static Set<MachineCapability> _lineCapabilitiesOf(
    grblhal.MachineStatus status,
  ) => switch (status) {
    grblhal.MachineStatus.idle => const {
      MachineCapability.canJog,
      MachineCapability.canRunProgram,
      MachineCapability.canMdi,
      MachineCapability.canSetWorkOffset,
      MachineCapability.canHome,
    },

    grblhal.MachineStatus.running ||
    grblhal.MachineStatus.hold ||
    grblhal.MachineStatus.paused => const {MachineCapability.canMdi},

    grblhal.MachineStatus.jogging => const {MachineCapability.canJog},

    grblhal.MachineStatus.check => const {
      MachineCapability.canRunProgram,
      MachineCapability.canMdi,
    },

    grblhal.MachineStatus.alarm => const {
      MachineCapability.canClearAlarm,
      MachineCapability.canHome,
    },

    grblhal.MachineStatus.error => const {MachineCapability.canClearAlarm},

    grblhal.MachineStatus.homing ||
    grblhal.MachineStatus.tool ||
    grblhal.MachineStatus.door ||
    grblhal.MachineStatus.sleep ||
    grblhal.MachineStatus.unknown => const <MachineCapability>{},
  };

  /// The capabilities whose command is a real-time byte. grblHAL picks
  /// these off the input stream in every state
  /// (`protocol.c`, `protocol_enqueue_realtime_command`), so each rule is
  /// where the state machine then acts on the flag the byte sets.
  ///
  /// No report means no state to read a rule from, so
  /// [grblhal.MachineStatus.unknown] offers none.
  static Set<MachineCapability> _realtimeCapabilitiesOf(
    grblhal.MachineStatus status,
    grblhal.StatusSubcode? subcode,
  ) => status == grblhal.MachineStatus.unknown
      ? const {}
      : {
          // The soft reset is taken in every state while the e-stop input
          // is released (`protocol.c`,
          // `protocol_enqueue_realtime_command`), a critical alarm
          // included, which waits for nothing else
          // (`protocol_exec_rt_system`). An e-stop offers no capability
          // at all ([adapt]).
          MachineCapability.canAbort,
          if (_holdsOnFeedHold(status)) MachineCapability.canPause,
          if (_resumesOnCycleStart(status, subcode))
            MachineCapability.canResume,
          if (_appliesOverrides(status, subcode)) ...const {
            MachineCapability.canOverrideFeed,
            MachineCapability.canOverrideRapid,
            MachineCapability.canOverrideSpindle,
          },
        };

  /// Whether a feed hold enters the Hold state. The Idle and Cycle
  /// handlers alone act on it (`state_machine.c`, `state_idle`,
  /// `state_cycle`). A jog shares the Cycle handler, and `state_set`
  /// refuses the Hold state from Jog. Homing, Check and Alarm run the
  /// no-op handler.
  ///
  /// Idle is included because a run reports Idle between two motions,
  /// during a dwell for one, and a hold taken there stops the next motion.
  static bool _holdsOnFeedHold(grblhal.MachineStatus status) =>
      status == grblhal.MachineStatus.idle ||
      status == grblhal.MachineStatus.running;

  /// Whether a cycle start resumes motion:
  ///
  /// - A hold that has stopped the machine (`state_machine.c`,
  ///   `state_await_resume`). While the hold decelerates the handler is
  ///   `state_await_hold`, which ignores a cycle start.
  /// - A tool change (`state_await_toolchanged`).
  /// - A door reported closed, parking state 0 (`state_await_resume`
  ///   resumes only while the door input is released).
  ///
  /// Idle starts a cycle only with motion already queued
  /// (`state_set`, `STATE_CYCLE`), which no report shows, so it is
  /// withheld there.
  static bool _resumesOnCycleStart(
    grblhal.MachineStatus status,
    grblhal.StatusSubcode? subcode,
  ) => switch (status) {
    grblhal.MachineStatus.hold || grblhal.MachineStatus.paused =>
      !(subcode is grblhal.HoldSubcode &&
          subcode.phase == grblhal.HoldPhase.inProgress),
    grblhal.MachineStatus.tool => true,
    grblhal.MachineStatus.door =>
      subcode is grblhal.DoorSubcode &&
          subcode.phase == grblhal.DoorPhase.closed,
    _ => false,
  };

  /// The alarms grblHAL blocks on until a reset (`alarms.h`,
  /// `alarm_is_critical`). The e-stop is the fifth, and offers no
  /// capability at all ([adapt]).
  static const Set<grblhal.GrblAlarmCode> _blockingAlarms = {
    grblhal.GrblAlarmCode.hardLimit,
    grblhal.GrblAlarmCode.softLimit,
    grblhal.GrblAlarmCode.motorFault,
    grblhal.GrblAlarmCode.expanderException,
  };

  /// Whether the feed, rapid and spindle override bytes take effect.
  /// grblHAL queues them in every state (`override.c`) and applies them
  /// in its real-time executor (`protocol.c`, `protocol_exec_rt_system`),
  /// which runs in every state but two:
  ///
  /// - The homing cycle does not run the executor
  ///   (`machine_limits.c`, `homing_cycle`), so an override sent then
  ///   waits for the cycle to end.
  /// - A critical alarm holds the executor in a loop that reads only
  ///   reset and status requests (`protocol_exec_rt_system`), and the
  ///   reset that ends it discards the queue (`grbllib.c`, `grbl_enter`,
  ///   `flush_override_buffers`). An alarm reported with no code may be
  ///   one of these, so it is withheld too.
  ///
  /// [grblhal.MachineStatus.error] names no grblHAL state, so no rule
  /// covers it.
  static bool _appliesOverrides(
    grblhal.MachineStatus status,
    grblhal.StatusSubcode? subcode,
  ) => switch (status) {
    grblhal.MachineStatus.homing ||
    grblhal.MachineStatus.error ||
    grblhal.MachineStatus.unknown => false,
    grblhal.MachineStatus.alarm =>
      subcode is grblhal.AlarmSubcode &&
          subcode.alarmCode != grblhal.GrblAlarmCode.unknown &&
          !_blockingAlarms.contains(subcode.alarmCode),
    _ => true,
  };
}
