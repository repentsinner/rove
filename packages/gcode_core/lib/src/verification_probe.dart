part of 'motion_plan.dart';

/// Diagnostic re-probe that checks a previously established offset
/// without writing any new offset. Reports the measured error.
///
/// The routine probes at [probeTarget] along [probeAxis] and compares
/// the result against [expectedValue]. The tolerance defines the
/// acceptable deviation. The executor reads the PRB result and computes
/// `error = measured - expectedValue`. No `G10` or `G43.1` is emitted.
///
/// Useful for verifying WCS Z zero, TLO accuracy, or edge positions
/// after initial setup. The spec calls this out as supporting the
/// accuracy diagnostics workflow (§spec:probing-tool-length).
///
/// All coordinates are in machine coordinates (MPos).
@immutable
final class VerificationProbe extends MotionPlan with Equatable {
  VerificationProbe({
    required this.probeTarget,
    required this.probeAxis,
    required this.expectedValue,
    required this.tolerance,
    required this.clearanceHeight,
    required this.standoffDistance,
    required this.seekFeedRate,
    required this.touchFeedRate,
    required this.approachFeedRate,
    required this.maxTravel,
    required this.retractDistance,
  }) {
    if (tolerance <= 0) {
      throw ArgumentError.value(tolerance, 'tolerance', 'Must be positive');
    }
    if (standoffDistance <= 0) {
      throw ArgumentError.value(
        standoffDistance,
        'standoffDistance',
        'Must be positive',
      );
    }
  }

  /// The point to probe (MPos).
  final Point probeTarget;

  /// Axis and direction to probe.
  final ProbeAxis probeAxis;

  /// Expected measurement result (axis coordinate).
  final double expectedValue;

  /// Acceptable deviation from [expectedValue] (mm, positive).
  final double tolerance;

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
    probeTarget: probeTarget,
    standoffDistance: standoffDistance,
    approachFeedRate: approachFeedRate,
    clearanceHeight: clearanceHeight,
  );

  /// The double-tap probe phase.
  DoubleTapProtocol get doubleTap => DoubleTapProtocol(
    probeAxis: probeAxis,
    seekFeedRate: seekFeedRate,
    touchFeedRate: touchFeedRate,
    retractDistance: retractDistance,
    maxTravel: maxTravel,
  );

  @override
  List<Segment> get segments => [...approach.segments, ...doubleTap.segments];

  @override
  List<String> toGCode() {
    // Verification only probes — no offset commands emitted.
    // The executor reads the PRB result and compares against expectedValue.
    return [...approach.toGCode(), ...doubleTap.toGCode()];
  }

  @override
  List<Object?> get props => [
    probeTarget,
    probeAxis,
    expectedValue,
    tolerance,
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
      'VerificationProbe(target: $probeTarget, axis: $probeAxis, '
      'expected: $expectedValue, tolerance: ${tolerance}mm)';
}
