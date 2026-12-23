import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Sealed state hierarchy for the guidance precondition ladder (§spec:guidance).
///
/// Each variant represents a rung in the ladder. The cubit evaluates
/// preconditions top-to-bottom and emits the lowest unsatisfied rung.
/// Consumers pattern-match exhaustively.
@immutable
sealed class GuidanceState extends Equatable {
  const GuidanceState();
}

/// Rung 1: No machine profiles exist.
final class GuidanceNeedsProfile extends GuidanceState {
  const GuidanceNeedsProfile();

  @override
  List<Object?> get props => [];
}

/// Rung 2: Profiles exist but none is active.
final class GuidanceNeedsActiveProfile extends GuidanceState {
  const GuidanceNeedsActiveProfile();

  @override
  List<Object?> get props => [];
}

/// Rung 3: Active profile exists but not connected.
final class GuidanceNeedsConnection extends GuidanceState {
  final String? profileName;

  const GuidanceNeedsConnection({this.profileName});

  @override
  List<Object?> get props => [profileName];
}

/// Rung 4: Connection in progress (connecting or initializing).
final class GuidanceInitializing extends GuidanceState {
  final String? profileName;

  /// True during the transport handshake phase, false during initialization.
  final bool isConnecting;

  const GuidanceInitializing({this.profileName, this.isConnecting = false});

  @override
  List<Object?> get props => [profileName, isConnecting];
}

/// The machine is connected and reporting, and the controller has not
/// yet reported its settings (§spec:system-lifecycle). A precondition of
/// "Ready to cut," not an actionable operator rung: the settings load
/// when the controller can give them, and while it cannot, the
/// initialization's own task says why.
final class GuidanceLoadingSettings extends GuidanceState {
  const GuidanceLoadingSettings();

  @override
  List<Object?> get props => [];
}

/// Rung 5: Machine is in alarm state — needs recovery.
final class GuidanceNeedsAlarmRecovery extends GuidanceState {
  final int? alarmCode;

  const GuidanceNeedsAlarmRecovery({this.alarmCode});

  @override
  List<Object?> get props => [alarmCode];
}

/// Rung 6: Machine is homing — wait for completion.
final class GuidanceNeedsHoming extends GuidanceState {
  const GuidanceNeedsHoming();

  @override
  List<Object?> get props => [];
}

/// Rung 7: Machine is busy (featureActive or restricted) — wait for idle.
final class GuidanceWaitingForIdle extends GuidanceState {
  /// True when a feature is actively driving the machine (Running, Jogging,
  /// Hold, Tool). False for restricted states (Door, Sleep, Unknown, etc.)
  /// that are handled by dedicated machine state cubits.
  final bool isFeatureActive;

  const GuidanceWaitingForIdle({this.isFeatureActive = false});

  @override
  List<Object?> get props => [isFeatureActive];
}

/// Rung 8: No G-code files loaded.
final class GuidanceNeedsFile extends GuidanceState {
  const GuidanceNeedsFile();

  @override
  List<Object?> get props => [];
}

/// Rung 9: Files loaded but none selected.
final class GuidanceNeedsFileSelection extends GuidanceState {
  const GuidanceNeedsFileSelection();

  @override
  List<Object?> get props => [];
}

/// Pre-run validation is running for the selected program.
///
/// A precondition of "Ready to cut," not an actionable operator rung —
/// validation runs autonomously on program selection (§spec:guidance). Held
/// below Ready while validation is in flight; transient (status bar only, no
/// task), the same treatment as homing-in-progress.
final class GuidanceValidating extends GuidanceState {
  const GuidanceValidating();

  @override
  List<Object?> get props => [];
}

/// Pre-run validation found blocking findings for the selected program.
///
/// Holds the ladder below Ready (§spec:guidance). Reports no guidance task:
/// the operator's action ("fix the program or tool table") is owned by the
/// independent error-category validation task (§spec:pre-run-validation). The
/// start gate is enforced at the bloc (§spec:program-execution).
final class GuidanceBlockedOnValidation extends GuidanceState {
  const GuidanceBlockedOnValidation();

  @override
  List<Object?> get props => [];
}

/// All preconditions satisfied — ready to start a job.
final class GuidanceReady extends GuidanceState {
  const GuidanceReady();

  @override
  List<Object?> get props => [];
}

/// Rung 10: The machine is actively executing a job (Running, ToolChange,
/// Paused).
///
/// Terminal rung of the guidance ladder. The system guided the user
/// through all preconditions to reach this outcome. No UserTask is reported.
final class GuidanceActiveJob extends GuidanceState {
  const GuidanceActiveJob();

  @override
  List<Object?> get props => [];
}
