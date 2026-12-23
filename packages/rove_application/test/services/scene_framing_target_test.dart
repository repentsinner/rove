import 'dart:async';
import 'dart:math';

import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'scene_manager_harness.dart';

class _MockCameraDirectorService extends Mock
    implements CameraDirectorService {}

/// Delivers the patches a test sends, in the order it sends them.
class _Patches implements SceneInputContributor {
  void Function(ScenePatch patch)? _onPatch;

  @override
  void attach(void Function(ScenePatch patch) onPatch) => _onPatch = onPatch;

  @override
  void dispose() => _onPatch = null;

  void send(ScenePatch patch) => _onPatch!(patch);
}

class _Snapshots implements SceneSnapshots {
  @override
  bool isOperational = false;

  @override
  String? wcsLabel;

  @override
  Map<String, ClearanceRoute> currentRoutes = const {};

  @override
  List<Destination>? get destinations => null;

  /// Whether the run time profile is known: the machine definition its
  /// build needs has arrived.
  bool profiled = false;

  /// How many times the scene read a run time profile.
  int profileReads = 0;

  @override
  ExecutionTimeProfile? timeProfileFor(GCodeFile? program) {
    profileReads++;
    return profiled ? _profiles[program] : null;
  }

  @override
  int feedOverridePercent = fullOverridePercent;

  @override
  int rapidOverridePercent = fullOverridePercent;
}

/// Feed and rapid overrides a controller reports, in percent.
const _overrides = [25, 50, 100, 150];

/// The run time profile of each program, one instance per program, as
/// its owner holds it.
final _profiles = <GCodeFile, ExecutionTimeProfile>{
  for (final program in [..._programs, _square])
    program.key.program: ExecutionTimeEstimator().buildProfile(
      program.path.motionCommands,
      rapidRateMmPerMin: _rapidRate,
    ),
};

/// The rapid rate the profiles are built with, in mm/min.
const _rapidRate = 1000.0;

/// A program long enough that its lookahead holds several moves.
final _square = _Program(
  'square.nc',
  'G0 X0 Y0 Z5\nG1 X10 F600\nG1 Y10\nG1 X0\nG1 Y0',
);

/// The run's cursor on [program] at line [motionIndex], which it maps to
/// the motion command of the same index.
ExecutionCursor _cursorAt(_Program program, int motionIndex) {
  final count = program.path.motionCommands.length;
  return ExecutionCursor(
    programLines: const [],
    activeLineIndex: motionIndex,
    commandToMotionIndex: {for (var i = 0; i < count; i++) i: i},
    totalMotionCommands: count,
  );
}

/// A program parsed in the power-on modes.
class _Program {
  _Program(String name, String text)
    : path = GCodeParser().parseString(text),
      key = GCodeParseKey(
        program: GCodeFile(filename: name, content: text),
        startDistanceMode: .absolute,
        startUnits: .millimeters,
      );

  final GCodePath path;
  final GCodeParseKey key;

  @override
  String toString() => key.program.filename;
}

/// A G-code service whose loaded program the test changes. Events reach
/// the scene before [show] returns.
class _Programs extends Mock implements GCodeProcessingService {
  final _events = StreamController<GCodeProcessingEvent>.broadcast(sync: true);
  _Program? _shown;

  @override
  Stream<GCodeProcessingEvent> get events => _events.stream;

  @override
  GCodeParseKey? get currentParseKey => _shown?.key;

  @override
  GCodePath? get currentParsedData => _shown?.path;

  @override
  bool get hasValidFile => _shown != null;

  /// Loads [program], or clears the loaded program for null.
  void show(_Program? program) {
    final previous = _shown;
    _shown = program;
    if (program != null) {
      _events.add(GCodeProcessingCompleted(program.path, key: program.key));
    } else if (previous != null) {
      _events.add(GCodeProcessingCleared(previous.key.program));
    }
  }
}

/// A reader whose answers the test delivers, each the bounds [_model].
class _HeldReader implements ModelBoundsReader {
  final pending = <Completer<BoundingBox?>>[];
  var reads = 0;

  @override
  Future<BoundingBox?> read(ModelBoundsKey key) {
    reads++;
    final done = Completer<BoundingBox?>();
    pending.add(done);
    return done.future;
  }

  /// Answers the read at [index] and lets the scene take the answer.
  Future<void> answer(int index) async {
    pending.removeAt(index).complete(_model);
    await pumpEventQueue();
  }
}

/// The bounds the idle model's file records.
final _model = BoundingBox(
  minBounds: vm.Vector3(-110, -60, -2),
  maxBounds: vm.Vector3(130, 190, 290),
);

/// Programs the scene places by the work offset, and one it places by its
/// start, because it moves in G91 before it sets any absolute position.
final _programs = [
  _Program('bracket.nc', 'G0 X0 Y0 Z5\nG1 X40 Y20 Z-2 F600'),
  _Program('panel.nc', 'G0 X-80 Y10 Z5\nG1 X-20 Y90 Z-6 F600'),
  _Program('facing.nc', 'G91\nG1 X30 Y-20 F600\nG1 Z-3'),
];

final _offsets = <vm.Vector3?>[null, vm.Vector3(-200, -150, -30)];

/// A work envelope the machine's configuration gives.
final _envelopes = <WorkEnvelope?>[
  null,
  WorkEnvelope(
    bounds: BoundingBox(
      minBounds: vm.Vector3(-300, -200, -40),
      maxBounds: vm.Vector3.zero(),
    ),
  ),
];

/// The scene facts the framing target reads, as a test sets them, with
/// the run's start position its owner publishes.
typedef _Facts = ({
  bool operational,
  Point? position,
  vm.Vector3? workOffset,
  WorkEnvelope? envelope,
  _Program? program,
  RunPhase runPhase,
  Point? runStart,
  int? cursorLine,
  bool profiled,
  int feedOverride,
  int rapidOverride,
});

const _Facts _none = (
  operational: false,
  position: null,
  workOffset: null,
  envelope: null,
  program: null,
  runPhase: RunPhase.notRunning,
  runStart: null,
  cursorLine: null,
  profiled: false,
  feedOverride: fullOverridePercent,
  rapidOverride: fullOverridePercent,
);

/// Whether an execution state of [phase] clears the run's progress, as
/// the program execution contributor gives it.
bool _clearsProgress(RunPhase phase) => switch (phase) {
  RunPhase.notRunning || RunPhase.ended || RunPhase.stopUnconfirmed => true,
  _ => false,
};

_Facts _with(
  _Facts facts, {
  bool? operational,
  ({Point? value})? position,
  ({vm.Vector3? value})? workOffset,
  ({WorkEnvelope? value})? envelope,
  ({_Program? value})? program,
  RunPhase? runPhase,
  int? cursorLine,
  bool? profiled,
  int? feedOverride,
  int? rapidOverride,
}) {
  final nextPosition = position == null ? facts.position : position.value;
  final nextPhase = runPhase ?? facts.runPhase;
  // The run's owner publishes the machine position the run started from
  // (§spec:pre-run-validation): the position where a run began.
  var runStart = facts.runStart;
  var nextCursor = cursorLine ?? facts.cursorLine;
  if (runPhase != null && runPhase != facts.runPhase) {
    runStart = _clearsProgress(nextPhase) ? null : runStart ?? nextPosition;
    // The scene lets the run's cursor go with its progress.
    if (_clearsProgress(nextPhase) && cursorLine == null) nextCursor = null;
  }

  return (
    operational: operational ?? facts.operational,
    position: nextPosition,
    workOffset: workOffset == null ? facts.workOffset : workOffset.value,
    envelope: envelope == null ? facts.envelope : envelope.value,
    program: program == null ? facts.program : program.value,
    runPhase: nextPhase,
    runStart: runStart,
    cursorLine: nextCursor,
    profiled: profiled ?? facts.profiled,
    feedOverride: feedOverride ?? facts.feedOverride,
    rapidOverride: rapidOverride ?? facts.rapidOverride,
  );
}

Point _drawPosition(Random random) => Point.xyz(
  -random.nextInt(300).toDouble(),
  -random.nextInt(200).toDouble(),
  -random.nextInt(40).toDouble(),
);

/// Every key component of the framing target but the model's bounds,
/// which arrive on their own.
final _inputs = <MemoInput<_Facts, Object?>>[
  MemoInput<_Facts, bool>(
    'lifecycle operational',
    draw: (r) => r.nextBool(),
    write: (s, v) => _with(s, operational: v),
  ),
  MemoInput<_Facts, Point?>(
    'machine position',
    draw: _drawPosition,
    write: (s, v) => _with(s, position: (value: v)),
    absent: (value: null),
  ),
  MemoInput<_Facts, vm.Vector3?>(
    'work offset',
    draw: (r) => _offsets[r.nextInt(_offsets.length)],
    write: (s, v) => _with(s, workOffset: (value: v)),
  ),
  MemoInput<_Facts, WorkEnvelope?>(
    'work envelope',
    draw: (r) => _envelopes[r.nextInt(_envelopes.length)],
    write: (s, v) => _with(s, envelope: (value: v)),
    absent: (value: null),
  ),
  MemoInput<_Facts, _Program?>(
    'program',
    draw: (r) => _programs[r.nextInt(_programs.length)],
    write: (s, v) => _with(s, program: (value: v)),
    absent: (value: null),
  ),
  MemoInput<_Facts, RunPhase>(
    'run phase',
    draw: (r) => RunPhase.values[r.nextInt(RunPhase.values.length)],
    write: (s, v) => _with(s, runPhase: v),
  ),
  MemoInput<_Facts, int>(
    'run cursor line',
    draw: (r) => r.nextInt(_cursorLines),
    write: (s, v) => _with(s, cursorLine: v),
  ),
  MemoInput<_Facts, bool>(
    'run time profile known',
    draw: (r) => r.nextBool(),
    write: (s, v) => _with(s, profiled: v),
  ),
  MemoInput<_Facts, int>(
    'feed override',
    draw: (r) => _overrides[r.nextInt(_overrides.length)],
    write: (s, v) => _with(s, feedOverride: v),
  ),
  MemoInput<_Facts, int>(
    'rapid override',
    draw: (r) => _overrides[r.nextInt(_overrides.length)],
    write: (s, v) => _with(s, rapidOverride: v),
  ),
];

/// Lines the run's cursor is drawn at, some past the end of the shorter
/// programs.
const _cursorLines = 5;

final _link = MemoLink<_Facts>(
  disconnect: (s) => _with(
    s,
    operational: false,
    position: (value: null),
    workOffset: (value: null),
    envelope: (value: null),
    runPhase: RunPhase.notRunning,
  ),
  reconnect: (s, r) => _with(
    s,
    operational: true,
    position: (value: _drawPosition(r)),
    envelope: (value: _envelopes.last),
    runPhase: r.nextBool() ? RunPhase.running : RunPhase.notRunning,
  ),
);

vm.Vector3? _vector(Point? point) =>
    point == null ? null : vm.Vector3(point.x, point.y, point.z);

/// The job envelope where the scene draws it: placed by the work offset,
/// and from the start for a program that reads its start.
BoundingBox? _placedJob(_Facts facts) {
  final path = facts.program?.path;
  if (path == null) return null;
  final offset = facts.workOffset ?? vm.Vector3.zero();
  final start = facts.runStart ?? facts.position;
  if (!path.dependsOnStartPosition || start == null) {
    return BoundingBox(
      minBounds: path.bounds.minBounds + offset,
      maxBounds: path.bounds.maxBounds + offset,
    );
  }

  return ToolpathEnvelopeClassification.placedBounds(
    path,
    wco: Point.xyz(offset.x, offset.y, offset.z),
    start: start,
  );
}

/// The framing target computed fresh from [facts], with the idle model's
/// bounds known or not.
FramingTarget _fresh(_Facts facts, {required bool modelKnown}) =>
    framingTargetOf(
      operational: facts.operational,
      machinePosition: _vector(facts.position),
      workEnvelope: facts.operational ? facts.envelope?.bounds : null,
      jobEnvelope: _placedJob(facts),
      runPhase: facts.runPhase,
      idleModelBounds: modelKnown ? _model : null,
      subjectLookahead: _lookahead(facts),
    );

/// The program's path ahead of the run's cursor, placed as the toolpath
/// is and timed by its profile.
List<FramingWaypoint> _lookahead(_Facts facts) {
  final program = facts.program;
  final line = facts.cursorLine;
  final profile = facts.profiled ? _profiles[program?.key.program] : null;
  if (program == null || line == null || profile == null) return const [];
  final offset = facts.workOffset ?? vm.Vector3.zero();
  final cursor = _cursorAt(program, line);
  // The tool's progress along the active move, as the toolpath shows it.
  final progress = toolpathProgressOf(
    cursor: cursor,
    path: program.path,
    machinePosition: _vector(facts.position),
    workOffset: facts.workOffset,
    startPosition: _vector(facts.runStart ?? facts.position),
    timedPath: null,
  ).cursor;
  final timedPath = timedPathAheadOf(
    path: program.path,
    profile: profile,
    motionIndex: line,
    reach: subjectLookaheadSpan,
    feedOverridePercent: facts.feedOverride,
    rapidOverridePercent: facts.rapidOverride,
  );
  if (timedPath == null) return const [];
  return subjectLookaheadOf(
    path: program.path,
    timedPath: timedPath,
    workOffset: offset,
    startPosition: _vector(facts.runStart ?? facts.position) ?? offset,
    elapsedQuanta: moveElapsedQuanta(
      timedPath: timedPath,
      fraction: (progress ?? 0) * cursor.totalMotionCommands - line,
    ),
  );
}

/// A scene manager fed by the facts a test applies.
class _Scene {
  _Scene() {
    manager = SceneManager(
      [patches],
      snapshots,
      camera,
      programs,
      const FakeLabelTextResolver(),
      modelBounds: reader,
    );
  }

  final patches = _Patches();
  final snapshots = _Snapshots();
  final camera = _MockCameraDirectorService();
  final programs = _Programs();
  final reader = _HeldReader();
  late final SceneManager manager;
  _Facts _applied = _none;

  /// Delivers what changed between the facts last applied and [facts],
  /// each through the input that carries it.
  void apply(_Facts facts) {
    final from = _applied;
    _applied = facts;
    if (from.operational != facts.operational ||
        from.envelope != facts.envelope) {
      snapshots.isOperational = facts.operational;
      patches.send(
        LifecyclePatch(
          isOperational: facts.operational,
          canJog: facts.operational,
          machineName: null,
          configuration: MachineConfigurationPatch(
            isOperational: facts.operational,
            configuration: null,
          ),
        ),
      );
      // The configuration's envelope reaches the scene on its own patch,
      // and describes the controller only while it is operational.
      patches.send(
        MachineConfigurationPatch(
          isOperational: facts.operational,
          configuration: null,
        ),
      );
      final envelope = facts.envelope;
      if (facts.operational && envelope != null) {
        manager.updateWorkEnvelope(envelope);
      }
    }
    if (from.position != facts.position ||
        from.workOffset != facts.workOffset) {
      patches.send(
        MachineCoordinatesPatch(
          machinePosition: facts.position,
          workCoordinateOffset: facts.workOffset,
        ),
      );
    }
    if (!identical(from.program, facts.program)) programs.show(facts.program);
    // The profile's owner answers on each read.
    snapshots.profiled = facts.profiled;
    snapshots
      ..feedOverridePercent = facts.feedOverride
      ..rapidOverridePercent = facts.rapidOverride;
    if (from.runPhase != facts.runPhase ||
        !identical(from.runStart, facts.runStart) ||
        from.cursorLine != facts.cursorLine ||
        !identical(from.program, facts.program)) {
      final program = facts.program;
      final line = facts.cursorLine;
      // A cursor indexes the moves of the program its run executes, so
      // it goes with the program loaded.
      final cursor = program == null || line == null
          ? null
          : _cursorAt(program, line);
      patches.send(
        ExecutionPatch(
          cursor: cursor,
          program: cursor == null ? null : program!.key.program,
          clearsProgress: _clearsProgress(facts.runPhase),
          runPhase: facts.runPhase,
          runStartPosition: facts.runStart,
        ),
      );
    }
  }
}

/// @spec §spec:framing-target — the scene publishes the target computed from its facts
/// @spec §spec:memoized-derivations — the published target equals a fresh computation
void main() {
  final scenes = <SceneManager>[];

  /// A scene that has composed its first categories, so its read of the
  /// idle model's bounds is under way.
  Future<_Scene> scene() async {
    final built = _Scene();
    scenes.add(built.manager);
    await pumpEventQueue();
    return built;
  }

  tearDown(() {
    for (final manager in scenes) {
      manager.dispose();
    }
    scenes.clear();
  });

  group('SceneManager framing target', () {
    test('frames the world origin until the idle model\'s bounds arrive, '
        'and the model once they do, with nothing else changing', () async {
      final idle = await scene();
      expect(idle.manager.framingTarget, _fresh(_none, modelKnown: false));
      expect(idle.manager.framingTarget.region?.center, vm.Vector3.zero());

      await idle.reader.answer(0);

      expect(idle.manager.framingTarget, FramingTarget(region: _model));
    });

    test('frames the work envelope and the tool when the idle model\'s '
        'bounds arrive after the machine became operational', () async {
      final connected = await scene();
      final position = Point.xyz(-50, -40, -5);
      connected.apply(
        _with(
          _none,
          operational: true,
          position: (value: position),
          envelope: (value: _envelopes.last),
        ),
      );

      await connected.reader.answer(0);

      expect(
        connected.manager.framingTarget,
        FramingTarget(
          region: _envelopes.last!.bounds,
          subject: _vector(position),
        ),
      );
    });

    test('returns to the idle model when the machine stops being '
        'operational', () async {
      final returned = await scene();
      await returned.reader.answer(0);
      returned.apply(
        _with(_none, operational: true, position: (value: Point.xyz(1, 2, 3))),
      );

      returned.apply(_none);
      await pumpEventQueue();

      expect(returned.manager.framingTarget, FramingTarget(region: _model));
    });

    test('follows every machine position report', () async {
      final jogging = await scene();
      jogging.apply(
        _with(_none, operational: true, position: (value: Point.xyz(0, 0, 0))),
      );

      for (var x = 1.0; x <= 3; x++) {
        jogging.apply(
          _with(
            _none,
            operational: true,
            position: (value: Point.xyz(-x, 0, 0)),
          ),
        );

        expect(jogging.manager.framingTarget.subject, vm.Vector3(-x, 0, 0));
      }
    });

    test('frames the job envelope where the work offset places it, and the '
        'tool alone while the program runs', () async {
      final loaded = await scene();
      final program = _programs.first;
      final offset = _offsets.last!;
      final position = Point.xyz(-150, -100, -10);
      var facts = _with(
        _none,
        operational: true,
        position: (value: position),
        workOffset: (value: offset),
        program: (value: program),
      );
      loaded.apply(facts);

      expect(
        loaded.manager.framingTarget,
        FramingTarget(
          region: BoundingBox(
            minBounds: program.path.bounds.minBounds + offset,
            maxBounds: program.path.bounds.maxBounds + offset,
          ),
          subject: _vector(position),
        ),
      );

      facts = _with(facts, runPhase: RunPhase.running);
      loaded.apply(facts);

      expect(
        loaded.manager.framingTarget,
        FramingTarget(subject: _vector(position)),
      );
    });

    /// @spec §spec:subject-framing — while a program runs, the tool's
    /// lookahead is its path ahead of the cursor, timed by its motion plan
    test('gives the running tool the program\'s timed path ahead of the '
        'cursor, once the run time profile is known', () async {
      final running = await scene();
      final offset = _offsets.last!;
      var facts = _with(
        _none,
        operational: true,
        position: (value: Point.xyz(-200, -150, -25)),
        workOffset: (value: offset),
        program: (value: _square),
        runPhase: RunPhase.running,
        cursorLine: 1,
      );
      running.apply(facts);
      expect(running.manager.framingTarget.lookahead, isEmpty);

      facts = _with(facts, profiled: true);
      running.apply(facts);
      final first = running.manager.framingTarget;
      expect(first.lookahead.first.position, vm.Vector3(10, 0, 5) + offset);
      // 10 mm at 600 mm/min ends a second after the move started.
      expect(first.lookahead.first.after, const Duration(seconds: 1));
      expect(first, _fresh(facts, modelKnown: false));
      expect(running.manager.framingTarget, same(first));

      facts = _with(facts, cursorLine: 2);
      running.apply(facts);
      final next = running.manager.framingTarget.lookahead;
      expect(next.first.position, vm.Vector3(10, 10, 5) + offset);
      expect(next, hasLength(first.lookahead.length - 1));
    });

    test('times the running tool\'s lookahead from where it stands on the '
        'active move', () async {
      final running = await scene();
      final offset = _offsets.last!;
      // Half way along the 1 s move from X0 to X10, in work coordinates.
      final halfWay = vm.Vector3(5, 0, 5) + offset;
      final facts = _with(
        _none,
        operational: true,
        position: (value: Point.xyz(halfWay.x, halfWay.y, halfWay.z)),
        workOffset: (value: offset),
        program: (value: _square),
        runPhase: RunPhase.running,
        cursorLine: 1,
        profiled: true,
      );
      running.apply(facts);

      final lookahead = running.manager.framingTarget.lookahead;
      expect(lookahead.first.after, const Duration(milliseconds: 500));
      expect(lookahead[1].after, const Duration(milliseconds: 1500));
      expect(running.manager.framingTarget, _fresh(facts, modelKnown: false));
    });

    /// @spec §spec:machine-aware-toolpath-visualization — the timed path
    /// ahead of the cursor runs at the live overrides
    test('times the running tool\'s lookahead again when the feed override '
        'changes', () async {
      final running = await scene();
      final offset = _offsets.last!;
      var facts = _with(
        _none,
        operational: true,
        position: (value: Point.xyz(-200, -150, -25)),
        workOffset: (value: offset),
        program: (value: _square),
        runPhase: RunPhase.running,
        cursorLine: 1,
        profiled: true,
      );
      running.apply(facts);
      final full = running.manager.framingTarget;

      facts = _with(facts, feedOverride: 50);
      running.apply(facts);
      final half = running.manager.framingTarget;

      expect(half, isNot(same(full)));
      // Each 1 s feed move takes 2 s at 50 %.
      expect(half.lookahead.first.after, const Duration(seconds: 2));
      expect(half.lookahead, hasLength(full.lookahead.length));
      for (final (i, waypoint) in half.lookahead.indexed) {
        expect(waypoint.after, full.lookahead[i].after * 2);
      }
      expect(half, _fresh(facts, modelKnown: false));
    });

    test('gives no lookahead when the run executes another program than '
        'the one drawn', () async {
      final running = await scene();
      final facts = _with(
        _none,
        operational: true,
        position: (value: Point.xyz(0, 0, 5)),
        program: (value: _square),
        runPhase: RunPhase.running,
        profiled: true,
      );
      running.apply(facts);
      // Another program with as many moves, which the owner times too.
      final other = _Program(
        'other.nc',
        'G0 X0 Y0 Z5\nG1 X90 F600\nG1 Y90\nG1 X0\nG1 Y0',
      );
      _profiles[other.key.program] = ExecutionTimeEstimator().buildProfile(
        other.path.motionCommands,
        rapidRateMmPerMin: _rapidRate,
      );
      addTearDown(() => _profiles.remove(other.key.program));

      running.patches.send(
        ExecutionPatch(
          cursor: _cursorAt(other, 1),
          program: other.key.program,
          clearsProgress: false,
          runPhase: RunPhase.running,
        ),
      );

      expect(running.manager.framingTarget.lookahead, isEmpty);
    });

    test('reads no run time profile while no run is under way', () async {
      final stopped = await scene();
      stopped.apply(
        _with(
          _none,
          operational: true,
          position: (value: Point.xyz(0, 0, 5)),
          program: (value: _square),
          runPhase: RunPhase.running,
          cursorLine: 1,
          profiled: true,
        ),
      );
      // An interrupted run keeps its cursor, so the operator sees where it
      // stopped.
      stopped.patches.send(
        const ExecutionPatch(
          cursor: null,
          clearsProgress: false,
          runPhase: RunPhase.interrupted,
        ),
      );
      stopped.snapshots.profileReads = 0;

      expect(stopped.manager.framingTarget.lookahead, isEmpty);
      expect(stopped.snapshots.profileReads, 0);
    });

    test('reads the held target while no fact changes, and computes again '
        'only when one does', () async {
      final still = await scene();
      final position = Point.xyz(-20, -30, -4);
      final facts = _with(
        _none,
        operational: true,
        position: (value: position),
        program: (value: _programs.first),
      );
      still.apply(facts);

      final first = still.manager.framingTarget;
      expect(still.manager.framingTarget, same(first));

      // A report of the position the machine already stands at changes no
      // fact the target reads.
      still.patches.send(
        MachineCoordinatesPatch(
          machinePosition: Point.xyz(position.x, position.y, position.z),
          workCoordinateOffset: null,
        ),
      );
      expect(still.manager.framingTarget, same(first));

      still.apply(_with(facts, position: (value: Point.xyz(-21, -30, -4))));
      expect(still.manager.framingTarget, isNot(same(first)));
    });

    test('starts no read of the idle model\'s bounds: the scene composing '
        'the model starts it', () {
      final built = _Scene();
      scenes.add(built.manager);

      // The scene composes its first categories in a microtask, so this
      // read comes before any compose.
      expect(built.manager.framingTarget, _fresh(_none, modelKnown: false));

      expect(built.reader.reads, 0);
    });

    test('starts no read of the idle model\'s bounds while a machine is '
        'operational', () async {
      final built = _Scene();
      scenes.add(built.manager);
      built.apply(
        _with(_none, operational: true, position: (value: Point.xyz(1, 2, 3))),
      );
      await pumpEventQueue();

      expect(built.manager.framingTarget.subject, vm.Vector3(1, 2, 3));
      expect(built.reader.reads, 0);
    });

    test('sets nothing on the camera', () async {
      final idle = await scene();
      idle.manager.registerBackend(_Backend());
      await pumpEventQueue();

      expect(idle.manager.framingTarget, _fresh(_none, modelKnown: false));

      // The model reaches the renderer once its bounds settle.
      await idle.reader.answer(0);

      expect(idle.manager.framingTarget, FramingTarget(region: _model));
      verifyZeroInteractions(idle.camera);
    });

    for (final modelKnown in [true, false]) {
      test('matches a target computed fresh from the lifecycle, the '
          'machine position, the work offset, the work envelope, the '
          'program, the run phase, the run\'s cursor and the run time '
          'profile, with the idle model\'s bounds '
          '${modelKnown ? 'read' : 'not yet read'}', () async {
        final followed = await scene();
        if (modelKnown) await followed.reader.answer(0);

        checkMemoEquivalence<_Facts, FramingTarget>(
          seed: modelKnown ? 23 : 29,
          initial: _none,
          inputs: _inputs,
          link: _link,
          memo: (s) {
            followed.apply(s);
            return followed.manager.framingTarget;
          },
          fresh: (s) => _fresh(s, modelKnown: modelKnown),
        );
      });
    }

    test('matches a target computed fresh from the final facts when the '
        'idle model\'s bounds arrive at any point among the other '
        'changes', () async {
      // Once an answer is kept, the bounds stay known, so many short runs
      // from a new scene cover the answers that come before it.
      const runs = 30;
      const steps = 30;
      const firstSeed = 31;
      for (var seed = firstSeed; seed < firstSeed + runs; seed++) {
        await _followRun(await scene(), Random(seed), steps: steps);
      }
    });
  });
}

/// A renderer that takes every category.
class _Backend extends Mock implements CncSceneRendererBackend {
  @override
  Future<void> updateCategory(String name, SceneCategory? category) async {}
}

/// Applies [steps] random changes of the facts to [followed], with the
/// answer to its read arriving among them, and checks the published
/// target against a fresh computation after each.
Future<void> _followRun(
  _Scene followed,
  Random random, {
  required int steps,
}) async {
  final reader = followed.reader;
  var facts = _none;
  var modelKnown = false;

  // Each input changing or going absent, and the link closing or
  // opening, with even odds.
  final changes = <_Facts Function(_Facts facts)>[
    (f) => _with(f, operational: random.nextBool()),
    (f) => _with(f, position: (value: _drawPosition(random))),
    (f) => _with(f, position: (value: null)),
    (f) => _with(
      f,
      workOffset: (value: _offsets[random.nextInt(_offsets.length)]),
    ),
    (f) => _with(
      f,
      envelope: (value: _envelopes[random.nextInt(_envelopes.length)]),
    ),
    (f) =>
        _with(f, program: (value: _programs[random.nextInt(_programs.length)])),
    (f) => _with(f, program: (value: null)),
    (f) => _with(
      f,
      runPhase: RunPhase.values[random.nextInt(RunPhase.values.length)],
    ),
    _link.disconnect,
    (f) => _link.reconnect(f, random),
  ];

  void check(String change) => expect(
    followed.manager.framingTarget,
    _fresh(facts, modelKnown: modelKnown),
    reason: 'after $change',
  );

  check('the first compose');
  for (var step = 0; step < steps; step++) {
    // The answer arrives before one change in four, so it lands at any
    // point among them, whether or not the scene composes the model then.
    if (reader.pending.isNotEmpty && random.nextInt(_changesPerAnswer) == 0) {
      await reader.answer(0);
      modelKnown = true;
      check('the answer to the model\'s read');
    }
    facts = changes[random.nextInt(changes.length)](facts);
    followed.apply(facts);
    await pumpEventQueue();
    check('change $step ($facts)');
  }

  // The model returns to the scene, and its read answers.
  facts = _none;
  followed.apply(facts);
  await pumpEventQueue();
  while (reader.pending.isNotEmpty) {
    await reader.answer(0);
    modelKnown = true;
  }
  check('the model returned');

  expect(followed.manager.framingTarget, FramingTarget(region: _model));
  expect(reader.reads, 1, reason: 'the scene reads the model once');
  // The scene publishes the target and sets nothing on the camera but the
  // operator's side, which no change here moves.
  verifyZeroInteractions(followed.camera);
}

/// Changes of the facts per answer to a read, on average.
const _changesPerAnswer = 4;
