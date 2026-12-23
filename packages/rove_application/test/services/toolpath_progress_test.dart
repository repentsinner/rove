import 'package:gcode_core/gcode_core.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// The inputs the toolpath's execution progress reads.
typedef _Inputs = ({
  ExecutionCursor? cursor,
  GCodePath? path,
  vm.Vector3? position,
  vm.Vector3? offset,
  vm.Vector3? start,
  TimedPathAhead? timedPath,
});

const _Inputs _none = (
  cursor: null,
  path: null,
  position: null,
  offset: null,
  start: null,
  timedPath: null,
);

/// Programs of three moves: along X, and an arc between two lines.
/// The third moves the same way in increments from where the run starts.
final _paths = [
  GCodeParser().parseString('G90 G1 X10 F600\nG1 X20\nG1 X30\n'),
  GCodeParser().parseString('G90 G1 X10 F600\nG2 X20 Y0 I5 J0\nG1 X30\n'),
  GCodeParser().parseString('G91 G1 X10 F600\nG1 X10\nG1 X10\n'),
];

/// One motion index map for every cursor, as a run's states share it.
const _index = {0: 0, 1: 1, 2: 2};

const _moves = 3;

/// The cursor at each line, and one past the last move.
final _cursors = [
  for (var line = 0; line <= _moves; line++)
    ExecutionCursor(
      programLines: const [],
      activeLineIndex: line,
      commandToMotionIndex: _index,
      totalMotionCommands: _moves,
    ),
];

final _offsets = [vm.Vector3.zero(), vm.Vector3(-5, 0, 0)];

/// Work offsets drawn: whole millimetres along X, up to this many.
const _offsetSteps = 10;

/// A feed override that halves the programmed feed, in percent.
const _halfFeed = 50;

/// A profile of [_moves] moves, each [perMove] long.
ExecutionTimeProfile _profile(Duration perMove) => ExecutionTimeProfile(
  totalTime: perMove * _moves,
  cumulativeTimeAtLine: [for (var i = 1; i <= _moves; i++) perMove * i],
);

/// The path of the first program ahead of the move at [motionIndex], each
/// move taking [perMove] at the programmed feed.
TimedPathAhead _timed({
  int motionIndex = 1,
  Duration perMove = toolpathLookaheadHorizon,
  int feed = fullOverridePercent,
}) => timedPathAheadOf(
  path: _paths.first,
  profile: _profile(perMove),
  motionIndex: motionIndex,
  reach: toolpathLookaheadHorizon,
  feedOverridePercent: feed,
)!;

/// Timed paths the oracle draws from: on each move, at two overrides.
final _timedPaths = [
  for (var motionIndex = 0; motionIndex < _moves; motionIndex++)
    for (final feed in [fullOverridePercent, _halfFeed])
      _timed(motionIndex: motionIndex, feed: feed),
];

/// Returns [s] with the inputs given replaced, and each one flagged clear
/// made absent.
_Inputs _with(
  _Inputs s, {
  ExecutionCursor? cursor,
  GCodePath? path,
  vm.Vector3? position,
  vm.Vector3? offset,
  vm.Vector3? start,
  TimedPathAhead? timedPath,
  bool clearCursor = false,
  bool clearPath = false,
  bool clearPosition = false,
  bool clearOffset = false,
  bool clearStart = false,
  bool clearTimedPath = false,
}) => (
  cursor: clearCursor ? null : cursor ?? s.cursor,
  path: clearPath ? null : path ?? s.path,
  position: clearPosition ? null : position ?? s.position,
  offset: clearOffset ? null : offset ?? s.offset,
  start: clearStart ? null : start ?? s.start,
  timedPath: clearTimedPath ? null : timedPath ?? s.timedPath,
);

final _inputs = <MemoInput<_Inputs, Object?>>[
  MemoInput<_Inputs, ExecutionCursor?>(
    'cursor',
    draw: (r) => _cursors[r.nextInt(_cursors.length)],
    write: (s, v) => _with(s, cursor: v, clearCursor: v == null),
    absent: (value: null),
  ),
  MemoInput<_Inputs, GCodePath?>(
    'program',
    draw: (r) => _paths[r.nextInt(_paths.length)],
    write: (s, v) => _with(s, path: v, clearPath: v == null),
    absent: (value: null),
  ),
  // A new vector each report, as the scene takes one.
  MemoInput<_Inputs, vm.Vector3?>(
    'machine position',
    draw: (r) => vm.Vector3(r.nextInt(35).toDouble(), 0, 0),
    write: (s, v) => _with(s, position: v, clearPosition: v == null),
    absent: (value: null),
  ),
  MemoInput<_Inputs, vm.Vector3?>(
    'work offset',
    draw: (r) => vm.Vector3(-r.nextInt(_offsetSteps).toDouble(), 0, 0),
    write: (s, v) => _with(s, offset: v, clearOffset: v == null),
    absent: (value: null),
  ),
  MemoInput<_Inputs, vm.Vector3?>(
    'start position',
    draw: (r) => vm.Vector3(r.nextInt(_offsetSteps).toDouble(), 0, 0),
    write: (s, v) => _with(s, start: v, clearStart: v == null),
    absent: (value: null),
  ),
  MemoInput<_Inputs, TimedPathAhead?>(
    'timed path',
    draw: (r) => _timedPaths[r.nextInt(_timedPaths.length)],
    write: (s, v) => _with(s, timedPath: v, clearTimedPath: v == null),
    absent: (value: null),
  ),
];

final _link = MemoLink<_Inputs>(
  disconnect: (s) => (
    cursor: null,
    path: s.path,
    position: null,
    offset: null,
    start: null,
    timedPath: null,
  ),
  reconnect: (s, r) => (
    cursor: _cursors[r.nextInt(_cursors.length)],
    path: s.path,
    position: vm.Vector3(r.nextInt(35).toDouble(), 0, 0),
    offset: _offsets.first,
    start: vm.Vector3.zero(),
    timedPath: _timedPaths[r.nextInt(_timedPaths.length)],
  ),
);

ToolpathProgress _fresh(_Inputs s) => toolpathProgressOf(
  cursor: s.cursor,
  path: s.path,
  machinePosition: s.position,
  workOffset: s.offset,
  startPosition: s.start,
  timedPath: s.timedPath,
);

ToolpathProgress _read(ToolpathProgressMemo memo, _Inputs s) => memo.read(
  cursor: s.cursor,
  path: s.path,
  machinePosition: s.position,
  workOffset: s.offset,
  startPosition: s.start,
  timedPath: s.timedPath,
);

/// The run on the second move of the first program, with the machine at
/// work X [x] and [timedPath] the path ahead.
_Inputs _onSecondMove(double x, TimedPathAhead timedPath) => (
  cursor: _cursors[1],
  path: _paths.first,
  position: vm.Vector3(x, 0, 0),
  offset: _offsets.first,
  start: vm.Vector3.zero(),
  timedPath: timedPath,
);

const _tolerance = 1e-9;

/// @spec §spec:memoized-derivations — the held execution progress equals a
/// fresh computation over the current inputs
void main() {
  test('the held progress matches a fresh computation after each change', () {
    final memo = ToolpathProgressMemo();
    checkMemoEquivalence<_Inputs, ToolpathProgress>(
      seed: 41,
      initial: _none,
      inputs: _inputs,
      link: _link,
      memo: (s) => _read(memo, s),
      fresh: _fresh,
    );
  });

  test('a change of any one input reads a fresh result', () {
    final memo = ToolpathProgressMemo();
    final midway = _onSecondMove(15, _timed());
    final changes = <String, _Inputs>{
      'cursor': _with(midway, cursor: _cursors[2]),
      'program': _with(midway, path: _paths[1]),
      'machine position': _with(midway, position: vm.Vector3(12, 0, 0)),
      'work offset': _with(midway, offset: _offsets.last),
      'start position': _with(
        midway,
        path: _paths[2],
        start: vm.Vector3(5, 0, 0),
      ),
      'timed path': _with(midway, timedPath: _timed(feed: _halfFeed)),
    };

    for (final MapEntry(key: input, value: changed) in changes.entries) {
      _read(memo, midway);
      expect(_fresh(changed), isNot(_fresh(midway)), reason: input);
      expect(_read(memo, changed), _fresh(changed), reason: input);
    }
  });

  test('a work offset of the same value in a new vector reads the held '
      'result', () {
    final memo = ToolpathProgressMemo();
    final timedPath = _timed();
    ToolpathProgress read(vm.Vector3 offset) =>
        _read(memo, _with(_onSecondMove(15, timedPath), offset: offset));
    final held = read(vm.Vector3(-5, 0, 0));

    expect(identical(read(vm.Vector3(-5, 0, 0)), held), isTrue);
  });

  test('a read with the inputs unchanged returns the held result', () {
    final memo = ToolpathProgressMemo();
    final inputs = _onSecondMove(15, _timed());

    expect(identical(_read(memo, inputs), _read(memo, inputs)), isTrue);
  });

  test('the cursor moves along a linear move with the machine', () {
    final progress = _fresh(
      _with(_onSecondMove(10, _timed()), offset: vm.Vector3(-5, 0, 0)),
    );

    // Work X 15 is halfway along the second of three moves.
    expect(progress.cursor, closeTo(1.5 / _moves, _tolerance));
  });

  /// @spec §spec:pre-run-validation — an incremental move is placed from
  /// the position the run started from
  test('the cursor moves along an incremental move from the run start', () {
    final progress = _fresh(
      _with(
        _onSecondMove(115, _timed()),
        path: _paths[2],
        offset: vm.Vector3(-50, 0, 0),
        start: vm.Vector3(100, 0, 0),
      ),
    );

    // The second move runs from machine X 110 to 120, whatever the work
    // offset.
    expect(progress.cursor, closeTo(1.5 / _moves, _tolerance));
  });

  test('the first move runs from the start position', () {
    final progress = _fresh(
      _with(
        _onSecondMove(5, _timed()),
        cursor: _cursors.first,
        start: vm.Vector3.zero(),
      ),
    );

    expect(progress.cursor, closeTo(0.5 / _moves, _tolerance));
  });

  test('a start-relative move counts as done with no start position', () {
    final progress = _fresh(
      _with(_onSecondMove(115, _timed()), path: _paths[2], clearStart: true),
    );

    expect(progress.cursor, closeTo(2 / _moves, _tolerance));
  });

  test('an arc counts as done while it runs', () {
    final progress = _fresh(
      _with(_onSecondMove(15, _timed()), path: _paths[1]),
    );

    expect(progress.cursor, closeTo(2 / _moves, _tolerance));
  });

  /// @spec §spec:machine-aware-toolpath-visualization — the lookahead
  /// window covers the moves estimated to run within the horizon from the
  /// cursor
  group('lookahead window', () {
    test("a long move's window end advances between line reports", () {
      // The second move takes four horizons, so the window ends inside it.
      final long = _timed(perMove: toolpathLookaheadHorizon * 4);
      final quarter = _fresh(_onSecondMove(12.5, long)).windowEnd;
      final half = _fresh(_onSecondMove(15, long)).windowEnd;

      // A quarter of the way along, the horizon reaches a further quarter.
      expect(quarter, closeTo(1.5 / _moves, _tolerance));
      expect(half, closeTo(1.75 / _moves, _tolerance));
    });

    test('the window end falls inside the move where the horizon ends', () {
      // Each move takes one horizon: from halfway along the second move,
      // the horizon ends halfway along the third.
      final progress = _fresh(_onSecondMove(15, _timed()));

      expect(progress.windowEnd, closeTo(2.5 / _moves, _tolerance));
    });

    test("a 50 % feed override halves the window's reach", () {
      final full = _fresh(_onSecondMove(10, _timed()));
      final half = _fresh(_onSecondMove(10, _timed(feed: _halfFeed)));

      // From the start of the second move: one move ahead at full feed,
      // half a move at half feed.
      expect(full.cursor, closeTo(1 / _moves, _tolerance));
      expect(full.windowEnd, closeTo(2 / _moves, _tolerance));
      expect(half.windowEnd, closeTo(1.5 / _moves, _tolerance));
    });

    test('ends at the end of the program when the horizon reaches past '
        'it', () {
      final short = _timed(perMove: toolpathLookaheadHorizon ~/ 4);

      expect(_fresh(_onSecondMove(15, short)).windowEnd, 1);
    });

    test('is off without a timed path', () {
      final progress = _fresh(
        _with(_onSecondMove(15, _timed()), clearTimedPath: true),
      );

      expect(progress.cursor, closeTo(1.5 / _moves, _tolerance));
      expect(progress.windowEnd, isNull);
    });

    test('is off for a timed path of another move than the cursor', () {
      final progress = _fresh(_onSecondMove(15, _timed(motionIndex: 2)));

      expect(progress.windowEnd, isNull);
    });
  });
}
