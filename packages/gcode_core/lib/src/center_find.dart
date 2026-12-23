part of 'motion_plan.dart';

/// Target feature type for center finding.
enum CenterFindTarget {
  /// Internal bore — probe inward from the bore wall.
  bore,

  /// External boss — probe inward from outside the boss.
  boss,

  /// Web (slot) — probe opposing sides along a single axis.
  web,
}

/// Result of circle fitting from probe contact points.
@immutable
class CircleFitResult extends Equatable {
  const CircleFitResult({required this.center, required this.radius});

  /// Fitted circle center (XY plane).
  final Point center;

  /// Fitted circle radius.
  final double radius;

  @override
  List<Object?> get props => [center, radius];
}

/// Multi-point probe routine to locate the center of a bore, boss, or web.
///
/// For bore/boss targets, probes at [probeCount] equidistant angular
/// positions around the nominal center, then fits a circle to the
/// contact points. For web targets, probes two opposing sides along
/// [webAxis] and returns the midpoint.
///
/// Each probe point uses [DoubleTapProtocol] for two-pass accuracy.
///
/// All coordinates are in machine coordinates (MPos).
@immutable
final class CenterFind extends MotionPlan with Equatable {
  CenterFind({
    required this.target,
    required this.nominalCenter,
    required this.nominalDiameter,
    required this.probeCount,
    required this.probeDepthZ,
    required this.clearanceZ,
    required this.seekFeedRate,
    required this.touchFeedRate,
    required this.retractDistance,
    required this.maxTravel,
    this.webAxis,
  }) {
    if (nominalDiameter <= 0) {
      throw ArgumentError.value(
        nominalDiameter,
        'nominalDiameter',
        'Must be positive',
      );
    }
    if (target == CenterFindTarget.web) {
      if (webAxis == null) {
        throw ArgumentError.value(
          webAxis,
          'webAxis',
          'Required for web target',
        );
      }
      if (probeCount != 2) {
        throw ArgumentError.value(
          probeCount,
          'probeCount',
          'Web target requires exactly 2 probe points',
        );
      }
    } else {
      if (probeCount < 3) {
        throw ArgumentError.value(
          probeCount,
          'probeCount',
          'Bore/boss targets require at least 3 probe points',
        );
      }
    }
  }

  /// Feature type being probed.
  final CenterFindTarget target;

  /// Approximate center of the feature (MPos).
  final Point nominalCenter;

  /// Approximate diameter of the feature (mm).
  final double nominalDiameter;

  /// Number of probe points around the feature.
  final int probeCount;

  /// Z depth at which to probe (MPos Z coordinate).
  final double probeDepthZ;

  /// Safe Z for rapid positioning between probe points (MPos Z).
  final double clearanceZ;

  /// Feed rate for the fast seek pass.
  final FeedRate seekFeedRate;

  /// Feed rate for the slow precision pass.
  final FeedRate touchFeedRate;

  /// Retract distance between fast and slow passes (mm).
  final double retractDistance;

  /// Maximum probe travel distance (mm).
  final double maxTravel;

  /// Axis for web center finding (X or Y). Required for web target.
  final Axis? webAxis;

  /// Nominal radius for convenience.
  double get _nominalRadius => nominalDiameter / 2;

  /// Compute the XY positions where each probe starts.
  ///
  /// For bore: positions are on the bore wall (at nominal radius).
  /// For boss: positions are outside the boss (at radius + maxTravel).
  /// For web: two positions on opposite sides along [webAxis].
  List<Point> get probeStartPositions {
    if (target == CenterFindTarget.web) {
      return _webStartPositions();
    }
    return _circularStartPositions();
  }

  /// Compute the XY probe direction vectors (unit vectors).
  ///
  /// For bore: inward (toward center from wall).
  /// For boss: inward (toward center from outside).
  /// For web: inward (toward center from each side).
  List<Point> get probeDirections {
    if (target == CenterFindTarget.web) {
      return _webDirections();
    }
    return _circularDirections();
  }

  List<Point> _circularStartPositions() {
    final positions = <Point>[];
    final startRadius = target == CenterFindTarget.bore
        ? _nominalRadius
        : _nominalRadius + maxTravel;

    for (int i = 0; i < probeCount; i++) {
      final angle = 2 * math.pi * i / probeCount;
      positions.add(
        Point.xyz(
          nominalCenter.x + startRadius * math.cos(angle),
          nominalCenter.y + startRadius * math.sin(angle),
          probeDepthZ,
        ),
      );
    }
    return positions;
  }

  List<Point> _circularDirections() {
    final directions = <Point>[];
    for (int i = 0; i < probeCount; i++) {
      final angle = 2 * math.pi * i / probeCount;
      // Direction toward center from the start position
      directions.add(Point.xyz(-math.cos(angle), -math.sin(angle), 0));
    }
    return directions;
  }

  List<Point> _webStartPositions() {
    final offset = _nominalRadius + maxTravel;
    if (webAxis == Axis.x) {
      return [
        Point.xyz(nominalCenter.x + offset, nominalCenter.y, probeDepthZ),
        Point.xyz(nominalCenter.x - offset, nominalCenter.y, probeDepthZ),
      ];
    } else {
      return [
        Point.xyz(nominalCenter.x, nominalCenter.y + offset, probeDepthZ),
        Point.xyz(nominalCenter.x, nominalCenter.y - offset, probeDepthZ),
      ];
    }
  }

  List<Point> _webDirections() {
    if (webAxis == Axis.x) {
      return [
        Point.xyz(-1, 0, 0), // +X side probes toward -X (center)
        Point.xyz(1, 0, 0), // -X side probes toward +X (center)
      ];
    } else {
      return [
        Point.xyz(0, -1, 0), // +Y side probes toward -Y (center)
        Point.xyz(0, 1, 0), // -Y side probes toward +Y (center)
      ];
    }
  }

  @override
  List<Segment> get segments {
    final result = <Segment>[];
    final startPositions = probeStartPositions;

    for (int i = 0; i < startPositions.length; i++) {
      final probeXY = startPositions[i];

      // Rapid to clearance Z above probe XY position
      final clearancePoint = Point.xyz(probeXY.x, probeXY.y, clearanceZ);
      if (result.isNotEmpty) {
        result.add(Segment.rapid(result.last.end, clearancePoint));
      } else {
        result.add(
          Segment.rapid(
            Point.xyz(nominalCenter.x, nominalCenter.y, clearanceZ),
            clearancePoint,
          ),
        );
      }

      // Descend to probe depth
      result.add(Segment.linear(clearancePoint, probeXY, seekFeedRate));

      // Double-tap probe sequence (3 segments: seek, retract, touch)
      final probeAxis = _probeAxisForPoint(i);
      final doubleTap = DoubleTapProtocol(
        probeAxis: probeAxis,
        seekFeedRate: seekFeedRate,
        touchFeedRate: touchFeedRate,
        retractDistance: retractDistance,
        maxTravel: maxTravel,
      );
      result.addAll(doubleTap.segments.map((s) => _offsetSegment(s, probeXY)));
    }

    // Retract to clearance after last probe
    if (result.isNotEmpty) {
      final lastEnd = result.last.end;
      result.add(
        Segment.rapid(lastEnd, Point.xyz(lastEnd.x, lastEnd.y, clearanceZ)),
      );
    }

    return result;
  }

  ProbeAxis _probeAxisForPoint(int index) {
    if (target == CenterFindTarget.web) {
      if (webAxis == Axis.x) {
        return index == 0 ? ProbeAxis.xMinus : ProbeAxis.xPlus;
      } else {
        return index == 0 ? ProbeAxis.yMinus : ProbeAxis.yPlus;
      }
    }

    // For bore/boss, compute the angular position and pick the closest axis
    final angle = 2 * math.pi * index / probeCount;
    final dx = -math.cos(angle); // Direction toward center
    final dy = -math.sin(angle);

    if (dx.abs() >= dy.abs()) {
      return dx > 0 ? ProbeAxis.xPlus : ProbeAxis.xMinus;
    } else {
      return dy > 0 ? ProbeAxis.yPlus : ProbeAxis.yMinus;
    }
  }

  /// Offset incremental DoubleTap segments to absolute positions.
  Segment _offsetSegment(Segment s, Point origin) {
    final newStart = Point.xyz(
      origin.x + s.start.x,
      origin.y + s.start.y,
      origin.z + s.start.z,
    );
    final newEnd = Point.xyz(
      origin.x + s.end.x,
      origin.y + s.end.y,
      origin.z + s.end.z,
    );

    return switch (s) {
      RapidSegment() => Segment.rapid(newStart, newEnd),
      LinearSegment(:final feedRate) => Segment.linear(
        newStart,
        newEnd,
        feedRate,
      ),
      ArcSegment() => s, // Not used in probe
      Parametric3DArcSegment() => s, // Not used in probe
    };
  }

  @override
  List<String> toGCode() {
    final commands = <String>[];
    final startPositions = probeStartPositions;

    for (int i = 0; i < startPositions.length; i++) {
      final probeXY = startPositions[i];

      // Rapid to clearance above probe position
      commands.add(
        '$millimetreUnits G53 G0 X${_fmt(probeXY.x)} Y${_fmt(probeXY.y)} Z${_fmt(clearanceZ)}',
      );

      // Descend to probe depth
      commands.add(
        '$millimetreUnits G53 G1 Z${_fmt(probeDepthZ)} F${_fmt(seekFeedRate.mmPerMin)}',
      );

      // Double-tap probe
      final probeAxis = _probeAxisForPoint(i);
      final doubleTap = DoubleTapProtocol(
        probeAxis: probeAxis,
        seekFeedRate: seekFeedRate,
        touchFeedRate: touchFeedRate,
        retractDistance: retractDistance,
        maxTravel: maxTravel,
      );
      commands.addAll(doubleTap.toGCode());

      // Retract to clearance after each probe
      commands.add('$millimetreUnits G53 G0 Z${_fmt(clearanceZ)}');
    }

    return commands;
  }

  /// Fit a circle to 3 or more XY contact points.
  ///
  /// Uses the algebraic circle fit (solving the linear system from the
  /// general circle equation x^2 + y^2 + Dx + Ey + F = 0).
  ///
  /// Returns null if the points are collinear or fewer than 3.
  static CircleFitResult? fitCircle(List<Point> points) {
    if (points.length < 3) return null;

    // Use least-squares for 3+ points:
    // Minimize |Ax - b|^2 where A = [x_i, y_i, 1], x = [D, E, F],
    // b_i = -(x_i^2 + y_i^2)
    final n = points.length;
    // Build A^T A and A^T b (3x3 and 3x1)
    double sumX = 0, sumY = 0, sumXX = 0, sumYY = 0, sumXY = 0;
    double sumXR = 0, sumYR = 0, sumR = 0;

    for (final p in points) {
      final r = -(p.x * p.x + p.y * p.y);
      sumX += p.x;
      sumY += p.y;
      sumXX += p.x * p.x;
      sumYY += p.y * p.y;
      sumXY += p.x * p.y;
      sumXR += p.x * r;
      sumYR += p.y * r;
      sumR += r;
    }

    // Solve [sumXX sumXY sumX] [D]   [sumXR]
    //       [sumXY sumYY sumY] [E] = [sumYR]
    //       [sumX  sumY  n   ] [F]   [sumR ]
    final det =
        sumXX * (sumYY * n - sumY * sumY) -
        sumXY * (sumXY * n - sumY * sumX) +
        sumX * (sumXY * sumY - sumYY * sumX);

    if (det.abs() < 1e-10) return null; // Collinear or degenerate

    final d =
        ((sumXR * (sumYY * n - sumY * sumY)) -
            (sumXY * (sumYR * n - sumY * sumR)) +
            (sumX * (sumYR * sumY - sumYY * sumR))) /
        det;
    final e =
        ((sumXX * (sumYR * n - sumY * sumR)) -
            (sumXR * (sumXY * n - sumY * sumX)) +
            (sumX * (sumXY * sumR - sumYR * sumX))) /
        det;

    final cx = -d / 2;
    final cy = -e / 2;
    // Compute radius as average distance from center to points
    double sumDist = 0;
    for (final p in points) {
      final dx = p.x - cx;
      final dy = p.y - cy;
      sumDist += math.sqrt(dx * dx + dy * dy);
    }
    final radius = sumDist / n;

    return CircleFitResult(center: Point.xyz(cx, cy, 0), radius: radius);
  }

  /// Compute midpoint of two XY points (for web center finding).
  static Point fitMidpoint(Point p1, Point p2) {
    return Point.xyz((p1.x + p2.x) / 2, (p1.y + p2.y) / 2, 0);
  }

  static String _fmt(double v) {
    final s = v.toStringAsFixed(3);
    return s.replaceAll(RegExp(r'\.?0+$'), '');
  }

  @override
  List<Object?> get props => [
    target,
    nominalCenter,
    nominalDiameter,
    probeCount,
    probeDepthZ,
    clearanceZ,
    seekFeedRate,
    touchFeedRate,
    retractDistance,
    maxTravel,
    webAxis,
  ];

  @override
  String toString() =>
      'CenterFind(target: $target, center: $nominalCenter, '
      'diameter: ${nominalDiameter}mm, points: $probeCount)';
}
