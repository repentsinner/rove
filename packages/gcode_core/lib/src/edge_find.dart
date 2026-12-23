part of 'motion_plan.dart';

/// Single-axis X or Y edge probe.
///
/// Composes `ClearanceRoute` + `ProbeApproach` + `DoubleTapProtocol` +
/// `G10 L20` WCS offset write for the probed axis only. Z is not
/// written.
///
/// The offset accounts for the probe device's thickness along the
/// probed axis. Probing −X means the probe body extends in +X from
/// the contact point, so the workpiece edge offset = +thickness.
///
/// Only X and Y axes are valid. Z probing is rejected — use
/// [ZTouchOff] instead.
///
/// All positioning coordinates are in machine coordinates (MPos).
@immutable
final class EdgeFind extends MotionPlan with Equatable {
  EdgeFind({
    required this.probeTarget,
    required this.clearanceHeight,
    required this.approachFeedRate,
    required this.seekFeedRate,
    required this.touchFeedRate,
    required this.retractDistance,
    required this.maxTravel,
    required this.standoffDistance,
    required this.probeThickness,
    required this.probeAxis,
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
       doubleTap = DoubleTapProtocol(
         probeAxis: probeAxis,
         seekFeedRate: seekFeedRate,
         touchFeedRate: touchFeedRate,
         retractDistance: retractDistance,
         maxTravel: maxTravel,
       ) {
    if (probeAxis.axisLetter == 'Z') {
      throw ArgumentError.value(
        probeAxis,
        'probeAxis',
        'EdgeFind supports X or Y only. Use ZTouchOff for Z probing.',
      );
    }
  }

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

  /// Maximum travel for the seek pass (mm).
  final double maxTravel;

  /// Gap between approach end and probe target (mm).
  final double standoffDistance;

  /// Thickness of the probe body along the probed axis (mm).
  final double probeThickness;

  /// Axis and direction to probe (X or Y only).
  final ProbeAxis probeAxis;

  /// Work coordinate system to write the offset into.
  final GCodeWCS wcs;

  /// The clearance route to the probe approach start.
  final ClearanceRoute clearanceRoute;

  /// The controlled descent to standoff position.
  final ProbeApproach approach;

  /// The two-pass probe cycle.
  final DoubleTapProtocol doubleTap;

  @override
  List<Segment> get segments => [
    ...clearanceRoute.segments,
    ...approach.segments,
    ...doubleTap.segments,
  ];

  @override
  List<String> toGCode() {
    final p = wcs.index + 1;
    final axisLetter = probeAxis.axisLetter;
    // Offset = opposite sign of probe direction * thickness
    final offset = -probeAxis.sign * probeThickness;
    return [
      ...clearanceRoute.toGCode(),
      ...approach.toGCode(),
      ...doubleTap.toGCode(),
      '$millimetreUnits G10 L20 P$p $axisLetter${_fmt(offset)}',
    ];
  }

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
    probeThickness,
    probeAxis,
    wcs,
  ];

  @override
  String toString() =>
      'EdgeFind(target: $probeTarget, axis: $probeAxis, wcs: ${wcs.gCode})';
}
