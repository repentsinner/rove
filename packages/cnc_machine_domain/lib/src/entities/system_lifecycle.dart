import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

import 'alarm_code.dart';
import 'machine_state.dart';

/// Outer tier of the system lifecycle state machine (§spec:system-lifecycle).
///
/// Tracks whether the controller is reachable and initialized.
/// Machine mode is only meaningful inside [operational].
enum SystemPhase { disconnected, connecting, initializing, operational }

/// Classification of machine modes within the [SystemPhase.operational] phase.
///
/// Determines which features and displays are valid.
enum ModeClassification {
  /// Idle, Check — feature FSMs can activate.
  featureReady,

  /// Run, Jog, Hold, Tool — a feature FSM is driving.
  featureActive,

  /// Home, Alarm, Door, Sleep — position unreliable or machine locked.
  restricted,
}

/// Two-tier hierarchical lifecycle state: system phase × machine mode.
///
/// Consumers subscribe to this composite signal instead of independently
/// querying connection status, initialization progress, and machine state.
@immutable
sealed class SystemLifecycle extends Equatable {
  final SystemPhase phase;

  const SystemLifecycle._({required this.phase});

  /// No connection to the controller.
  factory SystemLifecycle.disconnected() = SystemLifecycleDisconnected;

  /// Transport handshake in progress.
  factory SystemLifecycle.connecting() = SystemLifecycleConnecting;

  /// grblHAL detected, initialization sequence running.
  factory SystemLifecycle.initializing() = SystemLifecycleInitializing;

  /// Controller initialized and streaming status.
  ///
  /// Carries decomposed machine state: safety, activity, and capabilities.
  factory SystemLifecycle.operational({
    SafetyState safetyState,
    ActivityState activityState,
    Set<MachineCapability> capabilities,
  }) = SystemLifecycleOperational;

  /// Derive [ModeClassification] from decomposed state (§spec:machine-state-abstraction).
  static ModeClassification classifyFromDecomposed(
    SafetyState safety,
    ActivityState activity,
  ) {
    // Safety conditions always restrict.
    if (safety is SafetyAlarm ||
        safety is SafetyEStop ||
        safety is SafetyDoor ||
        safety is SafetySleep) {
      return .restricted;
    }

    // Activity-based classification.
    return switch (activity) {
      ActivityIdle() || ActivityChecking() => .featureReady,
      ActivityExecuting() ||
      ActivityJogging() ||
      ActivityHolding() ||
      ActivityToolChanging() => .featureActive,
      ActivityHoming() || ActivityWaiting() => .restricted,
    };
  }

  // -- Predicates (defaults for non-operational phases) --

  bool get isOperational => false;

  /// Whether the active profile may change: only while disconnected.
  ///
  /// The active profile names the controller a session connects to, so the
  /// binding is fixed from the connection attempt until the link closes
  /// (§spec:profile-readiness). Every control that switches or deletes the
  /// active profile reads this.
  bool get mayChangeActiveProfile => phase == SystemPhase.disconnected;

  /// Whether a link to a controller is open: the phase is `initializing`
  /// or `operational`. A value cached from the controller is discarded
  /// when this is false (§spec:derived-state).
  bool get isLinkOpen => false;

  /// Safety state, if operational. Null otherwise.
  SafetyState? get safetyState => null;

  /// Activity state, if operational. Null otherwise.
  ActivityState? get activityState => null;

  /// Machine capabilities, if operational. Empty otherwise.
  Set<MachineCapability> get capabilities => const {};

  /// Mode classification, if operational. Null otherwise.
  ModeClassification? get modeClassification => null;

  /// Alarm code, if operational and in alarm state. Null otherwise.
  int? get alarmCode => null;

  /// False during Homing, Alarm with position-lost codes (1, 3, 6–9, 11),
  /// and all pre-operational phases.
  bool get isPositionReliable => false;

  /// Whether the controller is at rest: operational, idle, and neither
  /// behind an open door nor asleep. An alarm with the machine idle is at
  /// rest. Check mode is not: a program streams through the parser.
  ///
  /// The one definition of rest for the refreshes of cached controller
  /// facts and the consumers that judge a fact's age by it
  /// (§spec:derived-state).
  bool get isAtRest => false;
}

/// No connection to the controller.
final class SystemLifecycleDisconnected extends SystemLifecycle {
  const SystemLifecycleDisconnected() : super._(phase: .disconnected);

  @override
  List<Object?> get props => [phase];
}

/// Transport handshake in progress.
final class SystemLifecycleConnecting extends SystemLifecycle {
  const SystemLifecycleConnecting() : super._(phase: .connecting);

  @override
  List<Object?> get props => [phase];
}

/// grblHAL detected, initialization sequence running.
final class SystemLifecycleInitializing extends SystemLifecycle {
  const SystemLifecycleInitializing() : super._(phase: .initializing);

  @override
  bool get isLinkOpen => true;

  @override
  List<Object?> get props => [phase];
}

/// Controller initialized and streaming status.
///
/// Carries protocol-neutral decomposed state: safety condition, current
/// activity, and operator capabilities.
final class SystemLifecycleOperational extends SystemLifecycle {
  @override
  final SafetyState safetyState;

  @override
  final ActivityState activityState;

  @override
  final Set<MachineCapability> capabilities;

  @override
  final ModeClassification modeClassification;

  SystemLifecycleOperational({
    this.safetyState = const SafetyOk(),
    this.activityState = const ActivityIdle(),
    this.capabilities = const {},
  }) : modeClassification = SystemLifecycle.classifyFromDecomposed(
         safetyState,
         activityState,
       ),
       super._(phase: .operational);

  @override
  bool get isOperational => true;

  @override
  bool get isLinkOpen => true;

  @override
  int? get alarmCode =>
      safetyState is SafetyAlarm ? (safetyState as SafetyAlarm).code : null;

  @override
  bool get isAtRest =>
      activityState is ActivityIdle &&
      safetyState is! SafetyDoor &&
      safetyState is! SafetySleep;

  @override
  bool get isPositionReliable {
    if (activityState is ActivityHoming) return false;
    // An e-stop can stop the axes mid-move, and a stepper stopped that way
    // can lose steps.
    if (safetyState is SafetyEStop) return false;
    if (safetyState case SafetyAlarm(:final code)) {
      return _isAlarmPositionRetained(code);
    }
    return true;
  }

  /// Check if position is retained for the given alarm code.
  ///
  /// Alarm codes where machine position is lost (§spec:system-lifecycle):
  /// 1 (hard limit), 3 (abort cycle), 6-9 (homing failures), 11 (homing required).
  /// A code absent from [AlarmCode] says nothing about the position, so it
  /// reads as lost.
  static bool _isAlarmPositionRetained(int? code) {
    if (code == null) return false;
    if (AlarmCode.fromCode(code) == AlarmCode.unknown) return false;
    return !_positionLostAlarmCodes.contains(code);
  }

  /// Alarm codes (numeric) where machine position is lost.
  static const _positionLostAlarmCodes = {1, 3, 6, 7, 8, 9, 11};

  @override
  List<Object?> get props => [
    phase,
    safetyState,
    activityState,
    capabilities,
    modeClassification,
  ];
}
