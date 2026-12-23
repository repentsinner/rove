import 'dart:async';

import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../services/scene_manager_harness.dart';

class _MockCameraDirectorService extends Mock
    implements CameraDirectorService {}

/// A processor whose current program the test replaces, as selecting
/// another file does.
class _Programs extends Mock implements GCodeProcessingService {
  final _events = StreamController<GCodeProcessingEvent>.broadcast(sync: true);

  GCodeParseKey? _key;
  GCodePath? _path;

  /// Makes [program] the processor's parse and announces it.
  void show(GCodeFile program) {
    final key = GCodeParseKey(
      program: program,
      startDistanceMode: .absolute,
      startUnits: .millimeters,
    );
    final path = GCodeParser().parseString(program.content);
    _key = key;
    _path = path;
    _events.add(GCodeProcessingCompleted(path, key: key));
  }

  /// Announces a parse of [program] that has not finished.
  void startParsing(GCodeFile program) => _events.add(
    GCodeProcessingParsing(
      GCodeParseKey(
        program: program,
        startDistanceMode: .absolute,
        startUnits: .millimeters,
      ),
    ),
  );

  @override
  GCodeParseKey? get currentParseKey => _key;

  @override
  Stream<GCodeProcessingEvent> get events => _events.stream;

  @override
  bool get hasValidFile => false;

  @override
  GCodePath? get currentParsedData => _path;
}

class _Snapshots implements SceneSnapshots {
  /// The run time profile of every program.
  ExecutionTimeProfile? profile = _profile;

  /// The feed override the controller last reported.
  int feed = fullOverridePercent;

  @override
  ExecutionTimeProfile? timeProfileFor(GCodeFile? program) => profile;

  @override
  int get feedOverridePercent => feed;

  @override
  int get rapidOverridePercent => fullOverridePercent;

  @override
  bool get isOperational => false;

  @override
  String? get wcsLabel => 'G54';

  @override
  Map<String, ClearanceRoute> get currentRoutes => const {};

  @override
  List<Destination>? get destinations => null;
}

/// An input source the test pushes patches through.
class _Patches implements SceneInputContributor {
  void Function(ScenePatch patch)? _onPatch;

  @override
  void attach(void Function(ScenePatch patch) onPatch) => _onPatch = onPatch;

  void push(ScenePatch patch) => _onPatch!(patch);

  @override
  void dispose() {}
}

/// Records the progress the scene gives each toolpath category.
class _RecordingBackend extends Mock implements CncSceneRendererBackend {
  final Map<String, ({double? cursor, double? windowEnd})> progress = {};

  @override
  Future<void> updateCategory(String name, SceneCategory? category) async {}

  @override
  void setCategoryTransform(String name, vm.Matrix4 transform) {}

  @override
  void setCategoryProgress(
    String name,
    double? cursor, {
    double? windowEnd,
    SceneColor? windowGlow,
  }) => progress[name] = (cursor: cursor, windowEnd: windowEnd);

  /// The newest text the scene gave each callout, by callout id.
  final Map<String, String> calloutTexts = {};

  @override
  void updateCalloutText(String calloutId, String text) =>
      calloutTexts[calloutId] = text;
}

/// Two moves along X, one per line: from 0 to 10 and from 10 to 20.
final _alongX = GCodeFile(
  filename: 'along_x.nc',
  content: 'G90 G1 X10 F600\nG1 X20\n',
);

/// The copy of [_alongX] the controller opens for a run Rove uploads.
final _controllersCopy = GCodeFile(
  filename: 'rove/${_alongX.filename}',
  content: _alongX.content,
  path: '/home/cnc/nc_files/rove/${_alongX.filename}',
  controllerPath: '/home/cnc/nc_files/rove/${_alongX.filename}',
);

/// Another program, selected after a run of [_alongX] ended.
final _other = GCodeFile(filename: 'other.nc', content: 'G90 G1 Y5 F600\n');

/// Six pauses at X10, on file lines 2 to 7, between two moves.
final _pausesAtOnePoint = GCodeFile(
  filename: 'pauses.nc',
  content: 'G90 G1 X10 F600\nM0\nM0\nM0\nM0\nM0\nM0\nG1 X20\n',
);

/// The id of the stack of [_pausesAtOnePoint]'s callouts: its first pause's.
const _pauseStackId = 'poi_callout_pause_0_L2';

/// The cursor of a run of [_alongX] at file line [line].
ExecutionCursor _cursorAt(int line) => ExecutionCursor(
  programLines: const [],
  activeLineIndex: line,
  commandToMotionIndex: const {0: 0, 1: 1},
  totalMotionCommands: 2,
);

/// A profile of [_alongX] whose first move takes one lookahead horizon
/// and whose second, long move takes four.
final _profile = ExecutionTimeProfile(
  totalTime: toolpathLookaheadHorizon * 5,
  cumulativeTimeAtLine: [
    toolpathLookaheadHorizon,
    toolpathLookaheadHorizon * 5,
  ],
);

/// A feed override that halves the programmed feed, in percent.
const _halfFeed = 50;

const _tolerance = 1e-9;

/// @spec §spec:derived-state — the toolpath's execution progress is a
/// function of the cursor, the program, the machine position, the work
/// offset and the timed path ahead, read as the scene draws
void main() {
  late _Patches patches;
  late _Programs programs;
  late _RecordingBackend backend;
  late SceneManager manager;
  late _Snapshots snapshots;

  setUp(() async {
    patches = _Patches();
    programs = _Programs();
    backend = _RecordingBackend();
    snapshots = _Snapshots();
    manager = SceneManager(
      [patches],
      snapshots,
      _MockCameraDirectorService(),
      programs,
      const FakeLabelTextResolver(),
    );
    addTearDown(manager.dispose);
    await Future<void>.delayed(Duration.zero);
    manager.registerBackend(backend);
    programs.show(_alongX);
  });

  void moveTo(double x) => patches.push(
    MachineCoordinatesPatch(
      machinePosition: Point.xyz(x, 0, 0),
      workCoordinateOffset: vm.Vector3.zero(),
    ),
  );

  void runAt(int line) => patches.push(
    ExecutionPatch(
      cursor: _cursorAt(line),
      clearsProgress: false,
      runPhase: RunPhase.running,
      program: _alongX,
    ),
  );

  test('a position report moves the lookahead window with the cursor', () {
    moveTo(10);
    runAt(1);
    expect(manager.toolpathProgress.cursor, closeTo(0.5, _tolerance));
    // The horizon covers a quarter of the long second move.
    expect(manager.toolpathProgress.windowEnd, closeTo(0.625, _tolerance));

    moveTo(15);

    // Halfway along the second of two moves, the window ends three
    // quarters of the way along it.
    expect(manager.toolpathProgress.cursor, closeTo(0.75, _tolerance));
    expect(manager.toolpathProgress.windowEnd, closeTo(0.875, _tolerance));
  });

  test('a feed override of 50 % halves how far the window reaches', () {
    moveTo(15);
    runAt(1);
    final atFullFeed = manager.toolpathProgress;

    snapshots.feed = _halfFeed;
    final atHalfFeed = manager.toolpathProgress;

    expect(
      atHalfFeed.windowEnd! - atHalfFeed.cursor!,
      closeTo((atFullFeed.windowEnd! - atFullFeed.cursor!) / 2, _tolerance),
    );
  });

  test('a frame gives each toolpath category the progress', () {
    moveTo(10);
    runAt(1);
    moveTo(15);

    manager.prepareFrame();

    final drawn = backend.progress['gcode'];
    expect(drawn?.cursor, closeTo(0.75, _tolerance));
    expect(drawn?.windowEnd, closeTo(0.875, _tolerance));
  });

  test('a program with no run time estimate draws no window', () {
    snapshots.profile = null;
    moveTo(15);
    runAt(1);

    expect(manager.toolpathProgress.cursor, closeTo(0.75, _tolerance));
    expect(manager.toolpathProgress.windowEnd, isNull);
  });

  test('a run that ends in an alarm keeps its progress on its program', () {
    moveTo(15);
    runAt(1);
    patches.push(
      ExecutionPatch(
        cursor: null,
        clearsProgress: false,
        runPhase: RunPhase.ended,
        program: _alongX,
      ),
    );

    expect(manager.toolpathProgress.cursor, closeTo(0.75, _tolerance));
  });

  test('another program selected after an alarm shows no progress', () {
    moveTo(15);
    runAt(1);
    patches.push(
      ExecutionPatch(
        cursor: null,
        clearsProgress: false,
        runPhase: RunPhase.ended,
        program: _alongX,
      ),
    );

    programs.show(_other);

    expect(manager.toolpathProgress.cursor, isNull);
    expect(manager.toolpathProgress.windowEnd, isNull);
    expect(backend.progress['gcode'], (cursor: null, windowEnd: null));
  });

  test('a run that stops clears the progress', () {
    moveTo(15);
    runAt(1);
    patches.push(
      ExecutionPatch(
        cursor: null,
        clearsProgress: true,
        runPhase: RunPhase.ended,
        program: _alongX,
      ),
    );

    expect(manager.toolpathProgress.cursor, isNull);
    expect(manager.toolpathProgress.windowEnd, isNull);
  });
  test('a run of the copy the controller opened moves the cursor', () {
    // The controller opens its own copy of the program the operator chose,
    // and the selection follows the controller's copy.
    programs.show(_controllersCopy);
    moveTo(15);
    runAt(1);

    expect(manager.toolpathProgress.cursor, closeTo(0.75, _tolerance));
  });

  // The selection follows the controller's copy partway into the run. The
  // scene draws the same program meanwhile, so the cursor stays on the move
  // rather than counting it done until the copy's parse ends.
  test("the cursor stays on the move while the controller's copy parses", () {
    moveTo(15);
    runAt(1);

    programs.startParsing(_controllersCopy);

    expect(manager.toolpathProgress.cursor, closeTo(0.75, _tolerance));
  });

  /// @spec §spec:coincident-callouts — an elided stack's window follows
  /// the execution cursor
  group('callout stack window', () {
    void runPausesAt(int lineIndex) => patches.push(
      ExecutionPatch(
        cursor: _cursorAt(lineIndex),
        clearsProgress: false,
        runPhase: RunPhase.running,
        program: _pausesAtOnePoint,
      ),
    );

    setUp(() => programs.show(_pausesAtOnePoint));

    test('a frame shows the pauses at or after the executing line', () {
      // 0-based index 3 is file line 4.
      runPausesAt(3);

      manager.prepareFrame();

      expect(
        backend.calloutTexts[_pauseStackId],
        'Pause (L4)\nPause (L5)\nPause (L6)\n+3 more',
      );
    });

    test('a run past every pause shows the last pauses', () {
      runPausesAt(7);

      manager.prepareFrame();

      expect(
        backend.calloutTexts[_pauseStackId],
        'Pause (L5)\nPause (L6)\nPause (L7)\n+3 more',
      );
    });
  });
}
