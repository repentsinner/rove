import 'package:gcode_core/gcode_core.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

/// A profile whose move at index i ends [seconds][i] after the start.
ExecutionTimeProfile _profile(List<int> seconds) => ExecutionTimeProfile(
  totalTime: Duration(seconds: seconds.last),
  cumulativeTimeAtLine: [for (final s in seconds) Duration(seconds: s)],
);

/// The end times of [timed] from the start of its active move.
List<Duration> _ends(TimedPathAhead timed) => [
  for (var k = 0; k < timed.length; k++) timed.endAfterActiveStart(k),
];

/// @spec §spec:machine-aware-toolpath-visualization — a move's estimated
/// time is its profile time divided by the live override for its class
void main() {
  // A rapid, then four feed moves of a second each, then a rapid.
  final path = GCodeParser().parseString(
    'G0 X0 Y0 Z5\nG1 X10 F600\nG1 Y10\nG1 X0\nG1 Y0\nG0 Z20',
  );
  final profile = _profile([1, 2, 3, 4, 5, 6]);
  const reach = Duration(seconds: 30);

  TimedPathAhead timed({
    int motionIndex = 1,
    int feed = fullOverridePercent,
    int rapid = fullOverridePercent,
    Duration reach = reach,
  }) => timedPathAheadOf(
    path: path,
    profile: profile,
    motionIndex: motionIndex,
    feedOverridePercent: feed,
    rapidOverridePercent: rapid,
    reach: reach,
  )!;

  test('times each move ahead of the cursor from the start of the active '
      'move', () {
    final path = timed();

    expect(path.activeIndex, 1);
    expect(path.motionIndexAt(0), 1);
    expect(_ends(path), [for (var s = 1; s <= 5; s++) Duration(seconds: s)]);
    expect(path.activeDuration, const Duration(seconds: 1));
  });

  test('a feed override of 50 % doubles the time of every feed move and '
      'leaves the rapids', () {
    expect(_ends(timed(feed: 50)), [
      for (final s in [2, 4, 6, 8, 9]) Duration(seconds: s),
    ]);
  });

  test('a rapid override slows the rapids alone', () {
    expect(_ends(timed(motionIndex: 0, rapid: 25)), [
      for (final s in [4, 5, 6, 7, 8, 12]) Duration(seconds: s),
    ]);
  });

  test('reaches past the active move by the reach, and no further', () {
    final short = timed(reach: const Duration(seconds: 2));

    // The active move, then the moves ending within the reach after it.
    expect(_ends(short), [for (var s = 1; s <= 3; s++) Duration(seconds: s)]);
  });

  test('holds the move the reach ends in', () {
    final halfway = timed(reach: const Duration(milliseconds: 1500));

    // The reach ends halfway through the move that ends at 3 s, so a
    // reader cutting there finds that move.
    expect(_ends(halfway), [for (var s = 1; s <= 3; s++) Duration(seconds: s)]);
  });

  test('is absent for a profile of another parse, or a cursor past the '
      'program', () {
    expect(
      timedPathAheadOf(
        path: path,
        profile: _profile([1, 2]),
        motionIndex: 1,
        reach: reach,
      ),
      isNull,
    );
    expect(
      timedPathAheadOf(
        path: path,
        profile: profile,
        motionIndex: 6,
        reach: reach,
      ),
      isNull,
    );
  });
}
