import 'dart:math' as math;

import 'profile_point.dart';

/// Radii and lengths closer than this, in mm, count as equal.
const double profileEpsilon = 0.001;

/// Builds a revolution profile from straight segments and arcs.
///
/// Every straight segment emits its own pair of points carrying the
/// segment's outward normal, so the ring where two segments meet appears
/// twice, once per normal, and shading never blends across the corner.
/// Arcs emit one point per step with the arc's radial normal, so they
/// shade smoothly along their length and stay hard at their ends.
///
/// The profile runs bottom to top. A segment's outward normal is its
/// direction turned clockwise: upward along a wall faces out, outward
/// along a floor faces down, inward along a ceiling faces up.
class ProfilePath {
  final List<ProfilePoint> _points = [];
  double _radius;
  double _height;

  /// Starts a path at ([radius], [height]).
  ProfilePath(this._radius, this._height);

  /// The current radius, in mm.
  double get radius => _radius;

  /// The current height, in mm.
  double get height => _height;

  /// The points emitted so far.
  List<ProfilePoint> get points => List.unmodifiable(_points);

  /// Adds a straight segment to ([radius], [height]).
  ///
  /// A segment shorter than [profileEpsilon] adds nothing.
  void lineTo(double radius, double height) {
    final dr = radius - _radius;
    final dz = height - _height;
    final length = math.sqrt(dr * dr + dz * dz);
    if (length < profileEpsilon) return;
    final normalRadius = dz / length;
    final normalHeight = -dr / length;
    _points
      ..add(
        ProfilePoint(
          radius: _radius,
          height: _height,
          normalRadius: normalRadius,
          normalHeight: normalHeight,
        ),
      )
      ..add(
        ProfilePoint(
          radius: radius,
          height: height,
          normalRadius: normalRadius,
          normalHeight: normalHeight,
        ),
      );
    _radius = radius;
    _height = height;
  }

  /// Adds an arc about ([centerRadius], [centerHeight]) from [startAngle]
  /// to [endAngle], in radians, in [segments] steps.
  ///
  /// Angles are measured from the +radius axis toward +height. The arc's
  /// start point is taken as given; the path must already sit on it.
  void arc({
    required double centerRadius,
    required double centerHeight,
    required double arcRadius,
    required double startAngle,
    required double endAngle,
    required int segments,
  }) {
    for (var i = 0; i <= segments; i++) {
      final angle = startAngle + (endAngle - startAngle) * i / segments;
      final cosA = math.cos(angle);
      final sinA = math.sin(angle);
      _points.add(
        ProfilePoint(
          radius: centerRadius + arcRadius * cosA,
          height: centerHeight + arcRadius * sinA,
          normalRadius: cosA,
          normalHeight: sinA,
        ),
      );
    }
    _radius = centerRadius + arcRadius * math.cos(endAngle);
    _height = centerHeight + arcRadius * math.sin(endAngle);
  }
}
