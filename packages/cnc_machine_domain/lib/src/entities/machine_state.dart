import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

// ── Safety State ──────────────────────────────────────────────────────

/// Whether the machine is safe and available for operation (§spec:machine-state-abstraction).
///
/// Orthogonal to [ActivityState]. A machine can be in `ok` safety
/// while idle, executing, or jogging.
@immutable
sealed class SafetyState extends Equatable {
  const SafetyState();
}

/// Machine operable — no safety condition active.
final class SafetyOk extends SafetyState {
  const SafetyOk();

  @override
  List<Object?> get props => [];
}

/// Alarm active, recovery required.
///
/// [code] is the numeric alarm code from the controller (e.g. grblHAL
/// alarm 1 = hard limit). Null when the alarm code is not yet known.
final class SafetyAlarm extends SafetyState {
  final int? code;

  const SafetyAlarm({this.code});

  @override
  List<Object?> get props => [code];
}

/// Emergency stop — drives de-energized, hardware reset required.
///
/// grblHAL reports it as alarm code 10; LinuxCNC reports it natively.
/// The domain preserves the distinction for UI recovery guidance.
final class SafetyEStop extends SafetyState {
  /// What clears the e-stop once its switch is released. The backend
  /// knows it before the controller reports any capability.
  final EStopRecovery recovery;

  /// Whether the e-stop input is asserted: the switch is pressed. Null
  /// when the controller does not report the input apart from the
  /// e-stop state.
  final bool? inputAsserted;

  const SafetyEStop({required this.recovery, this.inputAsserted});

  @override
  List<Object?> get props => [recovery, inputAsserted];
}

/// What clears an e-stop once its switch is released.
enum EStopRecovery {
  /// A controller reset (grblHAL).
  reset,

  /// Enabling the machine, which clears the e-stop first (LinuxCNC,
  /// §spec:machine-enable-power-control).
  enable,
}

/// Safety door triggered.
///
/// [substate] encodes the door sequence phase: holding, closed,
/// retracting, or parking.
final class SafetyDoor extends SafetyState {
  final DoorSubstate substate;

  const SafetyDoor({required this.substate});

  @override
  List<Object?> get props => [substate];
}

/// Safety door sequence phases.
enum DoorSubstate {
  /// Door open, machine holding.
  holding,

  /// Door closed, ready to resume.
  closed,

  /// Spindle/coolant restoring, retracting.
  retracting,

  /// Parking motion in progress.
  parking,
}

/// Machine de-energized (sleep mode), requires reset.
final class SafetySleep extends SafetyState {
  const SafetySleep();

  @override
  List<Object?> get props => [];
}

// ── Activity State ────────────────────────────────────────────────────

/// What the machine is currently doing (§spec:machine-state-abstraction).
///
/// Orthogonal to [SafetyState].
@immutable
sealed class ActivityState extends Equatable {
  const ActivityState();
}

/// Ready, no motion.
final class ActivityIdle extends ActivityState {
  const ActivityIdle();

  @override
  List<Object?> get props => [];
}

/// Running a program or MDI command.
final class ActivityExecuting extends ActivityState {
  final ExecutionContext context;

  const ActivityExecuting({required this.context});

  @override
  List<Object?> get props => [context];
}

/// Feed hold active.
final class ActivityHolding extends ActivityState {
  final HoldPhase phase;

  const ActivityHolding({required this.phase});

  @override
  List<Object?> get props => [phase];
}

/// Manual jog in progress.
final class ActivityJogging extends ActivityState {
  const ActivityJogging();

  @override
  List<Object?> get props => [];
}

/// Homing cycle active.
final class ActivityHoming extends ActivityState {
  const ActivityHoming();

  @override
  List<Object?> get props => [];
}

/// Check mode (dry run).
final class ActivityChecking extends ActivityState {
  const ActivityChecking();

  @override
  List<Object?> get props => [];
}

/// Waiting for tool change confirmation.
final class ActivityToolChanging extends ActivityState {
  const ActivityToolChanging();

  @override
  List<Object?> get props => [];
}

/// Waiting for external input (e.g. M66 in LinuxCNC).
///
/// Distinct from [ActivityHolding] (a deliberate pause that resume
/// continues): a wait is a controller-imposed stall on an unsatisfied
/// condition that resume does not clear. [waitReason] names which
/// condition (§road:execution-wait-reason) so the UI can label it without
/// string-matching; [reason] remains for free-text detail. grblHAL's hold
/// is binary — it never produces a wait reason.
final class ActivityWaiting extends ActivityState {
  final String? reason;

  /// Typed wait condition, or null when unclassified.
  final WaitReason? waitReason;

  const ActivityWaiting({this.reason, this.waitReason});

  @override
  List<Object?> get props => [reason, waitReason];
}

/// Why an executing machine is stalled on an unsatisfied condition
/// (§road:execution-wait-reason).
///
/// A typed enum (not a free string) so the Status panel can name the
/// reason without parsing text. Backends without a multi-state wait
/// (grblHAL) never emit one. Values cover the LinuxCNC `EMC_TASK_EXEC`
/// waiting kinds, collapsed to operator-meaningful categories.
enum WaitReason {
  /// Blocked on motion completing (queued or in-progress moves).
  motion('Waiting for motion'),

  /// Blocked on a digital/analog I/O condition (e.g. M66).
  io('Waiting for I/O'),

  /// Blocked on spindle orientation/at-speed.
  spindle('Waiting for spindle'),

  /// Programmed dwell (G4) in progress.
  dwell('Dwell'),

  /// Blocked on a system command completing.
  systemCommand('Waiting for system command');

  const WaitReason(this.label);

  /// Operator-facing label for the Status panel.
  final String label;
}

// ── Supporting types ──────────────────────────────────────────────────

/// Hold deceleration phase (§spec:machine-state-abstraction).
enum HoldPhase {
  /// Motion decelerating (grblHAL `Hold:1`). The controller ignores a
  /// cycle start until the hold completes.
  decelerating,

  /// Motion stopped, safe to resume (grblHAL `Hold:0`).
  complete,
}

/// Execution context discriminator (§spec:machine-state-abstraction).
enum ExecutionContext {
  /// Auto/streaming mode — running a loaded program.
  program,

  /// Single command — manual data input.
  mdi,
}

// ── Machine Capability ────────────────────────────────────────────────

/// What the operator can do in the current machine state (§spec:machine-state-abstraction).
///
/// Derived from [SafetyState], [ActivityState], and protocol-specific
/// constraints. A backend advertises a capability only in the states
/// where its controller accepts the command (§spec:capability-provenance). Consumers check `capabilities.contains(...)` instead
/// of pattern-matching on protocol-level state.
enum MachineCapability {
  canJog,
  canRunProgram,
  canMdi,
  canPause,
  canResume,
  canAbort,
  canOverrideFeed,
  canOverrideRapid,
  canOverrideSpindle,
  canClearAlarm,
  canHome,

  /// Operator may set a work-coordinate offset ("zero the workpiece") and
  /// select the active work coordinate system (G54–G59)
  /// (§spec:work-coordinate-control). Advertised when the machine is idle
  /// and ready to execute G-code: grbl when idle; LinuxCNC when on,
  /// enabled, homed, and idle (MDI runs through the interpreter, which
  /// requires a homed, idle machine).
  canSetWorkOffset,

  /// Operator may bring the machine to its operable (powered-on) state —
  /// clearing a software E-stop if set, then powering on (§spec:machine-enable-power-control).
  /// Advertised by a backend with a separate machine-power state when the
  /// machine is not on; grblHAL never advertises it.
  canPowerOn,

  /// Operator may de-energize the drives (routine disable) without
  /// asserting E-stop (§spec:machine-enable-power-control). Advertised when the machine is on.
  canPowerOff,

  /// Operator may start and stop the spindle by hand, for tool setup and
  /// warm-up (§spec:linuxcnc-display-supplant). LinuxCNC advertises it
  /// while the machine is on and idle, as AXIS does
  /// (§spec:capability-provenance); grblHAL never advertises it.
  canManualSpindle,

  /// Operator may switch flood and mist coolant by hand
  /// (§spec:linuxcnc-display-supplant). LinuxCNC advertises it while the
  /// machine is on and idle, as AXIS does (§spec:capability-provenance);
  /// grblHAL never advertises it.
  canManualCoolant,

  /// Operator may override a tripped limit for one recovery move
  /// (§spec:linuxcnc-display-supplant). LinuxCNC advertises it while a
  /// limit is tripped and the interpreter idle, in any machine state
  /// (§spec:capability-provenance); grblHAL never advertises it, and
  /// clears a limit alarm through its unlock flow.
  canOverrideLimits,
}
