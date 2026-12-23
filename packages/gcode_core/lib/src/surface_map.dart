part of 'motion_plan.dart';

/// Grid probing over a defined XY area, building a height map.
///
/// Probes [xCount] x [yCount] points in a serpentine travel path
/// starting from [origin]. Even rows traverse left-to-right; odd rows
/// traverse right-to-left (minimizing travel distance).
///
/// Each probe point gets a [ProbeApproach] + [DoubleTapProtocol]
/// sequence. No offsets are written — the executor collects PRB
/// results into a 2D height map for real-time Z correction during
/// streaming (auto-leveling).
///
/// All coordinates are in machine coordinates (MPos).
@immutable
final class SurfaceMap extends MotionPlan with Equatable {
  SurfaceMap({
    required this.origin,
    required this.xLength,
    required this.yLength,
    required this.xCount,
    required this.yCount,
    required this.clearanceHeight,
    required this.standoffDistance,
    required this.seekFeedRate,
    required this.touchFeedRate,
    required this.approachFeedRate,
    required this.maxTravel,
    required this.retractDistance,
  }) {
    if (xCount < 2) {
      throw ArgumentError.value(xCount, 'xCount', 'Must be at least 2');
    }
    if (yCount < 2) {
      throw ArgumentError.value(yCount, 'yCount', 'Must be at least 2');
    }
    if (xLength <= 0) {
      throw ArgumentError.value(xLength, 'xLength', 'Must be positive');
    }
    if (yLength <= 0) {
      throw ArgumentError.value(yLength, 'yLength', 'Must be positive');
    }
    if (standoffDistance <= 0) {
      throw ArgumentError.value(
        standoffDistance,
        'standoffDistance',
        'Must be positive',
      );
    }
  }

  /// Bottom-left corner of the probe area (MPos).
  final Point origin;

  /// Width of the probe area in X (mm, positive).
  final double xLength;

  /// Height of the probe area in Y (mm, positive).
  final double yLength;

  /// Number of probe points along X.
  final int xCount;

  /// Number of probe points along Y.
  final int yCount;

  /// Z height for safe rapid travel (MPos Z coordinate).
  final double clearanceHeight;

  /// Distance above probe target to stop before probing (mm).
  final double standoffDistance;

  /// Feed rate for the initial fast seek pass.
  final FeedRate seekFeedRate;

  /// Feed rate for the slow precision touch pass.
  final FeedRate touchFeedRate;

  /// Feed rate for the approach descent.
  final FeedRate approachFeedRate;

  /// Maximum travel distance for the seek pass (mm).
  final double maxTravel;

  /// Distance to retract between seek and touch (mm).
  final double retractDistance;

  /// X spacing between adjacent probe points.
  double get xSpacing => xLength / (xCount - 1);

  /// Y spacing between adjacent probe points.
  double get ySpacing => yLength / (yCount - 1);

  /// Ordered probe points in serpentine travel order.
  ///
  /// Even rows (0, 2, 4...) traverse left-to-right.
  /// Odd rows (1, 3, 5...) traverse right-to-left.
  List<Point> get probePoints {
    final points = <Point>[];

    for (int row = 0; row < yCount; row++) {
      final y = origin.y + row * ySpacing;

      if (row.isEven) {
        // Left to right
        for (int col = 0; col < xCount; col++) {
          points.add(Point.xyz(origin.x + col * xSpacing, y, origin.z));
        }
      } else {
        // Right to left (serpentine)
        for (int col = xCount - 1; col >= 0; col--) {
          points.add(Point.xyz(origin.x + col * xSpacing, y, origin.z));
        }
      }
    }

    return points;
  }

  /// Create a [ProbeApproach] for a given probe point.
  ProbeApproach _approachFor(Point target) => ProbeApproach(
    probeTarget: target,
    standoffDistance: standoffDistance,
    approachFeedRate: approachFeedRate,
    clearanceHeight: clearanceHeight,
  );

  /// Create the [DoubleTapProtocol] used at each probe point.
  DoubleTapProtocol get _doubleTap => DoubleTapProtocol(
    probeAxis: ProbeAxis.zMinus,
    seekFeedRate: seekFeedRate,
    touchFeedRate: touchFeedRate,
    retractDistance: retractDistance,
    maxTravel: maxTravel,
  );

  @override
  List<Segment> get segments {
    final allSegments = <Segment>[];

    for (final point in probePoints) {
      allSegments.addAll(_approachFor(point).segments);
      allSegments.addAll(_doubleTap.segments);
    }

    return allSegments;
  }

  @override
  List<String> toGCode() {
    final commands = <String>[];

    for (final point in probePoints) {
      commands.addAll(_approachFor(point).toGCode());
      commands.addAll(_doubleTap.toGCode());
    }

    return commands;
  }

  static String _fmt(double v) {
    final s = v.toStringAsFixed(3);
    return s.replaceAll(RegExp(r'\.?0+$'), '');
  }

  @override
  List<Object?> get props => [
    origin,
    xLength,
    yLength,
    xCount,
    yCount,
    clearanceHeight,
    standoffDistance,
    seekFeedRate,
    touchFeedRate,
    approachFeedRate,
    maxTravel,
    retractDistance,
  ];

  @override
  String toString() =>
      'SurfaceMap(${xCount}x$yCount over ${_fmt(xLength)}x${_fmt(yLength)}mm '
      'from $origin)';
}
