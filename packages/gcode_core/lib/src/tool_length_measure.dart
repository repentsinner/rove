part of 'motion_plan.dart';

/// Z probe at a TLO named destination that calculates tool length offset
/// relative to a stored reference length and applies it via `G43.1`.
///
/// The routine sequence:
/// 1. [ProbeApproach] descent to standoff above TLO position.
/// 2. [DoubleTapProtocol] Z-minus probe for precise contact.
/// 3. `G43.1` application of the calculated offset.
///
/// The offset is computed as: `measured_length - referenceLength`.
/// The controller reads the PRB result; the sender computes the offset
/// and emits `G43.1 Z<offset>`. The actual PRB value is runtime data —
/// this plan emits a placeholder that the executor fills.
///
/// All coordinates are in machine coordinates (MPos).
@immutable
final class ToolLengthMeasure extends MotionPlan with Equatable {
  ToolLengthMeasure({
    required this.tloPosition,
    required this.referenceLength,
    required this.clearanceHeight,
    required this.standoffDistance,
    required this.seekFeedRate,
    required this.touchFeedRate,
    required this.approachFeedRate,
    required this.maxTravel,
    required this.retractDistance,
  }) {
    if (referenceLength <= 0) {
      throw ArgumentError.value(
        referenceLength,
        'referenceLength',
        'Must be positive',
      );
    }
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

  /// Reference tool length from calibration (mm, positive).
  final double referenceLength;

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
    return [
      ...approach.toGCode(),
      ...doubleTap.toGCode(),
      // Placeholder: executor replaces with computed offset from PRB result.
      // offset = measured_z - tloPosition.z - referenceLength
      '$millimetreUnits G43.1 Z0',
    ];
  }

  static String _fmt(double v) {
    final s = v.toStringAsFixed(3);
    return s.replaceAll(RegExp(r'\.?0+$'), '');
  }

  @override
  List<Object?> get props => [
    tloPosition,
    referenceLength,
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
      'ToolLengthMeasure(tlo: $tloPosition, ref: ${_fmt(referenceLength)}mm)';
}
