part of 'motion_plan.dart';

/// First-time calibration routine: operator loads a reference tool,
/// probes the tool setter, and the result becomes the reference length.
///
/// All subsequent [ToolLengthMeasure] routines compute offsets relative
/// to this stored value. The calibration does NOT emit `G43.1` or `G10`
/// — it only probes. The executor reads the PRB result and stores it
/// as the reference length.
///
/// The routine sequence:
/// 1. [ProbeApproach] descent to standoff above TLO position.
/// 2. [DoubleTapProtocol] Z-minus probe for precise contact.
///
/// All coordinates are in machine coordinates (MPos).
@immutable
final class ToolSetterCalibrate extends MotionPlan with Equatable {
  ToolSetterCalibrate({
    required this.tloPosition,
    required this.clearanceHeight,
    required this.standoffDistance,
    required this.seekFeedRate,
    required this.touchFeedRate,
    required this.approachFeedRate,
    required this.maxTravel,
    required this.retractDistance,
  }) {
    if (standoffDistance <= 0) {
      throw ArgumentError.value(
        standoffDistance,
        'standoffDistance',
        'Must be positive',
      );
    }
  }

  /// Machine-coordinate position of the TLO probe device.
  final Point tloPosition;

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

  /// The approach phase of this routine.
  ProbeApproach get approach => ProbeApproach(
    probeTarget: tloPosition,
    standoffDistance: standoffDistance,
    approachFeedRate: approachFeedRate,
    clearanceHeight: clearanceHeight,
  );

  /// The double-tap probe phase (Z-minus).
  DoubleTapProtocol get doubleTap => DoubleTapProtocol(
    probeAxis: ProbeAxis.zMinus,
    seekFeedRate: seekFeedRate,
    touchFeedRate: touchFeedRate,
    retractDistance: retractDistance,
    maxTravel: maxTravel,
  );

  @override
  List<Segment> get segments => [...approach.segments, ...doubleTap.segments];

  @override
  List<String> toGCode() {
    // Calibration only probes — no offset commands emitted.
    // The executor reads the PRB result and stores it as reference length.
    return [...approach.toGCode(), ...doubleTap.toGCode()];
  }

  @override
  List<Object?> get props => [
    tloPosition,
    clearanceHeight,
    standoffDistance,
    seekFeedRate,
    touchFeedRate,
    approachFeedRate,
    maxTravel,
    retractDistance,
  ];

  @override
  String toString() => 'ToolSetterCalibrate(tlo: $tloPosition)';
}
