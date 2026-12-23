part of 'motion_plan.dart';

/// Workpiece corner orientation for [CornerFind] probing.
///
/// "Front" is the operator side of the machine (−Y in standard CNC
/// convention). The probe direction for each axis is derived from
/// the selected corner.
enum CornerOrientation {
  /// Front-left corner: probe −X, −Y.
  frontLeft(ProbeAxis.xMinus, ProbeAxis.yMinus),

  /// Front-right corner: probe +X, −Y.
  frontRight(ProbeAxis.xPlus, ProbeAxis.yMinus),

  /// Back-left corner: probe −X, +Y.
  backLeft(ProbeAxis.xMinus, ProbeAxis.yPlus),

  /// Back-right corner: probe +X, +Y.
  backRight(ProbeAxis.xPlus, ProbeAxis.yPlus);

  const CornerOrientation(this.probeXAxis, this.probeYAxis);

  /// Probe axis and direction for X.
  final ProbeAxis probeXAxis;

  /// Probe axis and direction for Y.
  final ProbeAxis probeYAxis;
}

/// Three-axis corner probe (Z, then X, then Y).
///
/// Composes `ClearanceRoute` + `ProbeApproach` + three `DoubleTapProtocol`
/// cycles + three `G10 L20` WCS offset writes. The probe sequence:
///
/// 1. Z touch: establishes workpiece top.
/// 2. X touch: finds the X edge of the corner.
/// 3. Y touch: finds the Y edge of the corner.
///
/// Probe directions for X and Y are derived from [corner]. Z always
/// probes downward (−Z).
///
/// Thickness offsets: the WCS offset accounts for the probe device's
/// physical dimensions. Z offset = −[probeHeight], X offset =
/// ±[xThickness], Y offset = ±[yThickness]. The sign matches the
/// probe direction (probing into the workpiece means the probe body
/// is outside it, so the offset moves the origin inward).
///
/// All positioning coordinates are in machine coordinates (MPos).
@immutable
final class CornerFind extends MotionPlan with Equatable {
  CornerFind({
    required this.probeTarget,
    required this.clearanceHeight,
    required this.approachFeedRate,
    required this.seekFeedRate,
    required this.touchFeedRate,
    required this.retractDistance,
    required this.maxTravel,
    required this.standoffDistance,
    required this.probeHeight,
    required this.xThickness,
    required this.yThickness,
    required this.corner,
    required this.wcs,
  }) : clearanceRoute = ClearanceRoute.between(
         probeTarget,
         Point.xyz(probeTarget.x, probeTarget.y, clearanceHeight),
       ),
       approach = ProbeApproach(
         probeTarget: probeTarget,
         standoffDistance: standoffDistance,
         approachFeedRate: approachFeedRate,
         clearanceHeight: clearanceHeight,
       ),
       zDoubleTap = DoubleTapProtocol(
         probeAxis: ProbeAxis.zMinus,
         seekFeedRate: seekFeedRate,
         touchFeedRate: touchFeedRate,
         retractDistance: retractDistance,
         maxTravel: maxTravel,
       ),
       xDoubleTap = DoubleTapProtocol(
         probeAxis: corner.probeXAxis,
         seekFeedRate: seekFeedRate,
         touchFeedRate: touchFeedRate,
         retractDistance: retractDistance,
         maxTravel: maxTravel,
       ),
       yDoubleTap = DoubleTapProtocol(
         probeAxis: corner.probeYAxis,
         seekFeedRate: seekFeedRate,
         touchFeedRate: touchFeedRate,
         retractDistance: retractDistance,
         maxTravel: maxTravel,
       );

  /// Target point for the probe (MPos).
  final Point probeTarget;

  /// Safe Z for rapid travel (MPos Z coordinate).
  final double clearanceHeight;

  /// Feed rate for the controlled descent to standoff.
  final FeedRate approachFeedRate;

  /// Feed rate for the fast seek pass.
  final FeedRate seekFeedRate;

  /// Feed rate for the slow precision touch pass.
  final FeedRate touchFeedRate;

  /// Retract distance between seek and touch passes (mm).
  final double retractDistance;

  /// Maximum travel for each seek pass (mm).
  final double maxTravel;

  /// Gap between approach end and probe target (mm).
  final double standoffDistance;

  /// Height of the probe device above its reference plane (mm).
  final double probeHeight;

  /// Probe body width in X (mm).
  final double xThickness;

  /// Probe body width in Y (mm).
  final double yThickness;

  /// Which corner of the workpiece the probe sits on.
  final CornerOrientation corner;

  /// Work coordinate system to write offsets into.
  final GCodeWCS wcs;

  /// The clearance route to the probe approach start.
  final ClearanceRoute clearanceRoute;

  /// The controlled descent to standoff position.
  final ProbeApproach approach;

  /// Z-axis double-tap (always −Z).
  final DoubleTapProtocol zDoubleTap;

  /// X-axis double-tap (direction from [corner]).
  final DoubleTapProtocol xDoubleTap;

  /// Y-axis double-tap (direction from [corner]).
  final DoubleTapProtocol yDoubleTap;

  @override
  List<Segment> get segments => [
    ...clearanceRoute.segments,
    ...approach.segments,
    ...zDoubleTap.segments,
    ...xDoubleTap.segments,
    ...yDoubleTap.segments,
  ];

  @override
  List<String> toGCode() {
    final p = wcs.index + 1;
    return [
      ...clearanceRoute.toGCode(),
      ...approach.toGCode(),
      // Z probe + offset write
      ...zDoubleTap.toGCode(),
      '$millimetreUnits G10 L20 P$p Z${_fmt(-probeHeight)}',
      // X probe + offset write
      ...xDoubleTap.toGCode(),
      '$millimetreUnits G10 L20 P$p X${_fmt(_xOffset())}',
      // Y probe + offset write
      ...yDoubleTap.toGCode(),
      '$millimetreUnits G10 L20 P$p Y${_fmt(_yOffset())}',
    ];
  }

  /// X offset: the probe body sits outside the workpiece edge.
  /// Probing −X (leftward into workpiece) means the probe body is to
  /// the right, so the workpiece edge is at contact + xThickness
  /// (positive offset). Probing +X means offset is negative.
  double _xOffset() => -corner.probeXAxis.sign * xThickness.toDouble();

  /// Y offset: same logic as X.
  double _yOffset() => -corner.probeYAxis.sign * yThickness.toDouble();

  static String _fmt(double v) {
    final s = v.toStringAsFixed(3);
    return s.replaceAll(RegExp(r'\.?0+$'), '');
  }

  @override
  List<Object?> get props => [
    probeTarget,
    clearanceHeight,
    approachFeedRate,
    seekFeedRate,
    touchFeedRate,
    retractDistance,
    maxTravel,
    standoffDistance,
    probeHeight,
    xThickness,
    yThickness,
    corner,
    wcs,
  ];

  @override
  String toString() =>
      'CornerFind(target: $probeTarget, corner: $corner, wcs: ${wcs.gCode})';
}
