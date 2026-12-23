import 'package:gcode_core/gcode_core.dart';
import 'package:rove_domain/rove_domain.dart';

/// An override that leaves a move at its programmed rate, in percent.
const fullOverridePercent = 100;

/// The program's path ahead of the execution cursor, timed by its motion
/// plan at the live overrides (§spec:machine-aware-toolpath-visualization,
/// §spec:subject-framing).
///
/// It holds the active move and the moves after it, each with its end time
/// measured from the start of the active move. The time from now of a
/// move's end is that time less the part of the active move already run,
/// so the path itself does not change as the tool moves along the active
/// move, and each reader takes the part of the active move run at the
/// resolution it needs and cuts the path at its own horizon.
final class TimedPathAhead {
  const TimedPathAhead._(this.activeIndex, this._ends);

  /// The motion command index of the active move.
  final int activeIndex;

  /// The end time of each move from the start of the active move, the
  /// active move's first.
  final List<Duration> _ends;

  /// How many moves the path holds, the active move among them.
  int get length => _ends.length;

  /// Returns the motion command index of the path's move at [position].
  int motionIndexAt(int position) => activeIndex + position;

  /// Returns the end time, from the start of the active move, of the
  /// path's move at [position].
  Duration endAfterActiveStart(int position) => _ends[position];

  /// How long the active move takes at the live overrides.
  Duration get activeDuration => _ends.first;
}

/// Returns the timed path of [path] ahead of the active move at
/// [motionIndex]: each move's time in [profile] divided by the live
/// override for its class, the feed override for feed moves and the rapid
/// override for rapids, in percent.
///
/// The path holds the active move and the moves that start within [reach]
/// after its end, so a reader whose horizon is no longer than [reach]
/// finds every move it cuts at, the move its horizon ends in among them,
/// wherever the tool stands on the active move. Null when [profile] times
/// another parse than [path], or [motionIndex] names no move of it.
TimedPathAhead? timedPathAheadOf({
  required GCodePath path,
  required ExecutionTimeProfile profile,
  required int motionIndex,
  required Duration reach,
  int feedOverridePercent = fullOverridePercent,
  int rapidOverridePercent = fullOverridePercent,
}) {
  final commands = path.motionCommands;
  final times = profile.cumulativeTimeAtLine;
  if (times.length != commands.length ||
      motionIndex < 0 ||
      motionIndex >= commands.length) {
    return null;
  }
  final ends = <Duration>[];
  var elapsed = Duration.zero;
  for (var i = motionIndex; i < commands.length; i++) {
    if (ends.isNotEmpty && elapsed >= ends.first + reach) break;
    final planned = times[i] - (i == 0 ? Duration.zero : times[i - 1]);
    final percent = commands[i].type == GCodeParserCommandType.rapidMove
        ? rapidOverridePercent
        : feedOverridePercent;
    elapsed += _atOverride(planned, percent);
    ends.add(elapsed);
  }

  return TimedPathAhead._(motionIndex, ends);
}

/// Returns [planned] at an override of [percent]. An override the
/// controller has not reported, or reports as zero, counts as none.
Duration _atOverride(Duration planned, int percent) =>
    percent <= 0 ? planned : planned * fullOverridePercent ~/ percent;
