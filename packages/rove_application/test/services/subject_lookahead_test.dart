import 'package:gcode_core/gcode_core.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// A profile whose move at index i ends [seconds][i] after the start.
ExecutionTimeProfile _profile(List<int> seconds) => ExecutionTimeProfile(
  totalTime: Duration(seconds: seconds.last),
  cumulativeTimeAtLine: [for (final s in seconds) Duration(seconds: s)],
);

/// @spec §spec:subject-framing — the tool's lookahead is the program's path
/// ahead of the execution cursor, timed by the program's motion plan
void main() {
  final path = GCodeParser().parseString(
    'G0 X0 Y0 Z5\nG1 X10 F600\nG1 Y10\nG1 X0\nG1 Y0',
  );
  final workOffset = vm.Vector3(-100, -50, -20);

  /// The timed path of [program] ahead of [motionIndex], reaching [span].
  TimedPathAhead? timedPath({
    GCodePath? program,
    ExecutionTimeProfile? profile,
    int? motionIndex = 1,
    Duration span = const Duration(seconds: 3),
    int feed = fullOverridePercent,
  }) => motionIndex == null
      ? null
      : timedPathAheadOf(
          path: program ?? path,
          profile: profile ?? _profile([0, 1, 2, 3, 4]),
          motionIndex: motionIndex,
          feedOverridePercent: feed,
          reach: span,
        );

  List<FramingWaypoint> lookahead({
    GCodePath? program,
    ExecutionTimeProfile? profile,
    int? motionIndex = 1,
    Duration span = const Duration(seconds: 3),
    int elapsedQuanta = 0,
    int feed = fullOverridePercent,
  }) => subjectLookaheadOf(
    path: program ?? path,
    timedPath: timedPath(
      program: program,
      profile: profile,
      motionIndex: motionIndex,
      span: span,
      feed: feed,
    ),
    workOffset: workOffset,
    startPosition: vm.Vector3.zero(),
    span: span,
    elapsedQuanta: elapsedQuanta,
  );

  test('reaches half as far ahead in the program under a 50 % feed '
      'override', () {
    const span = Duration(seconds: 4);
    final full = lookahead(span: span);
    final half = lookahead(span: span, feed: 50);

    expect(full.map((w) => w.after), [
      for (var s = 1; s <= 4; s++) Duration(seconds: s),
    ]);
    // Each feed move takes twice as long, so the span covers half the
    // moves, timed at the override.
    expect(half.map((w) => w.after), [
      const Duration(seconds: 2),
      const Duration(seconds: 4),
    ]);
    expect(half.last.position, full[1].position);
  });

  test('gives a move longer than the span its end, due within the '
      'span', () {
    final long = lookahead(profile: _profile([0, 10, 11, 12, 13]));

    expect(long, [
      FramingWaypoint(
        position: vm.Vector3(-90, -50, -15),
        after: const Duration(seconds: 3),
      ),
    ]);
  });

  test('times the moves from now for a tool part way through the active '
      'move', () {
    final profile = _profile([0, 2, 4, 6, 8]);
    // Half way through the 2 s move.
    final quanta = moveElapsedQuanta(
      timedPath: timedPath(profile: profile)!,
      fraction: 0.5,
    );

    expect(
      lookahead(profile: profile, elapsedQuanta: quanta).map((w) => w.after),
      [const Duration(seconds: 1), const Duration(seconds: 3)],
    );
  });

  test('counts the time spent in the active move in whole quanta', () {
    final timed = timedPath(profile: _profile([0, 2, 4, 6, 8]))!;
    int quantaAt(double fraction) =>
        moveElapsedQuanta(timedPath: timed, fraction: fraction);

    // A quantum's worth of progress or less holds the same count, so the
    // lookahead holds between status reports.
    final step =
        subjectLookaheadQuantum.inMicroseconds /
        const Duration(seconds: 2).inMicroseconds;
    expect(quantaAt(0.5), quantaAt(0.5 + step / 2));
    expect(quantaAt(0.5 + step), quantaAt(0.5) + 1);
    expect(quantaAt(0), 0);
    expect(
      quantaAt(1),
      const Duration(seconds: 2).inMicroseconds ~/
          subjectLookaheadQuantum.inMicroseconds,
    );
  });

  test('places each move ahead of the cursor in machine coordinates, timed '
      'from the start of the active move', () {
    expect(lookahead(), [
      FramingWaypoint(
        position: vm.Vector3(-90, -50, -15),
        after: const Duration(seconds: 1),
      ),
      FramingWaypoint(
        position: vm.Vector3(-90, -40, -15),
        after: const Duration(seconds: 2),
      ),
      FramingWaypoint(
        position: vm.Vector3(-100, -40, -15),
        after: const Duration(seconds: 3),
      ),
    ]);
  });

  test("reaches as far as the longer of the camera's horizons", () {
    expect(subjectLookaheadSpan, greaterThanOrEqualTo(subjectFramingHorizon));
    expect(
      subjectLookaheadSpan,
      greaterThanOrEqualTo(subjectOrientationHorizon),
    );
  });

  test('reaches no further than the span', () {
    expect(lookahead(span: const Duration(seconds: 1)).map((w) => w.after), [
      const Duration(seconds: 1),
    ]);
  });

  test('times the first move from the program start', () {
    expect(lookahead(motionIndex: 0).first.after, Duration.zero);
  });

  test('is empty without a cursor, or with a profile of another '
      'parse', () {
    expect(lookahead(motionIndex: null), isEmpty);
    expect(lookahead(profile: _profile([0, 1])), isEmpty);
  });

  test('skips a move whose end is at an unknown position', () {
    final probed = GCodeParser().parseString(
      'G0 X0 Y0 Z5\nG38.2 Z-9\nG0 X5\nG0 Z5',
    );

    final after = lookahead(
      program: probed,
      profile: _profile([0, 1, 2]),
    ).map((w) => w.after);

    // The probe leaves Z where it touched off, so the move due 1 s from
    // now ends at an unknown height.
    expect(after, [const Duration(seconds: 2)]);
  });
}
