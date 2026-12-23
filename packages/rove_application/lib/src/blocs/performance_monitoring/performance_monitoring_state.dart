import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';
import 'package:rove_domain/rove_domain.dart';

/// States for Performance Monitoring BLoC using source-based architecture
@immutable
sealed class PerformanceMonitoringState extends Equatable {
  const PerformanceMonitoringState();

  @override
  List<Object?> get props => [];
}

/// Initial state - no performance data loaded
final class PerformanceMonitoringInitial extends PerformanceMonitoringState {
  const PerformanceMonitoringInitial();
}

/// Loading performance metrics
final class PerformanceMonitoringLoading extends PerformanceMonitoringState {
  const PerformanceMonitoringLoading();
}

/// Performance metrics successfully loaded and being monitored
final class PerformanceMonitoringLoaded extends PerformanceMonitoringState {
  final CalculatedPerformanceMetrics metrics;

  const PerformanceMonitoringLoaded({required this.metrics});

  /// Copy state with updated metrics
  PerformanceMonitoringLoaded copyWithMetrics(
    CalculatedPerformanceMetrics newMetrics,
  ) {
    return PerformanceMonitoringLoaded(metrics: newMetrics);
  }

  @override
  List<Object> get props => [metrics];
}

/// The last metrics calculation failed; the metrics are the last good ones.
/// Why is a diagnostic the log records, not an operator event.
final class PerformanceMonitoringError extends PerformanceMonitoringState {
  final CalculatedPerformanceMetrics currentMetrics;

  const PerformanceMonitoringError({required this.currentMetrics});

  @override
  List<Object> get props => [currentMetrics];
}
