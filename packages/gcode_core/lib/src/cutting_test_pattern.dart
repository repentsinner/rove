part of 'motion_plan.dart';

/// Plunge → cut → retract sequence for verifying feed rates and depth of cut.
///
/// Generates a 3-phase motion: controlled plunge to [depthOfCut] below
/// [start], linear cut along [cutAxis] for [cutDistance], then rapid
/// retract to [clearanceHeight]. Used to verify spindle load, chip
/// evacuation, and surface finish before running a full job.
///
/// All coordinates are in machine coordinates (MPos).
final class CuttingTestPattern extends MotionPlan with Equatable {
  const CuttingTestPattern._({
    required this.start,
    required this.cutDistance,
    required this.depthOfCut,
    required this.feedRate,
    required this.clearanceHeight,
    required this.plungeFeedRate,
    required List<Segment> segments,
  }) : _segments = segments;

  /// Starting point at the surface (in machine coordinates - MPos).
  /// The plunge begins from [clearanceHeight] above this point.
  final Point start;

  /// Distance to cut along the X axis (mm)
  final double cutDistance;

  /// Depth below [start.z] to plunge (mm, positive value)
  final double depthOfCut;

  /// Feed rate for the cutting move
  final FeedRate feedRate;

  /// Z height for safe rapid travel (MPos Z coordinate)
  final double clearanceHeight;

  /// Feed rate for the plunge move (defaults to feedRate / 2)
  final FeedRate plungeFeedRate;

  final List<Segment> _segments;

  @override
  List<Segment> get segments => _segments;

  /// Create a cutting test pattern.
  ///
  /// [start] — surface-level starting point in MPos.
  /// [cutDistance] — distance to cut along X axis (mm).
  /// [depthOfCut] — depth below start.z (mm, positive).
  /// [feedRate] — cutting feed rate.
  /// [clearanceHeight] — safe Z height for rapid travel (MPos Z).
  /// [plungeFeedRate] — optional plunge feed rate (defaults to feedRate / 2).
  factory CuttingTestPattern({
    required Point start,
    required double cutDistance,
    required double depthOfCut,
    required FeedRate feedRate,
    required double clearanceHeight,
    FeedRate? plungeFeedRate,
  }) {
    assert(cutDistance > 0, 'Cut distance must be positive');
    assert(depthOfCut > 0, 'Depth of cut must be positive');

    final effectivePlungeFeedRate =
        plungeFeedRate ?? FeedRate.mmPerMin(feedRate.mmPerMin / 2);

    final segments = _generateSegments(
      start,
      cutDistance,
      depthOfCut,
      feedRate,
      clearanceHeight,
      effectivePlungeFeedRate,
    );

    return CuttingTestPattern._(
      start: start,
      cutDistance: cutDistance,
      depthOfCut: depthOfCut,
      feedRate: feedRate,
      clearanceHeight: clearanceHeight,
      plungeFeedRate: effectivePlungeFeedRate,
      segments: segments,
    );
  }

  static List<Segment> _generateSegments(
    Point start,
    double cutDistance,
    double depthOfCut,
    FeedRate feedRate,
    double clearanceHeight,
    FeedRate plungeFeedRate,
  ) {
    final segments = <Segment>[];

    // Clearance position above start
    final clearancePoint = Point.xyz(start.x, start.y, clearanceHeight);

    // Bottom of plunge
    final plungeBottom = Point.xyz(start.x, start.y, start.z - depthOfCut);

    // End of cut at depth
    final cutEnd = Point.xyz(
      start.x + cutDistance,
      start.y,
      start.z - depthOfCut,
    );

    // Retract point above cut end
    final retractPoint = Point.xyz(
      start.x + cutDistance,
      start.y,
      clearanceHeight,
    );

    // 1. Rapid to clearance above start (if not already there)
    if (clearancePoint != start) {
      segments.add(Segment.rapid(start, clearancePoint));
    }

    // 2. Plunge to cutting depth
    segments.add(Segment.linear(clearancePoint, plungeBottom, plungeFeedRate));

    // 3. Cut along X axis
    segments.add(Segment.linear(plungeBottom, cutEnd, feedRate));

    // 4. Rapid retract to clearance
    segments.add(Segment.rapid(cutEnd, retractPoint));

    return segments;
  }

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
          break; // Not used in cutting test patterns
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
    start,
    cutDistance,
    depthOfCut,
    feedRate,
    clearanceHeight,
    plungeFeedRate,
    _segments,
  ];

  @override
  String toString() =>
      'CuttingTestPattern(cut: ${cutDistance}mm, depth: ${depthOfCut}mm, feed: $feedRate)';
}
