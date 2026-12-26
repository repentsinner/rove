import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';
import 'package:rove_domain/rove_domain.dart'
    show ActivityState, PerformanceLevel, SafetyState, SystemPhase;

/// Immutable view-model state for the StatusBar.
///
/// Aggregates lifecycle phase, machine status, buffer stats,
/// and performance metrics into a single state.
@immutable
class StatusBarViewState extends Equatable {
  /// Current system phase (disconnected, connecting, initializing, operational).
  final SystemPhase phase;

  /// Connection error reason, if any.
  final String? connectionErrorReason;

  /// Device info string (firmware version etc.), available after handshake.
  final String? deviceInfo;

  /// Whether the machine is operational.
  final bool isOperational;

  /// Safety state (alarm, e-stop, door, sleep) when operational.
  final SafetyState? safetyState;

  /// Activity state (idle, running, holding, etc.) when operational.
  final ActivityState? activityState;

  /// Machine-level homed status (§spec:first-vertical-slice). Null when the backend does
  /// not report it (grblHAL).
  final bool? isHomed;

  /// Plugin names from system info, for status color provider selection.
  final List<String> pluginNames;

  /// Buffer stats: planner blocks available.
  final int? plannerBlocksAvailable;

  /// Buffer stats: RX bytes available.
  final int? rxBytesAvailable;

  /// Overall performance level (excellent, good, poor).
  final PerformanceLevel performanceLevel;

  /// The text beside the performance indicator. Empty while healthy
  /// (§spec:performance-indicator).
  final String performanceDisplayText;

  /// Every performance figure, one to a line, for the indicator's hover.
  final String performanceDetails;

  const StatusBarViewState({
    this.phase = SystemPhase.disconnected,
    this.connectionErrorReason,
    this.deviceInfo,
    this.isOperational = false,
    this.safetyState,
    this.activityState,
    this.isHomed,
    this.pluginNames = const [],
    this.plannerBlocksAvailable,
    this.rxBytesAvailable,
    this.performanceLevel = PerformanceLevel.excellent,
    this.performanceDisplayText = '',
    this.performanceDetails = '',
  });

  @override
  List<Object?> get props => [
    phase,
    connectionErrorReason,
    deviceInfo,
    isOperational,
    safetyState,
    activityState,
    isHomed,
    pluginNames,
    plannerBlocksAvailable,
    rxBytesAvailable,
    performanceLevel,
    performanceDisplayText,
    performanceDetails,
  ];
}
