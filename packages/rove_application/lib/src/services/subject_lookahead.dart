import 'package:cnc_scene_description/cnc_scene_description.dart'
    show FrameSignature;
import 'package:gcode_core/gcode_core.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'timed_path_ahead.dart';

/// The camera's framing horizon: the span within which the
/// cinematographer frames a lookahead position (§spec:subject-framing).
const subjectFramingHorizon = Duration(seconds: 4);

/// The camera's orientation horizon: the span of path whose shape turns
/// the camera to face the work side on (§spec:reach-orientation). It is
/// several times the framing horizon, so a spiral or a contour pocket
/// points every way over it and holds the front view.
const subjectOrientationHorizon = Duration(seconds: 20);

/// How far ahead the tool's lookahead reaches: the orientation horizon,
/// the longer of the camera's two, so the scene supplies every position
/// either reads.
const subjectLookaheadSpan = subjectOrientationHorizon;

/// The step in which the time spent in the active move counts. The
/// lookahead holds while the tool stays within one step, so a status
/// report that moves the tool a little along the move derives nothing
/// (§spec:frame-budget).
const subjectLookaheadQuantum = Duration(milliseconds: 250);

/// Returns how many whole [subjectLookaheadQuantum]s the tool has spent in
/// the active move of [timedPath], [fraction] of the way through it, at
/// the live overrides the path was timed at.
int moveElapsedQuanta({
  required TimedPathAhead timedPath,
  required double fraction,
}) {
  final elapsed =
      timedPath.activeDuration.inMicroseconds * fraction.clamp(0.0, 1.0);

  return elapsed ~/ subjectLookaheadQuantum.inMicroseconds;
}

/// Returns the tool's lookahead: the moves of [timedPath], each at its end
/// in machine coordinates and timed from now, up to [span] ahead
/// (§spec:subject-framing). [path] is the parse [timedPath] was timed
/// from.
///
/// Now is [elapsedQuanta] quanta into the active move, as
/// [moveElapsedQuanta] counts them. The active move's end is always in
/// the lookahead, due no later than [span], so a move longer than the
/// span still frames the ground it covers.
///
/// A move's end is placed as the toolpath places it: an axis in work
/// coordinates by [workOffset], a start-relative one by [startPosition].
/// A move that ends at an unknown position is left out. Empty without a
/// timed path.
List<FramingWaypoint> subjectLookaheadOf({
  required GCodePath path,
  required TimedPathAhead? timedPath,
  required vm.Vector3 workOffset,
  required vm.Vector3 startPosition,
  Duration span = subjectLookaheadSpan,
  int elapsedQuanta = 0,
}) {
  if (timedPath == null) return const [];
  final commands = path.motionCommands;
  final now = subjectLookaheadQuantum * elapsedQuanta;
  final lookahead = <FramingWaypoint>[];
  for (var k = 0; k < timedPath.length; k++) {
    var after = timedPath.endAfterActiveStart(k) - now;
    if (k == 0) {
      after = after < Duration.zero
          ? Duration.zero
          : (after > span ? span : after);
    } else if (after > span) {
      break;
    }
    final command = commands[timedPath.motionIndexAt(k)];
    final signature = FrameSignature.of(command);
    if (!signature.isKnown) continue;
    lookahead.add(
      FramingWaypoint(
        position:
            command.position +
            signature.translation(workOffset: workOffset, start: startPosition),
        after: after,
      ),
    );
  }

  return lookahead;
}
