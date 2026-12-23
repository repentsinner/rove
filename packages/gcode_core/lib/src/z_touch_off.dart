part of 'motion_plan.dart';

/// Single-axis Z probe establishing workpiece top.
///
/// Composes `ClearanceRoute` + `ProbeApproach` + `DoubleTapProtocol` +
/// `G10 L20` WCS Z offset write. The offset accounts for the probe
/// device's Z height ([probeHeight]): the workpiece surface is
/// `probeHeight` mm below the probe contact point.
///
/// All positioning coordinates are in machine coordinates (MPos).
/// The G10 L20 command writes to the active WCS.
@immutable
final class ZTouchOff extends MotionPlan with Equatable {
  ZTouchOff({
    required this.probeTarget,
    required this.clearanceHeight,
    required this.approachFeedRate,
    required this.seekFeedRate,
    required this.touchFeedRate,
    required this.retractDistance,
    required this.maxTravel,
    required this.standoffDistance,
    required this.probeHeight,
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
         probeAxis: ProbeAxis.zMinus,
         seekFeedRate: seekFeedRate,
         touchFeedRate: touchFeedRate,
         retractDistance: retractDistance,
         maxTravel: maxTravel,
       );

  /// Target point for the probe (MPos). The tool approaches this
  /// point from above.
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

  /// Maximum Z travel for the seek pass (mm).
  final double maxTravel;

  /// Gap between approach end and probe target (mm).
  final double standoffDistance;

  /// Height of the probe device above its reference plane (mm).
  /// The WCS Z offset is set to `-probeHeight` so the workpiece
  /// surface (below the probe) becomes Z=0.
  final double probeHeight;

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
    final commands = <String>[
      ...clearanceRoute.toGCode(),
      ...approach.toGCode(),
      ...doubleTap.toGCode(),
      _g10L20Command(),
    ];
    return commands;
  }

  /// `G10 L20 P{n} Z{-probeHeight}`
  /// P number: G54=1, G55=2, ..., G59=6.
  String _g10L20Command() {
    final p = wcs.index + 1;
    final z = _fmt(-probeHeight);
    return '$millimetreUnits G10 L20 P$p Z$z';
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
    probeHeight,
    wcs,
  ];

  @override
  String toString() =>
      'ZTouchOff(target: $probeTarget, wcs: ${wcs.gCode}, '
      'probeHeight: ${probeHeight}mm)';
}
