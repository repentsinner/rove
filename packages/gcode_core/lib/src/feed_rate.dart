import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Value object representing feed rate with validation and units
/// Encapsulates feed rate value with business rules and unit conversion
@immutable
class FeedRate extends Equatable {
  const FeedRate._(this._value, this._unit);

  final double _value;
  final FeedRateUnit _unit;

  /// Maximum safe feed rate (mm/min)
  static const double maxMmPerMin = 10000.0;

  /// Minimum feed rate (mm/min)
  static const double minMmPerMin = 1.0;

  /// Create feed rate in mm/min with validation
  factory FeedRate.mmPerMin(double value) {
    if (value < minMmPerMin) {
      throw ArgumentError(
        'Feed rate too low (min $minMmPerMin mm/min): $value',
      );
    }
    if (value > maxMmPerMin) {
      throw ArgumentError(
        'Feed rate too high (max $maxMmPerMin mm/min): $value',
      );
    }

    return FeedRate._(value, .mmPerMin);
  }

  /// Create feed rate in inches/min with validation
  factory FeedRate.inchesPerMin(double value) {
    final mmValue = value * 25.4; // Convert to mm/min for validation
    if (mmValue < minMmPerMin) {
      throw ArgumentError(
        'Feed rate too low (min ${(minMmPerMin / 25.4).toStringAsFixed(2)} in/min): $value',
      );
    }
    if (mmValue > maxMmPerMin) {
      throw ArgumentError(
        'Feed rate too high (max ${(maxMmPerMin / 25.4).toStringAsFixed(0)} in/min): $value',
      );
    }

    return FeedRate._(value, .inchesPerMin);
  }

  /// Create zero feed rate (stopped)
  factory FeedRate.zero() => const FeedRate._(0.0, .mmPerMin);

  /// Get value in current unit
  double get value => _value;

  /// Get unit
  FeedRateUnit get unit => _unit;

  /// Check if feed rate is zero (stopped)
  bool get isZero => _value == 0.0;

  /// Check if feed rate is running
  bool get isRunning => _value > 0.0;

  /// Check if feed rate is at maximum
  bool get isAtMaximum {
    switch (_unit) {
      case .mmPerMin:
        return _value >= maxMmPerMin;
      case .inchesPerMin:
        return (_value * 25.4) >= maxMmPerMin;
    }
  }

  /// Get value in mm/min regardless of current unit
  double get mmPerMin {
    switch (_unit) {
      case .mmPerMin:
        return _value;
      case .inchesPerMin:
        return _value * 25.4;
    }
  }

  /// Get value in inches/min regardless of current unit
  double get inchesPerMin {
    switch (_unit) {
      case .mmPerMin:
        return _value / 25.4;
      case .inchesPerMin:
        return _value;
    }
  }

  /// Convert to different unit
  FeedRate convertTo(FeedRateUnit targetUnit) {
    if (_unit == targetUnit) return this;

    switch (targetUnit) {
      case .mmPerMin:
        return FeedRate.mmPerMin(mmPerMin);
      case .inchesPerMin:
        return FeedRate.inchesPerMin(inchesPerMin);
    }
  }

  /// Create feed rate with percentage change
  FeedRate adjustByPercentage(double percentageChange) {
    final newValue = _value * (1.0 + percentageChange / 100.0);

    return FeedRate._(_value + (newValue - _value), _unit);
  }

  /// Compare feed rates
  bool operator >(FeedRate other) => mmPerMin > other.mmPerMin;
  bool operator <(FeedRate other) => mmPerMin < other.mmPerMin;
  bool operator >=(FeedRate other) => mmPerMin >= other.mmPerMin;
  bool operator <=(FeedRate other) => mmPerMin <= other.mmPerMin;

  @override
  List<Object> get props => [_value, _unit];

  @override
  String toString() {
    final unitStr = _unit == .mmPerMin ? 'mm/min' : 'in/min';

    return 'FeedRate(${_value.toStringAsFixed(1)} $unitStr)';
  }
}

/// Units for feed rate measurement
enum FeedRateUnit {
  mmPerMin('mm/min', 1.0, 'Millimeters per minute'),
  inchesPerMin('in/min', 25.4, 'Inches per minute');

  const FeedRateUnit(this.symbol, this.toMmPerMinMultiplier, this.displayName);

  /// Short symbol for the unit (e.g., 'mm/min', 'in/min')
  final String symbol;

  /// Conversion multiplier to convert this unit to mm/min
  final double toMmPerMinMultiplier;

  /// Human-readable display name
  final String displayName;

  /// Convert a value from this unit to another unit
  double convertTo(double value, FeedRateUnit target) {
    if (this == target) return value;
    final mmPerMinValue = value * toMmPerMinMultiplier;

    return mmPerMinValue / target.toMmPerMinMultiplier;
  }

  /// Convert a value from this unit to mm/min
  double toMmPerMin(double value) => value * toMmPerMinMultiplier;

  /// Convert a value from mm/min to this unit
  double fromMmPerMin(double mmPerMinValue) =>
      mmPerMinValue / toMmPerMinMultiplier;
}
