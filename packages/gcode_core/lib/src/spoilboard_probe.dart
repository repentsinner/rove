part of 'motion_plan.dart';

/// Z probe establishing spoilboard surface height.
///
/// Identical motion sequence to [ZTouchOff] but does NOT write a WCS
/// offset. The measured Z position is recorded as `Z_spoil` in the
/// machine profile (caller's responsibility). Consumed by through-cut
/// depth correction (§spec:through-cut-depth-correction).
///
/// All positioning coordinates are in machine coordinates (MPos).
@immutable
final class SpoilboardProbe extends MotionPlan with Equatable {
  SpoilboardProbe({
    required this.probeTarget,
    required this.clearanceHeight,
    required this.approachFeedRate,
    required this.seekFeedRate,
    required this.touchFeedRate,
    required this.retractDistance,
    required this.maxTravel,
    required this.standoffDistance,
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

  /// Maximum Z travel for the seek pass (mm).
  final double maxTravel;

  /// Gap between approach end and probe target (mm).
  final double standoffDistance;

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
    return [
      ...clearanceRoute.toGCode(),
      ...approach.toGCode(),
      ...doubleTap.toGCode(),
      '; Z_spoil = PRB:Z (caller records measured value)',
    ];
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
  ];

  @override
  String toString() => 'SpoilboardProbe(target: $probeTarget)';
}
