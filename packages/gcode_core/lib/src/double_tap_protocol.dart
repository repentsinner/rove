part of 'motion_plan.dart';

/// Axis direction for a probe move.
enum ProbeAxis {
  xPlus('X', 1),
  xMinus('X', -1),
  yPlus('Y', 1),
  yMinus('Y', -1),
  zPlus('Z', 1),
  zMinus('Z', -1);

  const ProbeAxis(this.axisLetter, this.sign);

  /// The G-code axis letter (X, Y, or Z).
  final String axisLetter;

  /// +1 for positive direction, -1 for negative.
  final int sign;
}

/// Reusable two-pass probe sequence: fast seek, retract, slow touch.
///
/// Generates G-code for a double-tap probe cycle on a single axis:
/// 1. G38.2 fast seek at [seekFeedRate] over [maxTravel]
/// 2. Incremental retract by [retractDistance] (opposite direction)
/// 3. G38.2 slow touch at [touchFeedRate] over retractDistance + margin
///
/// The controller reads the PRB result from the response. Abort + safe
/// retract on no-trip is the caller's responsibility (alarm handling).
///
/// All coordinates are relative (incremental mode). The caller must
/// ensure the machine is positioned at the probe start point.
@immutable
final class DoubleTapProtocol extends MotionPlan with Equatable {
  DoubleTapProtocol({
    required this.probeAxis,
    required this.seekFeedRate,
    required this.touchFeedRate,
    required this.retractDistance,
    required this.maxTravel,
  }) {
    if (retractDistance <= 0) {
      throw ArgumentError.value(
        retractDistance,
        'retractDistance',
        'Must be positive',
      );
    }
    if (maxTravel <= 0) {
      throw ArgumentError.value(maxTravel, 'maxTravel', 'Must be positive');
    }
    if (retractDistance >= maxTravel) {
      throw ArgumentError.value(
        retractDistance,
        'retractDistance',
        'Must be less than maxTravel ($maxTravel)',
      );
    }
  }

  /// Axis and direction to probe.
  final ProbeAxis probeAxis;

  /// Feed rate for the initial fast seek pass.
  final FeedRate seekFeedRate;

  /// Feed rate for the slow precision touch pass.
  final FeedRate touchFeedRate;

  /// Distance to retract after the seek pass (mm, positive).
  final double retractDistance;

  /// Maximum travel distance for the seek pass (mm, positive).
  final double maxTravel;

  /// Extra travel beyond retract for the touch pass (mm).
  static const double _touchMargin = 1.0;

  @override
  List<Segment> get segments {
    final origin = Point.xyz(0, 0, 0);
    final sign = probeAxis.sign;

    // Seek endpoint: travel in probe direction
    final seekEnd = _pointOnAxis(
      probeAxis.axisLetter,
      sign * maxTravel,
      origin,
    );
    // Retract endpoint: opposite direction from seek end
    final retractEnd = _pointOnAxis(
      probeAxis.axisLetter,
      -sign * retractDistance,
      seekEnd,
    );
    // Touch endpoint: back toward surface
    final touchTravel = retractDistance + _touchMargin;
    final touchEnd = _pointOnAxis(
      probeAxis.axisLetter,
      sign * touchTravel,
      retractEnd,
    );

    return [
      Segment.linear(origin, seekEnd, seekFeedRate),
      Segment.rapid(seekEnd, retractEnd),
      Segment.linear(retractEnd, touchEnd, touchFeedRate),
    ];
  }

  @override
  List<String> toGCode() {
    final axis = probeAxis.axisLetter;
    final sign = probeAxis.sign;
    final seekF = _fmt(seekFeedRate.mmPerMin);
    final touchF = _fmt(touchFeedRate.mmPerMin);
    // Seek travels full maxTravel in probe direction
    final seekTravel = _fmt(sign * maxTravel);
    // Retract goes opposite to probe direction
    final retractAmt = _fmt(-sign * retractDistance);
    // Touch re-approaches surface
    final touchTravel = _fmt(sign * (retractDistance + _touchMargin));

    // Every travel is relative to where the tool stands, so each line
    // names its distance mode, and the sequence ends absolute.
    const relative = '$millimetreUnits $relativeDistance';
    return [
      // Pass 1: fast seek
      '$relative G38.2 $axis$seekTravel F$seekF',
      // Retract
      '$relative G0 $axis$retractAmt',
      // Pass 2: slow touch
      '$relative G38.2 $axis$touchTravel F$touchF',
      absoluteDistance,
    ];
  }

  /// Create a point offset along the given axis letter from [from].
  static Point _pointOnAxis(String axisLetter, double distance, Point from) {
    return switch (axisLetter) {
      'X' => Point.xyz(from.x + distance, from.y, from.z),
      'Y' => Point.xyz(from.x, from.y + distance, from.z),
      'Z' => Point.xyz(from.x, from.y, from.z + distance),
      _ => from,
    };
  }

  static String _fmt(double v) {
    final s = v.toStringAsFixed(3);
    return s.replaceAll(RegExp(r'\.?0+$'), '');
  }

  @override
  List<Object?> get props => [
    probeAxis,
    seekFeedRate,
    touchFeedRate,
    retractDistance,
    maxTravel,
  ];

  @override
  String toString() =>
      'DoubleTapProtocol(axis: $probeAxis, seek: $seekFeedRate, '
      'touch: $touchFeedRate, retract: ${retractDistance}mm, '
      'maxTravel: ${maxTravel}mm)';
}
