/// Domain service for buffer management and command timing optimization
/// Contains business rules for managing CNC controller buffer usage
class BufferManagementService {
  /// Target minimum buffer blocks to maintain
  static const double _targetMinUsed = 1.0;

  /// Target maximum buffer blocks to use
  static const double _targetMaxUsed = 8.0;

  /// Minimum command interval in milliseconds (120Hz)
  static const double _minIntervalMs = 8.0;

  /// Maximum command interval in milliseconds (30Hz)
  static const double _maxIntervalMs = 33.0;

  /// Minimum movement distance threshold in millimeters
  static const double _minMovementThreshold = 0.01;

  /// Calculate optimal command interval based on buffer usage
  int calculateCommandInterval(
    int? plannerBlocksAvailable,
    int? maxObservedBufferBlocks,
  ) {
    if (plannerBlocksAvailable == null || maxObservedBufferBlocks == null) {
      return _minIntervalMs.round(); // Default to aggressive if no buffer info
    }

    // Calculate used buffer blocks
    final usedBufferBlocks = (maxObservedBufferBlocks - plannerBlocksAvailable)
        .clamp(0.0, 15.0);

    // Linear interpolation between min and max intervals
    final bufferRatio =
        (usedBufferBlocks - _targetMinUsed) / (_targetMaxUsed - _targetMinUsed);
    final clampedRatio = bufferRatio.clamp(0.0, 1.0);

    return (_minIntervalMs + (_maxIntervalMs - _minIntervalMs) * clampedRatio)
        .round();
  }

  /// Check if move distance is meaningful (worth sending)
  bool isMeaningfulMove(double xDistance, double yDistance) {
    return (xDistance.abs() + yDistance.abs()) > _minMovementThreshold;
  }

  /// Check if 3D move distance is meaningful (worth sending)
  bool isMeaningfulMove3D(
    double xDistance,
    double yDistance,
    double zDistance,
  ) {
    return (xDistance.abs() + yDistance.abs() + zDistance.abs()) >
        _minMovementThreshold;
  }

  /// Calculate buffer utilization percentage
  double calculateBufferUtilization(
    int? plannerBlocksAvailable,
    int? maxObservedBufferBlocks,
  ) {
    if (plannerBlocksAvailable == null || maxObservedBufferBlocks == null) {
      return 0.0;
    }

    final usedBlocks = maxObservedBufferBlocks - plannerBlocksAvailable;

    return (usedBlocks / maxObservedBufferBlocks).clamp(0.0, 1.0);
  }

  /// Determine if buffer is in optimal range
  bool isBufferInOptimalRange(
    int? plannerBlocksAvailable,
    int? maxObservedBufferBlocks,
  ) {
    if (plannerBlocksAvailable == null || maxObservedBufferBlocks == null) {
      return false;
    }

    final usedBlocks = maxObservedBufferBlocks - plannerBlocksAvailable;

    return usedBlocks >= _targetMinUsed && usedBlocks <= _targetMaxUsed;
  }

  /// Get buffer management configuration
  BufferManagementConfig getConfig() {
    return const BufferManagementConfig(
      targetMinUsed: _targetMinUsed,
      targetMaxUsed: _targetMaxUsed,
      minIntervalMs: _minIntervalMs,
      maxIntervalMs: _maxIntervalMs,
      minMovementThreshold: _minMovementThreshold,
    );
  }
}

/// Configuration data for buffer management
class BufferManagementConfig {
  final double targetMinUsed;
  final double targetMaxUsed;
  final double minIntervalMs;
  final double maxIntervalMs;
  final double minMovementThreshold;

  const BufferManagementConfig({
    required this.targetMinUsed,
    required this.targetMaxUsed,
    required this.minIntervalMs,
    required this.maxIntervalMs,
    required this.minMovementThreshold,
  });
}
