import 'dart:math' as math;

import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

import 'axis.dart';

/// Sealed value object representing a point in 6-dimensional CNC machine space
/// Encapsulates position along linear axes (X, Y, Z) in mm or inches, and
/// optional rotational axes (A, B, C) in degrees (?)
///
/// Includes unit handling (mm/inch) and conversion methods to help deal with
/// G20/G21/$13 nonsense
///
@immutable
sealed class Point extends Equatable {
  const Point._(this.x, this.y, this.z, this.a, this.b, this.c, this.units);

  /// Linear axis coordinates (required)
  final double x;
  final double y;
  final double z;

  /// Rotational axis coordinates (optional)
  final double? a;
  final double? b;
  final double? c;
  final String units;

  /// G20/G21 units
  static const List<String> _supportedUnits = ['mm', 'inch'];
  static const double _inchToMmFactor = 25.4;
  static const double _mmToInchFactor = 1 / _inchToMmFactor;

  /// Create a 3D point with linear axes only
  factory Point.xyz(double x, double y, double z, {String units = 'mm'}) {
    return _PointImpl(x: x, y: y, z: z, units: units);
  }

  /// Create coordinates with explicit values (factory method for tests)
  factory Point.create({
    required double x,
    required double y,
    required double z,
    String units = 'mm',
  }) {
    return _PointImpl(x: x, y: y, z: z, units: units);
  }

  /// Create a full 6D point
  factory Point.xyzabc(
    double x,
    double y,
    double z,
    double? a,
    double? b,
    double? c, {
    String units = 'mm',
  }) {
    return _PointImpl(x: x, y: y, z: z, a: a, b: b, c: c, units: units);
  }

  /// Create point at origin
  factory Point.zero({String units = 'mm'}) {
    return _PointImpl(
      x: 0.0,
      y: 0.0,
      z: 0.0,
      a: 0.0,
      b: 0.0,
      c: 0.0,
      units: units,
    );
  }

  /// Create new point with offset
  Point copyWithOffset(double dx, double dy, double dz) {
    return _PointImpl(
      x: x + dx,
      y: y + dy,
      z: z + dz,
      a: a,
      b: b,
      c: c,
      units: units,
    );
  }

  /// Validate units are supported
  bool get hasValidUnits => _supportedUnits.contains(units);

  /// Get coordinates in millimeters
  Point get inMm {
    if (units == 'mm') return this;

    return _PointImpl(
      x: x * _inchToMmFactor,
      y: y * _inchToMmFactor,
      z: z * _inchToMmFactor,
      a: a != null ? a! * _inchToMmFactor : null,
      b: b != null ? b! * _inchToMmFactor : null,
      c: c != null ? c! * _inchToMmFactor : null,
    );
  }

  /// Get coordinates in inches
  Point get inInches {
    if (units == 'inch') return this;

    return _PointImpl(
      x: x * _mmToInchFactor,
      y: y * _mmToInchFactor,
      z: z * _mmToInchFactor,
      a: a != null ? a! * _mmToInchFactor : null,
      b: b != null ? b! * _mmToInchFactor : null,
      c: c != null ? c! * _mmToInchFactor : null,
      units: 'inch',
    );
  }

  /// Calculate Euclidean distance from another coordinate
  double distanceTo(Point other) {
    // Convert to same units for comparison
    final otherInSameUnits = units == 'mm' ? other.inMm : other.inInches;
    final dx = x - otherInSameUnits.x;
    final dy = y - otherInSameUnits.y;
    final dz = z - otherInSameUnits.z;

    return math.sqrt(dx * dx + dy * dy + dz * dz);
  }

  /// Calculate Euclidean distance from origin
  double get magnitude => math.sqrt(x * x + y * y + z * z);

  /// Get point value for a specific axis
  double? getValue(Axis axis) {
    return switch (axis) {
      XAxis() => x,
      YAxis() => y,
      ZAxis() => z,
      AAxis() => a,
      BAxis() => b,
      CAxis() => c,
    };
  }

  /// Check if this point has rotational axes
  bool get hasRotationalAxes => a != null || b != null || c != null;

  /// Check if this point is at the origin
  bool get isOrigin {
    return x == 0.0 &&
        y == 0.0 &&
        z == 0.0 &&
        (a == null || a == 0.0) &&
        (b == null || b == 0.0) &&
        (c == null || c == 0.0);
  }

  /// Get only the linear component as a 3D point
  Point get linearOnly => Point.xyz(x, y, z, units: units);

  /// Create a new point with updated value for specific axis
  Point withAxisValue(Axis axis, double value) {
    return switch (axis) {
      XAxis() => Point.xyzabc(value, y, z, a, b, c, units: units),
      YAxis() => Point.xyzabc(x, value, z, a, b, c, units: units),
      ZAxis() => Point.xyzabc(x, y, value, a, b, c, units: units),
      AAxis() => Point.xyzabc(x, y, z, value, b, c, units: units),
      BAxis() => Point.xyzabc(x, y, z, a, value, c, units: units),
      CAxis() => Point.xyzabc(x, y, z, a, b, value, units: units),
    };
  }

  @override
  List<Object?> get props => [x, y, z, a, b, c, units];

  @override
  bool? get stringify => null;

  @override
  String toString() {
    final coords = StringBuffer('Point(X:$x, Y:$y, Z:$z');
    if (a != null) coords.write(', A:$a');
    if (b != null) coords.write(', B:$b');
    if (c != null) coords.write(', C:$c');
    coords.write(' $units)');

    return coords.toString();
  }
}

final class _PointImpl extends Point {
  const _PointImpl({
    required double x,
    required double y,
    required double z,
    double? a,
    double? b,
    double? c,
    String units = 'mm',
  }) : super._(x, y, z, a, b, c, units);
}
