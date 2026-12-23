import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

import 'performance_source.dart';

/// Calculated performance metrics from the performance monitoring system
///
/// Contains actual rates calculated from events, along with performance analysis.
@immutable
class CalculatedPerformanceMetrics extends Equatable {
  final Map<PerformanceSource, double> rates;

  CalculatedPerformanceMetrics({required Map<PerformanceSource, double> rates})
    : rates = Map.unmodifiable(rates);

  /// Create empty metrics
  CalculatedPerformanceMetrics.empty() : rates = Map.unmodifiable(const {});

  /// Create metrics
  factory CalculatedPerformanceMetrics.create(
    Map<PerformanceSource, double> rates,
  ) {
    return CalculatedPerformanceMetrics(rates: Map.unmodifiable(rates));
  }

  /// Get rate for a specific source, or 0.0 if not available
  double getRate(PerformanceSource source) => rates[source] ?? 0.0;

  /// Get all active sources (sources with rate > 0) in explicit display order
  List<PerformanceSource> get activeSources {
    // Define explicit priority order: visualizer first, communication second
    const orderedSources = [VisualizerSource(), CommunicationSource()];

    return orderedSources
        .where(
          (source) => rates.containsKey(source) && (rates[source] ?? 0) > 0,
        )
        .toList();
  }

  /// Check if we have data for a specific source
  bool hasDataFor(PerformanceSource source) => rates.containsKey(source);

  /// Get overall performance level (minimum of all active sources)
  PerformanceLevel get overallPerformanceLevel {
    if (activeSources.isEmpty) return PerformanceLevel.poor;

    final levels = activeSources
        .map((source) => source.getPerformanceLevel(getRate(source)))
        .toList();

    // Return the worst performance level
    if (levels.contains(PerformanceLevel.poor)) return PerformanceLevel.poor;
    if (levels.contains(PerformanceLevel.good)) return PerformanceLevel.good;

    return PerformanceLevel.excellent;
  }

  /// Format display text showing all active rates
  String formatDisplayText() {
    if (activeSources.isEmpty) return 'No performance data';

    return activeSources
        .map((source) => source.formatValue(getRate(source)))
        .join(' / ');
  }

  /// Get status description for all sources
  String get statusDescription {
    if (activeSources.isEmpty) return 'No active performance sources';

    final descriptions = activeSources.map((source) {
      final rate = getRate(source);
      final level = source.getPerformanceLevel(rate);

      return '${source.name}: ${level.name}';
    });

    return descriptions.join(', ');
  }

  @override
  List<Object> get props => [rates];

  @override
  String toString() => 'CalculatedPerformanceMetrics(rates: $rates)';
}
