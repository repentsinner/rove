import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    show ActivityState, MachineCapability, SafetyState, SystemLifecycle;
import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// State for [SystemLifecycleCubit].
///
/// Wraps [SystemLifecycle] so consumers can subscribe via BlocBuilder /
/// BlocListener and access predicates through `state.lifecycle`.
///
/// Also carries connection metadata ([profileName], [url], [deviceInfo],
/// [connectionErrorReason]) so consumers need not resolve connection-layer
/// cubits for display purposes.
@immutable
class SystemLifecycleState extends Equatable {
  final SystemLifecycle lifecycle;

  /// Active connection profile name, if any.
  final String? profileName;

  /// Connected URL, available from connecting phase onwards.
  final String? url;

  /// Device info string (e.g. firmware version), available after handshake.
  final String? deviceInfo;

  /// Connection error reason, set when connection fails.
  final String? connectionErrorReason;

  /// Last known safety state from the controller.
  ///
  /// Available during initializing and operational phases. Useful for
  /// UI that needs machine state before the system is fully operational
  /// (e.g. homing gate during alarm-gated initialization).
  // owns: the safety the controller last reported, the lifecycle's own input
  final SafetyState? lastKnownSafetyState;

  /// Whether the backend's initialization is waiting on a controller
  /// that refuses its queries. While it waits it reports the blocking
  /// condition as its own task.
  final bool initializationCommandGated;

  /// Whether the controller has yet to report its configuration on this
  /// connection (§spec:system-lifecycle). While it is owed the position
  /// and mode are live, and what depends on the configuration is not
  /// available: a program does not start, a jog is not accepted, and the
  /// readiness ladder stops short of ready.
  final bool initializationOwed;

  /// The capabilities the controller reports that the lifecycle withholds
  /// because the configuration is owed. A consumer that refuses an
  /// operation reads this to tell "the machine is not ready" from "the
  /// machine is ready and its settings have not loaded".
  final Set<MachineCapability> withheldCapabilities;

  /// Last known activity state from the controller.
  // owns: the activity the controller last reported, the lifecycle's own input
  final ActivityState? lastKnownActivityState;

  /// MPG mode flag from the controller's status report.
  final bool? mpgMode;

  /// Machine-level homed status: all joints homed (§spec:first-vertical-slice).
  /// Null until the controller reports it on this link.
  final bool? isHomed;

  const SystemLifecycleState(
    this.lifecycle, {
    this.profileName,
    this.url,
    this.deviceInfo,
    this.connectionErrorReason,
    this.lastKnownSafetyState,
    this.initializationCommandGated = false,
    this.initializationOwed = false,
    this.withheldCapabilities = const {},
    this.lastKnownActivityState,
    this.mpgMode,
    this.isHomed,
  });

  @override
  List<Object?> get props => [
    lifecycle,
    profileName,
    url,
    deviceInfo,
    connectionErrorReason,
    lastKnownSafetyState,
    initializationCommandGated,
    initializationOwed,
    withheldCapabilities,
    lastKnownActivityState,
    mpgMode,
    isHomed,
  ];
}
