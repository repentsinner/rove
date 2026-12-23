import 'dart:async';
import 'package:rove_domain/rove_domain.dart';

/// In-memory implementation of PerformanceRepository
///
/// Stores performance metrics in memory with reactive streams.
/// Suitable for real-time performance monitoring without persistence.
class PerformanceRepositoryImpl implements PerformanceRepository {
  PerformanceMetrics _currentMetrics = const PerformanceMetrics.empty();
  final List<PerformanceMetrics> _history = [];
  final StreamController<PerformanceMetrics> _metricsController =
      StreamController<PerformanceMetrics>.broadcast();

  /// Maximum history entries to keep in memory
  static const int _maxHistorySize = 1000;

  @override
  Future<PerformanceMetrics> getCurrentMetrics() async {
    return _currentMetrics;
  }

  @override
  Future<void> updateMetrics(PerformanceMetrics metrics) async {
    _currentMetrics = metrics;

    // Add to history with size limit
    _history.add(metrics);
    if (_history.length > _maxHistorySize) {
      _history.removeRange(0, _history.length - _maxHistorySize);
    }

    // Notify streams
    _metricsController.add(metrics);
  }

  @override
  Stream<PerformanceMetrics> get metricsStream => _metricsController.stream;

  @override
  Future<List<PerformanceMetrics>> getMetricsHistory({
    DateTime? startTime,
    DateTime? endTime,
    int? limit,
  }) async {
    var filteredHistory = _history.toList();

    // Apply limit if specified
    if (limit != null && filteredHistory.length > limit) {
      filteredHistory = filteredHistory.take(limit).toList();
    }

    return filteredHistory;
  }

  @override
  Future<void> clearHistory() async {
    _history.clear();
  }

  /// Clean up resources
  void dispose() {
    _metricsController.close();
  }
}
