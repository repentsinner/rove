import 'package:gcode_core/gcode_core.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../blocs/program_execution/execution_cursor.dart';
import 'timed_path_ahead.dart';

/// The toolpath's execution progress: the cursor and the end of the
/// lookahead window, each normalized to [0, 1] over the program's motion
/// commands, the domain the toolpath's vertices encode. Null turns either
/// off.
typedef ToolpathProgress = ({double? cursor, double? windowEnd});

/// No execution progress.
const ToolpathProgress noToolpathProgress = (cursor: null, windowEnd: null);

/// How far ahead of the execution cursor the toolpath's lookahead window
/// reaches, in estimated run time at the live overrides
/// (§spec:machine-aware-toolpath-visualization).
///
/// The spec leaves the value open, so it is a tuning value. Five seconds
/// is a little beyond the camera's four-second framing horizon
/// (`subjectFramingHorizon`), so the highlight reaches past what the camera
/// frames and the operator sees where the tool goes next.
const toolpathLookaheadHorizon = Duration(seconds: 5);

/// Squared segment length below which a move counts as zero-length.
const _zeroLengthSquared = 1e-10;

/// Returns the toolpath's execution progress from the execution [cursor],
/// the program's [path], the [machinePosition], the [workOffset], the
/// [startPosition] and the [timedPath] ahead of the cursor
/// (§spec:derived-state).
///
/// The cursor names the active move. On a linear move, the move is placed
/// in machine space axis by axis, as the scene draws it: a work axis by
/// the work offset, a start-relative axis by the start position
/// (§spec:pre-run-validation), and a machine axis as it is. The machine
/// position is projected onto it, so the cursor advances between line
/// reports. A move with an axis that cannot be placed, an arc, or an
/// unknown machine position counts the active move as done. The
/// lookahead window ends [toolpathLookaheadHorizon] ahead of the cursor
/// along the timed path ([lookaheadWindowEndOf]).
ToolpathProgress toolpathProgressOf({
  required ExecutionCursor? cursor,
  required GCodePath? path,
  required vm.Vector3? machinePosition,
  required vm.Vector3? workOffset,
  required vm.Vector3? startPosition,
  required TimedPathAhead? timedPath,
}) {
  final motionIndex = activeMotionIndexOf(cursor);
  if (cursor == null || motionIndex == null) return noToolpathProgress;

  return _progressOn(
    _ActiveSegment.of(path, motionIndex),
    motionIndex,
    cursor.totalMotionCommands,
    machinePosition,
    workOffset,
    startPosition,
    timedPath,
  );
}

/// The progress of a cursor on the move at [motionIndex], whose geometry
/// is [segment]: the cursor along the move, and the window end
/// [toolpathLookaheadHorizon] ahead of it along [timedPath].
ToolpathProgress _progressOn(
  _ActiveSegment? segment,
  int motionIndex,
  int totalMotionCommands,
  vm.Vector3? machinePosition,
  vm.Vector3? workOffset,
  vm.Vector3? startPosition,
  TimedPathAhead? timedPath,
) {
  final progress = _progressAt(
    segment,
    motionIndex,
    totalMotionCommands,
    machinePosition,
    workOffset,
    startPosition,
  );

  return (
    cursor: progress,
    windowEnd: lookaheadWindowEndOf(
      cursor: progress,
      motionIndex: motionIndex,
      totalMotionCommands: totalMotionCommands,
      timedPath: timedPath,
    ),
  );
}

/// Returns the run's progress with the moves before the active one done
/// and the active one not begun, on the scale of [toolpathProgressOf]'s
/// cursor, which never reads below it on the same move. Zero before the
/// first move; null without a cursor or a move.
double? progressBeforeActiveMoveOf(ExecutionCursor? cursor) {
  if (cursor == null || cursor.totalMotionCommands <= 0) return null;
  final motionIndex = activeMotionIndexOf(cursor) ?? 0;

  return (motionIndex / cursor.totalMotionCommands).clamp(0.0, 1.0);
}

/// Returns the motion index of [cursor]'s active line, or null when it
/// names none or the program has no motion.
int? activeMotionIndexOf(ExecutionCursor? cursor) {
  if (cursor == null || cursor.totalMotionCommands <= 0) return null;
  final line = cursor.activeLineIndex;
  if (line == null) return null;
  final motionIndex = cursor.commandToMotionIndex[line];

  return motionIndex == null || motionIndex < 0 ? null : motionIndex;
}

/// The cursor's progress at [motionIndex], projected onto [segment] when
/// it is linear and the machine position and every offset its axes are
/// held from are known.
double _progressAt(
  _ActiveSegment? segment,
  int motionIndex,
  int totalMotionCommands,
  vm.Vector3? machinePosition,
  vm.Vector3? workOffset,
  vm.Vector3? startPosition,
) {
  if (segment == null || !segment.isLinear || machinePosition == null) {
    return _atomicProgress(motionIndex, totalMotionCommands);
  }
  final from = segment.inMachineSpace(
    segment.start,
    segment.startFrames,
    workOffset,
    startPosition,
  );
  final to = segment.inMachineSpace(
    segment.end,
    segment.endFrames,
    workOffset,
    startPosition,
  );
  if (from == null || to == null) {
    return _atomicProgress(motionIndex, totalMotionCommands);
  }

  return _projectedProgress(
    x: machinePosition.x,
    y: machinePosition.y,
    z: machinePosition.z,
    segmentStart: from,
    segmentEnd: to,
    motionIndex: motionIndex,
    totalMotionCommands: totalMotionCommands,
  );
}

/// Progress with the move at [motionIndex] done.
double _atomicProgress(int motionIndex, int totalMotionCommands) =>
    ((motionIndex + 1) / totalMotionCommands).clamp(0.0, 1.0);

/// Progress with the work position ([x], [y], [z]) projected onto the
/// move from [segmentStart] to [segmentEnd]. Scalar arithmetic, so a
/// status report allocates no vector.
double _projectedProgress({
  required double x,
  required double y,
  required double z,
  required vm.Vector3 segmentStart,
  required vm.Vector3 segmentEnd,
  required int motionIndex,
  required int totalMotionCommands,
}) {
  final dx = segmentEnd.x - segmentStart.x;
  final dy = segmentEnd.y - segmentStart.y;
  final dz = segmentEnd.z - segmentStart.z;
  final lengthSquared = dx * dx + dy * dy + dz * dz;
  if (lengthSquared < _zeroLengthSquared) {
    return _atomicProgress(motionIndex, totalMotionCommands);
  }
  final along =
      (x - segmentStart.x) * dx +
      (y - segmentStart.y) * dy +
      (z - segmentStart.z) * dz;
  final t = (along / lengthSquared).clamp(0.0, 1.0);

  return ((motionIndex + t) / totalMotionCommands).clamp(0.0, 1.0);
}

/// Projects the work position [mPos] onto a linear move to compute
/// fractional progress: `(motionIndex + t) / totalMotionCommands`, where
/// `t` is the clamped projection of [mPos] onto the move. A zero-length
/// move counts as done.
double computeIntraSegmentProgress({
  required vm.Vector3 mPos,
  required vm.Vector3 segmentStart,
  required vm.Vector3 segmentEnd,
  required int motionIndex,
  required int totalMotionCommands,
}) => _projectedProgress(
  x: mPos.x,
  y: mPos.y,
  z: mPos.z,
  segmentStart: segmentStart,
  segmentEnd: segmentEnd,
  motionIndex: motionIndex,
  totalMotionCommands: totalMotionCommands,
);

/// Returns the end of the lookahead window: the point the machine is
/// estimated to reach [toolpathLookaheadHorizon] after the [cursor], along
/// [timedPath] (§spec:machine-aware-toolpath-visualization).
///
/// The [cursor] stands on the move at [motionIndex], so the active move
/// contributes only its part beyond the cursor, and the window end
/// advances with the cursor between line reports. Where the horizon ends
/// partway through a move, the window end falls at the matching point
/// inside it. Both are normalized over [totalMotionCommands], as the
/// cursor is. A path that ends before the horizon ends the window at its
/// last move. Null without a timed path of the cursor's move.
///
/// Scalar arithmetic over the held path, so a status report allocates
/// nothing (§spec:frame-budget).
double? lookaheadWindowEndOf({
  required double cursor,
  required int motionIndex,
  required int totalMotionCommands,
  required TimedPathAhead? timedPath,
}) {
  if (timedPath == null ||
      timedPath.activeIndex != motionIndex ||
      totalMotionCommands <= 0) {
    return null;
  }
  final along = (cursor * totalMotionCommands - motionIndex).clamp(0.0, 1.0);
  final target =
      timedPath.activeDuration.inMicroseconds * along +
      toolpathLookaheadHorizon.inMicroseconds;
  var start = 0;
  for (var k = 0; k < timedPath.length; k++) {
    final end = timedPath.endAfterActiveStart(k).inMicroseconds;
    // The horizon lies beyond every earlier move's end, so this move,
    // which ends at or past it, has a length to divide by.
    if (end >= target) {
      final within = (target - start) / (end - start);

      return ((motionIndex + k + within) / totalMotionCommands).clamp(0.0, 1.0);
    }
    start = end;
  }

  return ((motionIndex + timedPath.length) / totalMotionCommands).clamp(
    0.0,
    1.0,
  );
}

/// The frame of each axis, x, y and z, of one end of a move.
typedef _Frames = (AxisFrame, AxisFrame, AxisFrame);

/// Where a program starts: every axis an offset of zero from the start
/// position.
final _programStart = vm.Vector3.zero();
const _Frames _startFrames = (
  AxisFrame.startRelative,
  AxisFrame.startRelative,
  AxisFrame.startRelative,
);

/// The move the cursor names, from the end of the move before it, or the
/// start position for the first move, to its own end. Each end is in
/// program coordinates, each axis in its own frame.
final class _ActiveSegment {
  const _ActiveSegment(
    this.start,
    this.end, {
    required this.startFrames,
    required this.endFrames,
    required this.isLinear,
  });

  /// The move at [motionIndex] of [path], or null when [path] has none.
  static _ActiveSegment? of(GCodePath? path, int motionIndex) {
    final motions = path?.motionCommands;
    if (motions == null || motionIndex >= motions.length) return null;
    final command = motions[motionIndex];
    final previous = motionIndex > 0 ? motions[motionIndex - 1] : null;

    return _ActiveSegment(
      previous?.position ?? _programStart,
      command.position,
      startFrames: previous == null ? _startFrames : _framesOf(previous),
      endFrames: _framesOf(command),
      isLinear: command.type == .linearMove || command.type == .rapidMove,
    );
  }

  static _Frames _framesOf(GCodeParserCommand command) => (
    command.frameOf(Axis.x),
    command.frameOf(Axis.y),
    command.frameOf(Axis.z),
  );

  final vm.Vector3 start;
  final vm.Vector3 end;
  final _Frames startFrames;
  final _Frames endFrames;
  final bool isLinear;

  /// [point] in machine space: each axis moved by the [workOffset] or the
  /// [startPosition] its frame is held from. Null when an axis is unknown,
  /// or the offset it needs is.
  vm.Vector3? inMachineSpace(
    vm.Vector3 point,
    _Frames frames,
    vm.Vector3? workOffset,
    vm.Vector3? startPosition,
  ) {
    double? axis(AxisFrame frame, int index) => switch (frame) {
      .work => workOffset == null ? null : point[index] + workOffset[index],
      .startRelative =>
        startPosition == null ? null : point[index] + startPosition[index],
      .machine => point[index],
      .unknown => null,
    };
    final x = axis(frames.$1, 0);
    final y = axis(frames.$2, 1);
    final z = axis(frames.$3, 2);
    if (x == null || y == null || z == null) return null;

    return vm.Vector3(x, y, z);
  }
}

/// The toolpath's execution progress held with the inputs it was computed
/// from (§spec:memoized-derivations).
///
/// The scene reads it each frame, so a read with the inputs unchanged
/// compares them and returns the held result. The cursor's motion index
/// map, the program and the timed path compare by identity, because their
/// owners make a new instance only when the value changes. The machine
/// position and the work offset compare by value, in scalars, because a
/// status report can carry a new vector of the same value. The active
/// move is held apart, keyed by the program and the cursor's motion index,
/// so a report that moves the machine along one move looks the move up
/// once.
final class ToolpathProgressMemo {
  ToolpathProgress _held = noToolpathProgress;
  bool _computed = false;
  int? _line;
  Map<int, int>? _index;
  int _total = 0;
  GCodePath? _path;
  TimedPathAhead? _timedPath;
  bool _hasPosition = false;
  double _x = 0;
  double _y = 0;
  double _z = 0;
  bool _hasOffset = false;
  double _offsetX = 0;
  double _offsetY = 0;
  double _offsetZ = 0;
  bool _hasStart = false;
  double _startX = 0;
  double _startY = 0;
  double _startZ = 0;

  GCodePath? _segmentPath;
  int? _segmentMotionIndex;
  _ActiveSegment? _segment;

  /// Returns [toolpathProgressOf] over the given inputs, computing it again
  /// only when one differs from the inputs of the held result.
  ToolpathProgress read({
    required ExecutionCursor? cursor,
    required GCodePath? path,
    required vm.Vector3? machinePosition,
    required vm.Vector3? workOffset,
    required vm.Vector3? startPosition,
    required TimedPathAhead? timedPath,
  }) {
    if (_computed &&
        identical(timedPath, _timedPath) &&
        _sameInputs(cursor, path, machinePosition, workOffset, startPosition)) {
      return _held;
    }
    _computed = true;
    _line = cursor?.activeLineIndex;
    _index = cursor?.commandToMotionIndex;
    _total = cursor?.totalMotionCommands ?? 0;
    _path = path;
    _timedPath = timedPath;
    _hasPosition = machinePosition != null;
    _x = machinePosition?.x ?? 0;
    _y = machinePosition?.y ?? 0;
    _z = machinePosition?.z ?? 0;
    _hasOffset = workOffset != null;
    _offsetX = workOffset?.x ?? 0;
    _offsetY = workOffset?.y ?? 0;
    _offsetZ = workOffset?.z ?? 0;
    _hasStart = startPosition != null;
    _startX = startPosition?.x ?? 0;
    _startY = startPosition?.y ?? 0;
    _startZ = startPosition?.z ?? 0;
    _held = _compute(
      cursor,
      path,
      machinePosition,
      workOffset,
      startPosition,
      timedPath,
    );

    return _held;
  }

  bool _sameInputs(
    ExecutionCursor? cursor,
    GCodePath? path,
    vm.Vector3? machinePosition,
    vm.Vector3? workOffset,
    vm.Vector3? startPosition,
  ) =>
      cursor?.activeLineIndex == _line &&
      identical(cursor?.commandToMotionIndex, _index) &&
      (cursor?.totalMotionCommands ?? 0) == _total &&
      identical(path, _path) &&
      (workOffset == null
          ? !_hasOffset
          : _hasOffset &&
                workOffset.x == _offsetX &&
                workOffset.y == _offsetY &&
                workOffset.z == _offsetZ) &&
      (startPosition == null
          ? !_hasStart
          : _hasStart &&
                startPosition.x == _startX &&
                startPosition.y == _startY &&
                startPosition.z == _startZ) &&
      (machinePosition == null
          ? !_hasPosition
          : _hasPosition &&
                machinePosition.x == _x &&
                machinePosition.y == _y &&
                machinePosition.z == _z);

  ToolpathProgress _compute(
    ExecutionCursor? cursor,
    GCodePath? path,
    vm.Vector3? machinePosition,
    vm.Vector3? workOffset,
    vm.Vector3? startPosition,
    TimedPathAhead? timedPath,
  ) {
    final motionIndex = activeMotionIndexOf(cursor);
    if (cursor == null || motionIndex == null) return noToolpathProgress;

    // The body of [toolpathProgressOf], on the move held since the cursor
    // reached it, so a report along one move looks it up once.
    return _progressOn(
      _segmentAt(path, motionIndex),
      motionIndex,
      cursor.totalMotionCommands,
      machinePosition,
      workOffset,
      startPosition,
      timedPath,
    );
  }

  /// The move at [motionIndex] of [path], looked up again only when the
  /// program or the motion index differs from the last lookup.
  _ActiveSegment? _segmentAt(GCodePath? path, int motionIndex) {
    if (!identical(path, _segmentPath) || motionIndex != _segmentMotionIndex) {
      _segmentPath = path;
      _segmentMotionIndex = motionIndex;
      _segment = _ActiveSegment.of(path, motionIndex);
    }

    return _segment;
  }
}
