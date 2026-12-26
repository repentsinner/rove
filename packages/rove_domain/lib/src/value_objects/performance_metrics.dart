import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Domain entity representing graphics performance metrics
///
/// Contains rendering performance data including frame rate,
/// geometry complexity, and draw call efficiency metrics.
@immutable
class PerformanceMetrics extends Equatable {
  final double fps;
  final int polygons;
  final int drawCalls;
  final double statusRate; // Messages per second from machine communication

  const PerformanceMetrics({
    required this.fps,
    required this.polygons,
    required this.drawCalls,
    required this.statusRate,
  });

  /// Create default/empty performance metrics
  const PerformanceMetrics.empty()
    : fps = 0.0,
      polygons = 0,
      drawCalls = 0,
      statusRate = 0.0;

  /// Create performance metrics
  const PerformanceMetrics.create({
    required this.fps,
    required this.polygons,
    required this.drawCalls,
    required this.statusRate,
  });

  /// Check if metrics indicate good performance
  bool get isPerformanceGood => fps >= 30.0;

  /// Check if metrics indicate poor performance
  bool get isPerformancePoor => fps < 15.0;

  /// Get performance quality description
  String get performanceQuality {
    if (fps >= 60.0) return 'Excellent';
    if (fps >= 30.0) return 'Good';
    if (fps >= 15.0) return 'Fair';

    return 'Poor';
  }

  /// Calculate FPS performance percentage (target: 60 FPS)
  double get fpsPerformancePercentage => fps / 60.0;

  /// Calculate status rate performance percentage (target: 125 Hz)
  double get statusRatePerformancePercentage => statusRate / 125.0;

  /// Get overall performance percentage (minimum of fps and status rate)
  double get overallPerformancePercentage {
    return [
      fpsPerformancePercentage,
      statusRatePerformancePercentage,
    ].reduce((a, b) => a < b ? a : b);
  }

  /// Get performance status color indicator
  PerformanceLevel get performanceLevel {
    final percentage = overallPerformancePercentage;
    if (percentage >= 0.95) return .excellent;
    if (percentage >= 0.90) return .good;

    return .poor;
  }

  /// Get FPS-only performance level (for when not connected to machine)
  PerformanceLevel get fpsOnlyPerformanceLevel {
    final percentage = fpsPerformancePercentage;
    if (percentage >= 0.95) return .excellent;
    if (percentage >= 0.90) return .good;

    return .poor;
  }

  /// Format display text for status bar
  String formatDisplayText({required bool includeStatusRate}) {
    if (includeStatusRate && statusRate > 0) {
      return '${fps.toStringAsFixed(1)} FPS / ${statusRate.toStringAsFixed(1)} Hz';
    }

    return '${fps.toStringAsFixed(1)} FPS';
  }

  @override
  List<Object> get props => [fps, polygons, drawCalls, statusRate];

  @override
  String toString() =>
      'PerformanceMetrics(fps: $fps, polygons: $polygons, drawCalls: $drawCalls, statusRate: $statusRate)';
}

/// Domain entity representing performance analysis results
///
/// Contains statistical analysis of performance metrics over time.
@immutable
class PerformanceAnalysis extends Equatable {
  final double averageFps;
  final double minFps;
  final double maxFps;
  final double averagePolygons;
  final double averageDrawCalls;
  final double averageStatusRate;
  final int sampleCount;
  final Duration timeSpan;

  const PerformanceAnalysis({
    required this.averageFps,
    required this.minFps,
    required this.maxFps,
    required this.averagePolygons,
    required this.averageDrawCalls,
    required this.averageStatusRate,
    required this.sampleCount,
    required this.timeSpan,
  });

  /// Create empty performance analysis
  const PerformanceAnalysis.empty()
    : averageFps = 0.0,
      minFps = 0.0,
      maxFps = 0.0,
      averagePolygons = 0.0,
      averageDrawCalls = 0.0,
      averageStatusRate = 0.0,
      sampleCount = 0,
      timeSpan = Duration.zero;

  /// Check if analysis indicates stable performance
  bool get isStablePerformance {
    if (sampleCount < 2) return false;
    final fpsRange = maxFps - minFps;

    return fpsRange <= (averageFps * 0.2); // Within 20% variance
  }

  /// Get performance stability description
  String get stabilityDescription {
    if (!isStablePerformance) return 'Unstable';
    if (averageFps >= 50.0) return 'Excellent';
    if (averageFps >= 30.0) return 'Stable';

    return 'Poor but stable';
  }

  @override
  List<Object> get props => [
    averageFps,
    minFps,
    maxFps,
    averagePolygons,
    averageDrawCalls,
    averageStatusRate,
    sampleCount,
    timeSpan,
  ];

  @override
  String toString() =>
      'PerformanceAnalysis(avgFps: $averageFps, samples: $sampleCount)';
}

/// Performance level enumeration for categorizing performance quality
enum PerformanceLevel {
  excellent, // >= 95% of target performance
  good, // >= 90% of target performance
  poor; // < 90% of target performance

  /// The level of a rate that reaches [share] of its target.
  static PerformanceLevel ofShare(double share) {
    if (share >= 0.95) return .excellent;
    if (share >= 0.90) return .good;

    return .poor;
  }

  /// The worse of this level and [other].
  PerformanceLevel worse(PerformanceLevel other) =>
      index >= other.index ? this : other;
}
