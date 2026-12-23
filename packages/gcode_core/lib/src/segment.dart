import 'dart:math' as math;

import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

import 'distance.dart';
import 'feed_rate.dart';
import 'machine_kinematics.dart';
import 'point.dart';

/// Sealed value object representing a single movement segment in CNC machine space
/// Each segment corresponds to a single G-code command and handles its own calculations
@immutable
sealed class Segment extends Equatable {
  const Segment._(this.start, this.end);

  /// Starting point of the segment
  final Point start;

  /// Ending point of the segment
  final Point end;

  /// Get the distance of this segment
  Distance get distance {
    final dx = end.x - start.x;
    final dy = end.y - start.y;
    final dz = end.z - start.z;
    final segmentDistance = math.sqrt(dx * dx + dy * dy + dz * dz);

    return Distance.mm(segmentDistance);
  }

  /// Check if this segment involves any movement
  bool get hasMovement => !distance.isZero;

  /// Get the direction vector of this segment (normalized)
  Point get directionVector {
    if (!hasMovement) return Point.xyz(0.0, 0.0, 0.0);

    final dx = end.x - start.x;
    final dy = end.y - start.y;
    final dz = end.z - start.z;
    final magnitude = math.sqrt(dx * dx + dy * dy + dz * dz);

    if (magnitude == 0.0) return Point.xyz(0.0, 0.0, 0.0);

    return Point.xyz(dx / magnitude, dy / magnitude, dz / magnitude);
  }

  /// Check if this segment only involves linear axes (X, Y, Z)
  bool get isLinearOnly {
    return start.a == null &&
        start.b == null &&
        start.c == null &&
        end.a == null &&
        end.b == null &&
        end.c == null;
  }

  /// Interpolate a point along this segment (t from 0.0 to 1.0)
  /// t=0.0 returns start point, t=1.0 returns end point
  Point interpolate(double t) {
    if (t <= 0.0) return start;
    if (t >= 1.0) return end;

    final x = start.x + (end.x - start.x) * t;
    final y = start.y + (end.y - start.y) * t;
    final z = start.z + (end.z - start.z) * t;

    final a = _interpolateOptional(start.a, end.a, t);
    final b = _interpolateOptional(start.b, end.b, t);
    final c = _interpolateOptional(start.c, end.c, t);

    return Point.xyzabc(x, y, z, a, b, c, units: start.units);
  }

  /// Helper method to interpolate optional (nullable) rotary axis values
  /// Used for A, B, C rotary axes which may be null
  double? _interpolateOptional(double? startVal, double? endVal, double t) {
    if (startVal == null && endVal == null) return null;
    final start = startVal ?? 0.0;
    final end = endVal ?? 0.0;

    return start + (end - start) * t;
  }

  /// Get estimated travel time for this segment (abstract - implemented by subtypes)
  Duration? get estimatedTravelTime;

  /// Create a rapid movement segment (G0 command)
  ///
  /// [maxVelocityMmPerMin] overrides the default 10,000 mm/min rate used for
  /// travel time estimates. Pass the bottleneck axis rapid rate from
  /// MachineConfiguration ($110-$112) when available.
  factory Segment.rapid(Point start, Point end, {double? maxVelocityMmPerMin}) {
    return RapidSegment._(start, end, maxVelocityMmPerMin);
  }

  /// Create a linear movement segment with feed rate (G1 command)
  factory Segment.linear(Point start, Point end, FeedRate feedRate) {
    return LinearSegment._(start, end, feedRate);
  }

  /// Create an arc movement segment (G2/G3 command)
  factory Segment.arc(
    Point start,
    Point end,
    Point center,
    bool clockwise,
    FeedRate feedRate,
  ) {
    return ArcSegment._(start, end, center, clockwise, feedRate);
  }

  /// Create a parametric 3D arc segment for arbitrary plane arcs
  factory Segment.parametric3DArc({
    required Point start,
    required Point end,
    required Point center,
    required Vector3 normal,
    required bool clockwise,
    required FeedRate feedRate,
    double arcTolerance = 0.01,
  }) {
    return Parametric3DArcSegment.create(
      start: start,
      end: end,
      center: center,
      normal: normal,
      clockwise: clockwise,
      feedRate: feedRate,
      arcTolerance: arcTolerance,
    );
  }

  @override
  List<Object?> get props => [start, end];
}

/// Rapid movement segment (G0 - moves at machine rapid speed)
final class RapidSegment extends Segment {
  const RapidSegment._(super.start, super.end, this.maxVelocityMmPerMin)
    : super._();

  /// Maximum velocity for travel time estimates.
  /// When null, defaults to 10,000 mm/min (typical CNC rapid rate).
  final double? maxVelocityMmPerMin;

  @override
  Duration? get estimatedTravelTime {
    if (!hasMovement) return Duration.zero;

    final rapidRate = maxVelocityMmPerMin ?? 10000.0;

    final distanceMm = distance.mm;
    if (distanceMm <= 0) return Duration.zero;

    final timeMinutes = distanceMm / rapidRate;
    final timeMilliseconds = (timeMinutes * 60 * 1000).round();

    return Duration(milliseconds: timeMilliseconds);
  }

  @override
  List<Object?> get props => [start, end, maxVelocityMmPerMin];

  @override
  String toString() => 'RapidSegment($start → $end, $distance)';
}

/// Linear movement segment (G1 - moves at specified feed rate)
final class LinearSegment extends Segment {
  const LinearSegment._(super.start, super.end, this.feedRate) : super._();

  /// Create a linear segment (for use by internal callers like blenders).
  static LinearSegment create(Point start, Point end, FeedRate feedRate) =>
      LinearSegment._(start, end, feedRate);

  /// Feed rate for this linear movement
  final FeedRate feedRate;

  @override
  Duration? get estimatedTravelTime {
    if (!hasMovement || feedRate.mmPerMin <= 0) return Duration.zero;

    final distanceMm = distance.mm;
    if (distanceMm <= 0) return Duration.zero;

    // Calculate time in minutes, then convert to Duration
    final timeMinutes = distanceMm / feedRate.mmPerMin;
    final timeMilliseconds = (timeMinutes * 60 * 1000).round();

    return Duration(milliseconds: timeMilliseconds);
  }

  @override
  List<Object?> get props => [start, end, feedRate];

  @override
  String toString() => 'LinearSegment($start → $end, $distance @ $feedRate)';
}

/// Arc movement segment (G2/G3 - circular interpolation at specified feed rate)
final class ArcSegment extends Segment {
  const ArcSegment._(
    super.start,
    super.end,
    this.center,
    this.clockwise,
    this.feedRate,
  ) : super._();

  /// Center point of the arc
  final Point center;

  /// Whether the arc moves clockwise (G2) or counter-clockwise (G3)
  final bool clockwise;

  /// Feed rate for this arc movement
  final FeedRate feedRate;

  @override
  Distance get distance {
    // Calculate arc length using radius and angle
    final startRadius = math.sqrt(
      math.pow(start.x - center.x, 2) + math.pow(start.y - center.y, 2),
    );
    final endRadius = math.sqrt(
      math.pow(end.x - center.x, 2) + math.pow(end.y - center.y, 2),
    );

    // For simplicity, use average radius (should be the same for proper arcs)
    final radius = (startRadius + endRadius) / 2;

    // Calculate angle between start and end points
    final startAngle = math.atan2(start.y - center.y, start.x - center.x);
    final endAngle = math.atan2(end.y - center.y, end.x - center.x);

    var angle = endAngle - startAngle;
    if (!clockwise && angle < 0) angle += 2 * math.pi;
    if (clockwise && angle > 0) angle -= 2 * math.pi;
    angle = angle.abs();

    final arcLength = radius * angle;

    return Distance.mm(arcLength);
  }

  @override
  Duration? get estimatedTravelTime {
    if (!hasMovement || feedRate.mmPerMin <= 0) return Duration.zero;

    final distanceMm = distance.mm;
    if (distanceMm <= 0) return Duration.zero;

    // Calculate time in minutes, then convert to Duration
    final timeMinutes = distanceMm / feedRate.mmPerMin;
    final timeMilliseconds = (timeMinutes * 60 * 1000).round();

    return Duration(milliseconds: timeMilliseconds);
  }

  @override
  Point interpolate(double t) {
    if (t <= 0.0) return start;
    if (t >= 1.0) return end;

    // Calculate arc interpolation
    final startAngle = math.atan2(start.y - center.y, start.x - center.x);
    final endAngle = math.atan2(end.y - center.y, end.x - center.x);

    var angle = endAngle - startAngle;
    if (!clockwise && angle < 0) angle += 2 * math.pi;
    if (clockwise && angle > 0) angle -= 2 * math.pi;

    final currentAngle = startAngle + angle * t;
    final radius = math.sqrt(
      math.pow(start.x - center.x, 2) + math.pow(start.y - center.y, 2),
    );

    final x = center.x + radius * math.cos(currentAngle);
    final y = center.y + radius * math.sin(currentAngle);
    final z = start.z + (end.z - start.z) * t;

    final a = _interpolateOptional(start.a, end.a, t);
    final b = _interpolateOptional(start.b, end.b, t);
    final c = _interpolateOptional(start.c, end.c, t);

    return Point.xyzabc(x, y, z, a, b, c, units: start.units);
  }

  @override
  List<Object?> get props => [start, end, center, clockwise, feedRate];

  @override
  String toString() {
    final direction = clockwise ? 'CW' : 'CCW';

    return 'ArcSegment($start → $end, $distance $direction @ $feedRate)';
  }
}

/// 3D Vector utility class for parametric arc calculations
@immutable
class Vector3 extends Equatable {
  const Vector3(this.x, this.y, this.z);

  final double x;
  final double y;
  final double z;

  @override
  List<Object?> get props => [x, y, z];

  /// Create vector from two points
  Vector3.fromPoints(Point start, Point end)
    : x = end.x - start.x,
      y = end.y - start.y,
      z = end.z - start.z;

  /// Convert to MachineCoordinates (with zero rotational axes)
  Point toPoint() => Point.xyz(x, y, z);

  /// Calculate dot product
  double dot(Vector3 other) => x * other.x + y * other.y + z * other.z;

  /// Calculate cross product
  Vector3 cross(Vector3 other) => Vector3(
    y * other.z - z * other.y,
    z * other.x - x * other.z,
    x * other.y - y * other.x,
  );

  /// Calculate magnitude
  double get magnitude => math.sqrt(x * x + y * y + z * z);

  /// Normalize vector
  Vector3 get normalized {
    final mag = magnitude;

    return mag > 0
        ? Vector3(x / mag, y / mag, z / mag)
        : const Vector3(0, 0, 0);
  }

  /// Scale vector
  Vector3 operator *(double scalar) =>
      Vector3(x * scalar, y * scalar, z * scalar);

  /// Add vectors
  Vector3 operator +(Vector3 other) =>
      Vector3(x + other.x, y + other.y, z + other.z);

  /// Subtract vectors
  Vector3 operator -(Vector3 other) =>
      Vector3(x - other.x, y - other.y, z - other.z);
}

/// Parametric 3D arc segment that discretizes to linear segments for grblHAL compatibility
/// Provides native arc interface while internally generating linear G-code commands
final class Parametric3DArcSegment extends Segment {
  const Parametric3DArcSegment._(
    super.start,
    super.end,
    this.center,
    this.normal,
    this.clockwise,
    this.feedRate,
    this.arcTolerance,
  ) : super._();

  /// Center point of the arc in 3D space
  final Point center;

  /// Normal vector defining the plane of the arc
  final Vector3 normal;

  /// Whether the arc moves clockwise (when viewed from positive normal direction)
  final bool clockwise;

  /// Feed rate for this arc movement
  final FeedRate feedRate;

  /// Arc tolerance for discretization (smaller = more segments)
  final double arcTolerance;

  @override
  Distance get distance {
    // Calculate arc length using radius and angle
    final centerVec = Vector3.fromPoints(center, start);
    final radius = centerVec.magnitude;

    final startVec = Vector3.fromPoints(center, start).normalized;
    final endVec = Vector3.fromPoints(center, end).normalized;

    // Calculate angle between start and end vectors
    final dotProduct = math.max(-1.0, math.min(1.0, startVec.dot(endVec)));
    final angle = math.acos(dotProduct);

    // Always use the shorter arc (minor arc) for corner optimization
    // The angle from acos is already in range [0, pi], which is what we want
    // for corner arcs that should smoothly transition between segments.
    // Note: For corner optimization, we should never need arcs > 180 degrees

    final arcLength = radius * angle;

    return Distance.mm(arcLength);
  }

  @override
  Duration? get estimatedTravelTime {
    if (!hasMovement || feedRate.mmPerMin <= 0) return Duration.zero;

    final distanceMm = distance.mm;
    if (distanceMm <= 0) return Duration.zero;

    // Calculate time in minutes, then convert to Duration
    final timeMinutes = distanceMm / feedRate.mmPerMin;
    final timeMilliseconds = (timeMinutes * 60 * 1000).round();

    return Duration(milliseconds: timeMilliseconds);
  }

  @override
  Point interpolate(double t) {
    if (t <= 0.0) return start;
    if (t >= 1.0) return end;

    // Calculate parametric position along the arc
    final centerVec = Vector3.fromPoints(center, start);
    final radius = centerVec.magnitude;

    final startVec = Vector3.fromPoints(center, start).normalized;
    final endVec = Vector3.fromPoints(center, end).normalized;

    // Calculate angle between start and end
    final dotProduct = math.max(-1.0, math.min(1.0, startVec.dot(endVec)));
    final totalAngle = math.acos(dotProduct);

    // Always use minor arc for corner optimization (totalAngle <= pi)
    // The angle from acos is already in range [0, pi], which ensures minor arc
    // For corner arc optimization, we should never need the major arc path

    // Determine rotation direction based on cross product and normal
    final crossProduct = startVec.cross(endVec);
    final naturalDirection = crossProduct.dot(normal) > 0;

    // If the specified clockwise direction differs from natural direction,
    // and we'd need a major arc, keep it as minor arc but adjust rotation axis instead
    // This ensures we always take the shorter path around the circle

    final currentAngle = totalAngle * t;

    // Create rotation axis that respects the natural shortest direction
    // If clockwise doesn't match natural direction, flip the rotation axis
    final shouldFlipAxis =
        (clockwise && naturalDirection) || (!clockwise && !naturalDirection);
    final rotationAxis = shouldFlipAxis ? normal * -1 : normal;

    // Use Rodrigues' rotation formula
    final cosAngle = math.cos(currentAngle);
    final sinAngle = math.sin(currentAngle);

    final rotatedVec =
        startVec * cosAngle +
        rotationAxis.cross(startVec) * sinAngle +
        rotationAxis * (rotationAxis.dot(startVec)) * (1 - cosAngle);

    final arcPoint =
        (Vector3.fromPoints(Point.xyz(0, 0, 0), center) + rotatedVec * radius)
            .toPoint();

    // Interpolate rotational axes linearly
    final a = _interpolateOptional(start.a, end.a, t);
    final b = _interpolateOptional(start.b, end.b, t);
    final c = _interpolateOptional(start.c, end.c, t);

    return Point.xyzabc(
      arcPoint.x,
      arcPoint.y,
      arcPoint.z,
      a,
      b,
      c,
      units: start.units,
    );
  }

  /// Generate discretized linear segments for grblHAL compatibility
  List<LinearSegment> get discretizedSegments {
    return discretizeWithMachineConfig(null);
  }

  /// Generate discretized linear segments with optional machine configuration
  /// If machineConfig is provided, uses its arc tolerance setting
  List<LinearSegment> discretizeWithMachineConfig(
    MachineKinematics? machineConfig,
  ) {
    if (!hasMovement) return [];

    final centerVec = Vector3.fromPoints(center, start);
    final radius = centerVec.magnitude;

    // Calculate number of segments using grblHAL sagitta-based algorithm
    // Arc tolerance ($12) = sagitta (maximum arc height deviation in mm)
    final arcLength = distance.mm;

    // Get arc tolerance from machine configuration or use instance value
    double sagitta;
    sagitta = machineConfig != null
        ? machineConfig.arcTolerance ?? arcTolerance
        : arcTolerance;

    // Calculate chord length using sagitta formula
    // Formula: chordLength = sqrt(8 * radius * sagitta)
    // This ensures the maximum deviation from the arc is <= sagitta
    final chordLength = math.sqrt(8 * radius * sagitta);

    final numSegments = math.max(2, (arcLength / chordLength).ceil());

    final segments = <LinearSegment>[];
    Point currentPoint = start;

    for (int i = 1; i <= numSegments; i++) {
      final t = i / numSegments;
      final nextPoint = interpolate(t);

      segments.add(LinearSegment._(currentPoint, nextPoint, feedRate));
      currentPoint = nextPoint;
    }

    return segments;
  }

  /// Create factory method for the Segment class
  static Parametric3DArcSegment create({
    required Point start,
    required Point end,
    required Point center,
    required Vector3 normal,
    required bool clockwise,
    required FeedRate feedRate,
    double arcTolerance = 0.002, // Default grblHAL arc tolerance (sagitta)
  }) {
    return Parametric3DArcSegment._(
      start,
      end,
      center,
      normal.normalized,
      clockwise,
      feedRate,
      arcTolerance,
    );
  }

  @override
  List<Object?> get props => [
    start,
    end,
    center,
    normal,
    clockwise,
    feedRate,
    arcTolerance,
  ];

  @override
  String toString() {
    final direction = clockwise ? 'CW' : 'CCW';

    return 'Parametric3DArcSegment($start → $end, $distance $direction @ $feedRate, normal: $normal)';
  }
}
