import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart' show BoundingBox;
import 'package:vector_math/vector_math_64.dart' as vm;

import 'program_execution_policy.dart' show RunPhase;

/// What the camera keeps in view: a region and a subject that moves, the
/// tool (§spec:framing-target). Positions and boxes are in machine
/// coordinates.
final class FramingTarget extends Equatable {
  /// Creates a target that frames [region] and follows [subject] along
  /// its [lookahead].
  const FramingTarget({this.region, this.subject, this.lookahead = const []});

  /// The box to keep in view, or null when the subject alone is framed.
  final BoundingBox? region;

  /// The tool tip's machine position, or null when no tool is followed.
  final vm.Vector3? subject;

  /// The positions the tool expects to pass through, each with its time
  /// from now, in the order it reaches them (§spec:subject-framing). Empty
  /// while no program runs, so the tool reaches only its position.
  final List<FramingWaypoint> lookahead;

  @override
  List<Object?> get props => [region, subject, lookahead];
}

/// A position the tool expects to pass through, [after] from now.
final class FramingWaypoint extends Equatable {
  const FramingWaypoint({required this.position, required this.after});

  /// Where the tool will be, in machine coordinates.
  final vm.Vector3 position;

  /// How long from now the tool will be there.
  final Duration after;

  @override
  List<Object?> get props => [position, after];
}

/// Returns the framing target the scene facts give, by the auto-framing
/// table of §spec:camera-control. A fact that has not arrived is null.
///
/// | Facts | Region | Subject |
/// |---|---|---|
/// | No machine operational, a program loaded | [jobEnvelope] | None |
/// | No machine operational, no program | [idleModelBounds] | None |
/// | Operational, no program | [workEnvelope] | [machinePosition] |
/// | Operational, a program loaded, its run not under way | [jobEnvelope] | [machinePosition] |
/// | Operational, a program's run under way | None | [machinePosition] |
///
/// The scene draws a loaded program in place of the idle model, so a
/// program loaded with no machine operational frames its job envelope. A
/// run under way with no machine position yet frames the job envelope,
/// and a target with nothing else to frame frames the world origin.
///
/// [machinePosition] counts only while [operational]. The boxes are
/// where the scene draws them: [jobEnvelope] placed by the work offset
/// and, for a program that reads its start, by the start position.
///
/// [subjectLookahead] is the program's path ahead of the execution cursor,
/// timed by its motion plan. The tool takes it only while it follows the
/// run alone.
FramingTarget framingTargetOf({
  required bool operational,
  vm.Vector3? machinePosition,
  BoundingBox? workEnvelope,
  BoundingBox? jobEnvelope,
  RunPhase runPhase = RunPhase.notRunning,
  BoundingBox? idleModelBounds,
  List<FramingWaypoint> subjectLookahead = const [],
}) {
  if (!operational) {
    return FramingTarget(
      region: jobEnvelope ?? idleModelBounds ?? _worldOrigin,
    );
  }
  final tool = machinePosition;
  if (tool != null && jobEnvelope != null && runUnderWay(runPhase)) {
    return FramingTarget(subject: tool, lookahead: subjectLookahead);
  }
  final region = jobEnvelope ?? workEnvelope;
  if (region == null && tool == null) {
    return FramingTarget(region: _worldOrigin);
  }

  return FramingTarget(region: region, subject: tool);
}

/// Returns whether a run has started and not yet ended, so the machine
/// moves through the program. A run that has ended leaves the program
/// loaded and not running.
bool runUnderWay(RunPhase phase) => switch (phase) {
  RunPhase.starting ||
  RunPhase.running ||
  RunPhase.paused ||
  RunPhase.toolChange ||
  RunPhase.aborting ||
  RunPhase.stopping ||
  RunPhase.stopUnconfirmed => true,
  RunPhase.notRunning || RunPhase.ended || RunPhase.interrupted => false,
};

/// The point box at the world origin, framed while the facts give
/// nothing else to frame.
final BoundingBox _worldOrigin = BoundingBox.fromPoint(vm.Vector3.zero());
