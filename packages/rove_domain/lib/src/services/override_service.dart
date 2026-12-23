/// Domain enums and service interface for real-time override control.
///
/// These enums represent the override actions available in grblHAL
/// without coupling to specific byte values or protocol details.
library;

/// Feed rate override actions.
// ignore: prefer-match-file-name
enum FeedOverrideAction {
  /// Reset to 100%
  reset,

  /// Increase by 10%
  coarseIncrease,

  /// Decrease by 10%
  coarseDecrease,

  /// Increase by 1%
  fineIncrease,

  /// Decrease by 1%
  fineDecrease,
}

/// Rapid traverse override actions.
///
/// Unlike feed and spindle, rapid overrides use discrete percentage
/// levels rather than incremental adjustments.
enum RapidOverrideAction {
  /// Reset to 100%
  reset,

  /// Set to 50%
  half,

  /// Set to 25%
  quarter,
}

/// Spindle speed override actions.
enum SpindleOverrideAction {
  /// Reset to 100%
  reset,

  /// Increase by 10%
  coarseIncrease,

  /// Decrease by 10%
  coarseDecrease,

  /// Increase by 1%
  fineIncrease,

  /// Decrease by 1%
  fineDecrease,

  /// Stop spindle immediately
  stop,
}

/// Service interface for sending real-time override commands to the machine.
///
/// Implementations map domain actions to protocol-specific commands
/// and dispatch them through the communication layer.
abstract class OverrideService {
  /// Adjust the feed rate override.
  void adjustFeedOverride(FeedOverrideAction action);

  /// Adjust the rapid traverse override.
  void adjustRapidOverride(RapidOverrideAction action);

  /// Adjust the spindle speed override.
  void adjustSpindleOverride(SpindleOverrideAction action);
}
