import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Value object representing a distance with validation and units
/// Encapsulates distance value with business rules and unit conversion
@immutable
class Distance extends Equatable {
  const Distance._(this._value, this._unit);

  final double _value;
  final DistanceUnit _unit;

  /// Create distance in millimeters.
  ///
  /// No range policy is enforced — path geometry distances routinely
  /// exceed 1 m on production machines. Jog-input policy (duration
  /// cap, step floor) lives in [DiscreteJogUseCase]. See §spec:jogging.
  factory Distance.mm(double value) => Distance._(value, .mm);

  /// Create distance in inches.
  ///
  /// No range policy is enforced. See [Distance.mm].
  factory Distance.inches(double value) => Distance._(value, .inches);

  /// Create zero distance
  factory Distance.zero() => const Distance._(0.0, .mm);

  /// Get value in current unit
  double get value => _value;

  /// Get unit
  DistanceUnit get unit => _unit;

  /// Get absolute value
  double get abs => _value.abs();

  /// Check if distance is positive
  bool get isPositive => _value > 0;

  /// Check if distance is negative
  bool get isNegative => _value < 0;

  /// Check if distance is zero
  bool get isZero => _value == 0.0;

  /// Get value in millimeters regardless of current unit
  double get mm {
    switch (_unit) {
      case .mm:
        return _value;
      case .inches:
        return _value * 25.4;
    }
  }

  /// Get value in inches regardless of current unit
  double get inches {
    switch (_unit) {
      case .mm:
        return _value / 25.4;
      case .inches:
        return _value;
    }
  }

  /// Convert to different unit
  Distance convertTo(DistanceUnit targetUnit) {
    if (_unit == targetUnit) return this;

    switch (targetUnit) {
      case .mm:
        return Distance.mm(mm);
      case .inches:
        return Distance.inches(inches);
    }
  }

  /// Create opposite direction distance
  Distance get opposite => Distance._(-_value, _unit);

  /// Add another distance (must be same unit)
  Distance operator +(Distance other) {
    if (_unit != other._unit) {
      throw ArgumentError(
        'Cannot add distances with different units: $_unit vs ${other._unit}',
      );
    }

    return Distance._(_value + other._value, _unit);
  }

  /// Subtract another distance (must be same unit)
  Distance operator -(Distance other) {
    if (_unit != other._unit) {
      throw ArgumentError(
        'Cannot subtract distances with different units: $_unit vs ${other._unit}',
      );
    }

    return Distance._(_value - other._value, _unit);
  }

  /// Multiply by scalar
  Distance operator *(double scalar) {
    return Distance._(_value * scalar, _unit);
  }

  /// Divide by scalar
  Distance operator /(double scalar) {
    if (scalar == 0) {
      throw ArgumentError('Cannot divide distance by zero');
    }

    return Distance._(_value / scalar, _unit);
  }

  @override
  List<Object> get props => [_value, _unit];

  @override
  String toString() {
    final unitStr = _unit == .mm ? 'mm' : 'in';

    return 'Distance(${_value.toStringAsFixed(3)} $unitStr)';
  }
}

/// Units for distance measurement
enum DistanceUnit {
  mm('mm', 1.0, 'Millimeters'),
  inches('in', 25.4, 'Inches');

  const DistanceUnit(this.symbol, this.toMmMultiplier, this.displayName);

  /// Short symbol for the unit (e.g., 'mm', 'in')
  final String symbol;

  /// Conversion multiplier to convert this unit to millimeters
  final double toMmMultiplier;

  /// Human-readable display name
  final String displayName;

  /// Convert a value from this unit to another unit
  double convertTo(double value, DistanceUnit target) {
    if (this == target) return value;
    final mmValue = value * toMmMultiplier;

    return mmValue / target.toMmMultiplier;
  }

  /// Convert a value from this unit to millimeters
  double toMm(double value) => value * toMmMultiplier;

  /// Convert a value from millimeters to this unit
  double fromMm(double mmValue) => mmValue / toMmMultiplier;
}
