import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

import 'performance_metrics.dart' show PerformanceLevel;

export 'performance_metrics.dart' show PerformanceLevel;

/// Sealed class representing different performance monitoring sources
///
/// Each source defines its target rate, units, and formatting behavior.
/// Used for type-safe performance event tracking.
@immutable
sealed class PerformanceSource extends Equatable {
  const PerformanceSource();

  /// Human-readable name of this performance source
  String get name;

  /// Target rate that this source should achieve
  double get targetRate;

  /// Units for displaying rate values (e.g., "FPS", "Hz")
  String get units;

  /// Whether this source measures the link to the controller. Such a
  /// source has no rate while no link is open (§spec:performance-indicator).
  bool get measuresLink => false;

  /// Format a rate value with units (e.g., "58.3 FPS")
  String formatValue(double value) => '${value.toStringAsFixed(1)} $units';

  /// Format rate with target percentage (e.g., "Graphics: 58.3 FPS (97% of target)")
  String formatWithTarget(double actual) {
    final percentage = (actual / targetRate * 100).round();

    return '$name: ${formatValue(actual)} ($percentage% of target)';
  }

  /// Get performance level based on percentage of target rate achieved
  PerformanceLevel getPerformanceLevel(double actualRate) {
    final percentage = actualRate / targetRate;
    if (percentage >= 0.95) return .excellent;
    if (percentage >= 0.90) return .good;

    return .poor;
  }

  @override
  List<Object> get props => [name, targetRate, units];
}

/// Graphics rendering performance source
///
/// Tracks frame rendering events with 60 FPS target rate.
class VisualizerSource extends PerformanceSource {
  const VisualizerSource();

  @override
  String get name => 'Graphics';

  @override
  double get targetRate => 60.0;

  @override
  String get units => 'FPS';
}

/// Machine communication performance source
///
/// Tracks status message events with 125 Hz target rate.
class CommunicationSource extends PerformanceSource {
  const CommunicationSource();

  @override
  String get name => 'Communication';

  @override
  double get targetRate => 125.0;

  @override
  String get units => 'Hz';

  @override
  bool get measuresLink => true;
}

// PerformanceLevel is defined in performance_metrics.dart and re-exported
// from the barrel to avoid duplicate symbol conflicts.
