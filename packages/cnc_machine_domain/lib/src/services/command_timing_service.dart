import 'dart:math';

/// Domain service for command timing and scheduling
/// Contains business rules for optimal command timing
class CommandTimingService {
  /// Whether [targetIntervalMs] has passed since [lastCommandTime], as of
  /// [now]. The caller supplies the time, so the rule is a pure function.
  bool shouldSendCommand(
    DateTime? lastCommandTime,
    int targetIntervalMs, {
    required DateTime now,
  }) {
    if (lastCommandTime == null) return true;

    return now.difference(lastCommandTime).inMilliseconds >= targetIntervalMs;
  }

  /// Calculate actual command frequency based on timing history
  double calculateActualFrequency(List<DateTime> commandTimes) {
    if (commandTimes.length < 2) return 0.0;

    final totalDuration = commandTimes.last
        .difference(commandTimes.first)
        .inMilliseconds;

    if (totalDuration <= 0) return 0.0;

    final commandCount = commandTimes.length - 1;

    return (commandCount * 1000.0) / totalDuration; // Commands per second
  }

  /// Validate target interval is within acceptable bounds
  bool isValidTargetInterval(int intervalMs) {
    const int minInterval = 1; // 1000Hz max
    const int maxInterval = 1000; // 1Hz min

    return intervalMs >= minInterval && intervalMs <= maxInterval;
  }

  /// Get recommended interval based on system performance
  int getRecommendedInterval({
    required double systemLoad,
    required int baseIntervalMs,
  }) {
    if (systemLoad < 0.0 || systemLoad > 1.0) {
      throw ArgumentError(
        'System load must be between 0.0 and 1.0: $systemLoad',
      );
    }

    // Increase interval as system load increases
    final loadMultiplier = 1.0 + (systemLoad * 0.5); // Up to 50% increase
    final adjustedInterval = (baseIntervalMs * loadMultiplier).round();

    return adjustedInterval.clamp(baseIntervalMs, baseIntervalMs * 2);
  }

  /// Calculate timing statistics from command history
  CommandTimingStats calculateTimingStats(List<DateTime> commandTimes) {
    if (commandTimes.length < 2) {
      return const CommandTimingStats(
        averageIntervalMs: 0.0,
        minIntervalMs: 0.0,
        maxIntervalMs: 0.0,
        jitterMs: 0.0,
        frequency: 0.0,
      );
    }

    final intervals = <int>[];
    for (int i = 1; i < commandTimes.length; i++) {
      final interval = commandTimes[i]
          .difference(commandTimes[i - 1])
          .inMilliseconds;
      intervals.add(interval);
    }

    final averageInterval =
        intervals.reduce((a, b) => a + b) / intervals.length;
    final minInterval = intervals.reduce((a, b) => a < b ? a : b).toDouble();
    final maxInterval = intervals.reduce((a, b) => a > b ? a : b).toDouble();

    // Calculate jitter (standard deviation)
    final variance =
        intervals
            .map(
              (interval) =>
                  (interval - averageInterval) * (interval - averageInterval),
            )
            .reduce((a, b) => a + b) /
        intervals.length;
    final jitter = variance > 0 ? sqrt(variance) : 0.0;

    final frequency = calculateActualFrequency(commandTimes);

    return CommandTimingStats(
      averageIntervalMs: averageInterval,
      minIntervalMs: minInterval,
      maxIntervalMs: maxInterval,
      jitterMs: jitter,
      frequency: frequency,
    );
  }
}

/// Statistics for command timing analysis
class CommandTimingStats {
  final double averageIntervalMs;
  final double minIntervalMs;
  final double maxIntervalMs;
  final double jitterMs;
  final double frequency;

  const CommandTimingStats({
    required this.averageIntervalMs,
    required this.minIntervalMs,
    required this.maxIntervalMs,
    required this.jitterMs,
    required this.frequency,
  });

  @override
  String toString() {
    return 'CommandTimingStats('
        'avg: ${averageIntervalMs.toStringAsFixed(1)}ms, '
        'min: ${minIntervalMs.toStringAsFixed(1)}ms, '
        'max: ${maxIntervalMs.toStringAsFixed(1)}ms, '
        'jitter: ${jitterMs.toStringAsFixed(1)}ms, '
        'freq: ${frequency.toStringAsFixed(1)}Hz)';
  }
}
