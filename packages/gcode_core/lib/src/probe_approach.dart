part of 'motion_plan.dart';

/// Positions the tool above a probe target point at a standoff distance.
///
/// The approach consists of a rapid move to standoff height above the
/// probe target, then a controlled feed-rate descent to the standoff
/// position. The actual G38.x probe command is issued by the use case,
/// not by this plan.
///
/// All coordinates are in machine coordinates (MPos).
final class ProbeApproach extends MotionPlan with Equatable {
  const ProbeApproach._({
    required this.probeTarget,
    required this.standoffDistance,
    required this.approachFeedRate,
    required this.clearanceHeight,
    required List<Segment> segments,
  }) : _segments = segments;

  /// The target probe point (in machine coordinates - MPos).
  /// The tool will be positioned [standoffDistance] above this point on Z.
  final Point probeTarget;

  /// Distance above [probeTarget] Z at which to stop (mm, positive).
  /// The probe command issued by the use case covers the remaining gap.
  final double standoffDistance;

  /// Feed rate for the final approach descent.
  final FeedRate approachFeedRate;

  /// Z height for safe rapid travel (MPos Z coordinate).
  final double clearanceHeight;

  final List<Segment> _segments;

  @override
  List<Segment> get segments => _segments;

  /// Create a probe approach motion plan.
  ///
  /// [probeTarget] — the point to probe (MPos). The tool stops
  ///   [standoffDistance] above this point on Z.
  /// [standoffDistance] — gap between approach end and probe target (mm).
  /// [approachFeedRate] — feed rate for the controlled descent.
  /// [clearanceHeight] — safe Z for rapid positioning (MPos Z).
  factory ProbeApproach({
    required Point probeTarget,
    required double standoffDistance,
    required FeedRate approachFeedRate,
    required double clearanceHeight,
  }) {
    assert(standoffDistance > 0, 'Standoff distance must be positive');

    final segments = _generateSegments(
      probeTarget,
      standoffDistance,
      approachFeedRate,
      clearanceHeight,
    );

    return ProbeApproach._(
      probeTarget: probeTarget,
      standoffDistance: standoffDistance,
      approachFeedRate: approachFeedRate,
      clearanceHeight: clearanceHeight,
      segments: segments,
    );
  }

  static List<Segment> _generateSegments(
    Point probeTarget,
    double standoffDistance,
    FeedRate approachFeedRate,
    double clearanceHeight,
  ) {
    final segments = <Segment>[];

    // Clearance position above probe target XY
    final clearancePoint = Point.xyz(
      probeTarget.x,
      probeTarget.y,
      clearanceHeight,
    );

    // Standoff position: above probe target by standoffDistance
    final standoffPoint = Point.xyz(
      probeTarget.x,
      probeTarget.y,
      probeTarget.z + standoffDistance,
    );

    // Controlled descent from clearance to standoff position.
    // The caller is responsible for positioning to clearancePoint
    // (e.g., via a ClearanceRoute). This plan covers only the final
    // approach descent.
    if (clearancePoint != standoffPoint) {
      segments.add(
        Segment.linear(clearancePoint, standoffPoint, approachFeedRate),
      );
    }

    return segments;
  }

  /// The position where the approach ends (standoff above probe target).
  Point get standoffPosition =>
      Point.xyz(probeTarget.x, probeTarget.y, probeTarget.z + standoffDistance);

  @override
  List<String> toGCode() {
    final commands = <String>[];

    for (final segment in segments) {
      if (!segment.hasMovement) continue;

      switch (segment) {
        case RapidSegment():
          commands.add(
            '$millimetreUnits G53 G0 X${_fmt(segment.end.x)} Y${_fmt(segment.end.y)} Z${_fmt(segment.end.z)}',
          );
        case LinearSegment():
          commands.add(
            '$millimetreUnits G53 G1 X${_fmt(segment.end.x)} Y${_fmt(segment.end.y)} Z${_fmt(segment.end.z)} F${_fmt(segment.feedRate.mmPerMin)}',
          );
        case ArcSegment():
        case Parametric3DArcSegment():
          break; // Not used in probe approach
      }
    }

    return commands;
  }

  static String _fmt(double v) {
    final s = v.toStringAsFixed(3);

    return s.replaceAll(RegExp(r'\.?0+$'), '');
  }

  @override
  List<Object?> get props => [
    probeTarget,
    standoffDistance,
    approachFeedRate,
    clearanceHeight,
    _segments,
  ];

  @override
  String toString() =>
      'ProbeApproach(target: $probeTarget, standoff: ${standoffDistance}mm)';
}
