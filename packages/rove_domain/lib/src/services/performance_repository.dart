import '../value_objects/performance_metrics.dart';

/// Repository interface for performance metrics data
///
/// Defines the contract for persisting and retrieving performance
/// data while maintaining domain layer purity.
abstract class PerformanceRepository {
  /// Get current performance metrics
  Future<PerformanceMetrics> getCurrentMetrics();

  /// Update performance metrics with new values
  Future<void> updateMetrics(PerformanceMetrics metrics);

  /// Stream of performance metrics updates
  Stream<PerformanceMetrics> get metricsStream;

  /// Get performance history for analysis
  Future<List<PerformanceMetrics>> getMetricsHistory({
    DateTime? startTime,
    DateTime? endTime,
    int? limit,
  });

  /// Clear performance metrics history
  Future<void> clearHistory();
}
