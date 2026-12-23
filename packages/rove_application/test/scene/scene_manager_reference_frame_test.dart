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

/// A processor that has parsed [text] in the power-on modes.
class _LoadedProgram extends Mock implements GCodeProcessingService {
  _LoadedProgram(String text)
    : _key = GCodeParseKey(
        program: GCodeFile(filename: 'program.nc', content: text),
        startDistanceMode: .absolute,
        startUnits: .millimeters,
      ),
      _program = GCodeParser().parseString(text);

  final GCodeParseKey _key;
  final GCodePath _program;

  /// The program the scene hands the renderer for this parse.
  ToolpathProgram get toolpathProgram => ToolpathProgram(
    text: _key.program.content,
    startDistanceMode: _key.startDistanceMode,
    startUnits: _key.startUnits,
  );

  @override
  GCodeParseKey? get currentParseKey => _key;

  @override
  Stream<GCodeProcessingEvent> get events => const Stream.empty();

  @override
  bool get hasValidFile => true;

  @override
  GCodePath? get currentParsedData => _program;
}

/// A loaded program the test can clear, as closing the file does.
class _ClearableProgram extends _LoadedProgram {
  _ClearableProgram(super.text);

  final _events = StreamController<GCodeProcessingEvent>.broadcast();

  void clear() => _events.add(GCodeProcessingCleared(_key.program));

  @override
  Stream<GCodeProcessingEvent> get events => _events.stream;
}

/// Values of a link that is not operational, with the destinations the
/// test offers.
class _Snapshots implements SceneSnapshots {
  @override
  ExecutionTimeProfile? timeProfileFor(GCodeFile? program) => null;

  @override
  int get feedOverridePercent => fullOverridePercent;

  @override
  int get rapidOverridePercent => fullOverridePercent;

  @override
  bool get isOperational => false;

  @override
  String? get wcsLabel => 'G54';

  @override
  List<Destination>? destinations;

  @override
  Map<String, ClearanceRoute> get currentRoutes => const {};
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

/// Records what the scene manager asks of the renderer.
class _RecordingBackend extends Mock implements CncSceneRendererBackend {
  final List<String> rebuilt = [];
  final List<String> recolored = [];
  final Map<String, List<vm.Matrix4>> transforms = {};
  final Map<String, SceneCategory?> categories = {};

  void clear() {
    rebuilt.clear();
    recolored.clear();
    transforms.clear();
  }

  /// The translation of each transform set on [name], in order.
  List<vm.Vector3> translationsOf(String name) => [
    for (final transform in transforms[name] ?? const <vm.Matrix4>[])
      transform.getTranslation(),
  ];

  /// Expects each program-frame category placed at [translations].
  void expectProgramAt(List<vm.Vector3> translations) {
    expect(translationsOf('gcode'), translations);
    expect(translationsOf('jobEnvelope'), translations);
  }

  @override
  Future<void> updateCategory(String name, SceneCategory? category) async {
    rebuilt.add(name);
    categories[name] = category;
  }

  @override
  Future<void> recolorCategory(String name, SceneCategory category) async {
    recolored.add(name);
    categories[name] = category;
  }

  @override
  void setCategoryTransform(String name, vm.Matrix4 transform) =>
      (transforms[name] ??= []).add(transform.clone());
}

final _machineHome = MachineDestination(
  kind: MachineDestinationKind.machineHome,
  label: 'Machine Home',
  coordinates: Point.xyz(0, 0, 0),
);

void main() {
  /// @spec §spec:reference-frame-transforms — a work-offset change moves the program's geometry instead of rebuilding it
  group('SceneManager reference frames', () {
    late _Patches patches;
    late _Snapshots snapshots;
    late _RecordingBackend backend;
    late SceneManager manager;

    setUp(() async {
      final program = _LoadedProgram(
        'G0 X0 Y0 Z5\nG1 Z-1 F300\nG1 X10 Y0\nM0\nG2 X20 Y0 I5 J0\nG1 X20 Y10\n',
      );
      patches = _Patches();
      snapshots = _Snapshots();
      backend = _RecordingBackend();
      manager = SceneManager(
        [patches],
        snapshots,
        _MockCameraDirectorService(),
        program,
        const FakeLabelTextResolver(),
      );
      await Future<void>.delayed(Duration.zero);
      manager
        ..updateWorkCoordinateOffset(vm.Vector3(-100, -50, -20))
        ..registerBackend(backend);
    });

    tearDown(() => manager.dispose());

    test('the program frame is placed at the work offset', () {
      backend.expectProgramAt([vm.Vector3(-100, -50, -20)]);
    });

    test('only the program-frame categories move with the work offset', () {
      expect(
        backend.transforms.keys,
        unorderedEquals(['gcode', 'jobEnvelope']),
      );
    });

    test('a work-offset change rebuilds no program geometry', () {
      backend.clear();

      manager.updateWorkCoordinateOffset(vm.Vector3(-120, -60, -25));

      expect(backend.rebuilt, isNot(contains('gcode')));
      expect(backend.rebuilt, isNot(contains('jobEnvelope')));
      backend.expectProgramAt([vm.Vector3(-120, -60, -25)]);
    });

    test('losing the work offset recolors only the job envelope', () {
      backend.clear();

      manager.updateWorkCoordinateOffset(null);

      expect(backend.rebuilt, isNot(contains('gcode')));
      expect(backend.rebuilt, contains('jobEnvelope'));
      backend.expectProgramAt([vm.Vector3.zero()]);
    });

    test('new violations rewrite toolpath colors in place', () {
      backend.clear();

      patches.push(
        const ValidationPatch(
          envelopeStatus: EnvelopeStatus.violation,
          violatingMotionIndices: {2},
        ),
      );

      expect(backend.recolored, ['gcode']);
      expect(backend.rebuilt, ['jobEnvelope']);
    });

    test('a recolor reuses the points of interest already built', () {
      final built = backend.categories['gcode']!;
      expect(built.elements, isNotEmpty);
      backend.clear();

      patches.push(
        const ValidationPatch(
          envelopeStatus: EnvelopeStatus.violation,
          violatingMotionIndices: {2},
        ),
      );

      final recolored = backend.categories['gcode']!;
      expect(_pointsOfInterest(recolored), _pointsOfInterest(built));
      expect(recolored.toolpath?.program, same(built.toolpath?.program));
      expect(recolored.toolpath?.violatingMotionIndices, {2});
    });

    test('a destination change leaves the program untouched', () {
      final built = backend.categories['gcode']!;
      backend.clear();

      snapshots.destinations = [_machineHome];
      patches
        ..push(const RoutesPatch())
        ..push(
          const ValidationPatch(
            envelopeStatus: EnvelopeStatus.violation,
            violatingMotionIndices: {2},
          ),
        );

      expect(backend.rebuilt, isNot(contains('gcode')));
      final recolored = backend.categories['gcode']!;
      expect(_pointsOfInterest(recolored), _pointsOfInterest(built));
    });
  });

  /// @spec §spec:reference-frame-transforms — the home-return travel is rebuilt with the destinations it ends at
  group('SceneManager home-return travel', () {
    late SceneManager manager;
    late _RecordingBackend backend;

    /// The home-return category's travel lines, by id.
    Map<String, LinePrimitive> travel() => {
      for (final element
          in backend
                  .categories[CncSceneDescription.homeReturnCategoryName]
                  ?.elements ??
              const <SceneElement>[])
        if (element case PrimitiveElement(
          primitive: final LinePrimitive line,
          :final id?,
        ))
          id: line,
    };

    List<String> travelIds() => travel().keys.toList();

    late _Patches patches;
    late _Snapshots snapshots;

    /// The route owner offers [destinations], then notifies.
    void offer(List<Destination> destinations) {
      snapshots.destinations = destinations;
      patches.push(const RoutesPatch());
    }

    setUp(() async {
      final program = _LoadedProgram(
        'G0 X0 Y0 Z5\nG1 Z-1 F300\nG1 X10 Y0\nG28 Z10\n',
      );
      patches = _Patches();
      snapshots = _Snapshots();
      backend = _RecordingBackend();
      manager = SceneManager(
        [patches],
        snapshots,
        _MockCameraDirectorService(),
        program,
        const FakeLabelTextResolver(),
      );
      await Future<void>.delayed(Duration.zero);
      manager
        ..updateWorkCoordinateOffset(vm.Vector3(-100, -50, -20))
        ..registerBackend(backend);
    });

    tearDown(() => manager.dispose());

    test('destinations arriving after the program draw the whole travel', () {
      expect(travelIds(), isEmpty);

      offer([_machineHome]);

      expect(travelIds(), hasLength(2));
      expect(travelIds().where((id) => id.contains('travel_phase1')), [
        isNotNull,
      ]);
      expect(travelIds().where((id) => id.contains('travel_phase2')), [
        isNotNull,
      ]);
    });

    test('a work-offset change moves the whole travel', () {
      offer([_machineHome]);
      LinePrimitive phase1() => travel().entries
          .firstWhere((e) => e.key.contains('travel_phase1'))
          .value;
      final before = phase1().start;

      manager.updateWorkCoordinateOffset(vm.Vector3(-90, -50, -20));

      expect(phase1().start.x - before.x, closeTo(10, 1e-9));
    });
  });

  /// @spec §spec:reference-frame-transforms — the toolpath is drawn as one category per frame
  group('SceneManager toolpath frames', () {
    late SceneManager manager;
    late _RecordingBackend backend;

    /// The lines of the category [name], start to end.
    List<(vm.Vector3, vm.Vector3)> lines(String name) => [
      for (final element
          in backend.categories[name]?.elements ?? const <SceneElement>[])
        if (element case PrimitiveElement(primitive: final LinePrimitive line))
          (line.start, line.end),
    ];

    Future<void> load(String program) async {
      backend = _RecordingBackend();
      manager = SceneManager(
        const [],
        _Snapshots(),
        _MockCameraDirectorService(),
        _LoadedProgram(program),
        const FakeLabelTextResolver(),
      );
      addTearDown(manager.dispose);
      await Future<void>.delayed(Duration.zero);
      manager
        ..updateWorkCoordinateOffset(vm.Vector3(-100, -50, -20))
        ..registerBackend(backend);
    }

    test('a G53 park move is drawn at the machine position', () async {
      await load('G0 X10 Y10 Z5\nG53 G0 Z0\n');

      expect(lines(CncSceneDescription.gcodeSpanCategoryName), [
        (vm.Vector3(-90, -40, -15), vm.Vector3(-90, -40, 0)),
      ]);
    });

    test(
      'a work-offset change moves the work category, not the machine one',
      () async {
        await load('G53 G0 X0 Y0 Z0\nG53 G0 X100\nG0 X10 Y10 Z5\nG1 X20\n');
        final machine = lines(CncSceneDescription.gcodeMachineCategoryName);
        expect(machine, [(vm.Vector3(0, 0, 0), vm.Vector3(100, 0, 0))]);
        backend.clear();

        manager.updateWorkCoordinateOffset(vm.Vector3(-90, -50, -20));

        backend.expectProgramAt([vm.Vector3(-90, -50, -20)]);
        expect(backend.rebuilt, isNot(contains('gcode')));
        expect(
          backend.rebuilt,
          isNot(contains(CncSceneDescription.gcodeMachineCategoryName)),
        );
        expect(lines(CncSceneDescription.gcodeMachineCategoryName), machine);
        expect(lines(CncSceneDescription.gcodeSpanCategoryName), [
          (vm.Vector3(100, 0, 0), vm.Vector3(-80, -40, -15)),
        ]);
      },
    );

    test('a G90, G53, G90 sequence draws its cross-frame segments in machine '
        'coordinates', () async {
      await load('G90 G0 X10 Y10 Z5\nG53 G0 Z0\nG90 G0 X20 Y20 Z5\n');

      expect(lines(CncSceneDescription.gcodeSpanCategoryName), [
        (vm.Vector3(-90, -40, -15), vm.Vector3(-90, -40, 0)),
        (vm.Vector3(-90, -40, 0), vm.Vector3(-80, -30, -15)),
      ]);
      expect(
        backend.categories[CncSceneDescription.gcodeMachineCategoryName],
        isNull,
      );
    });

    test('a probe leaves no line to its unknown end', () async {
      await load('G0 X1 Y1 Z1\nG38.2 Z-9\nG0 X5\nG53 G0 Z0\n');

      expect(lines(CncSceneDescription.gcodeSpanCategoryName), isEmpty);
      expect(lines(CncSceneDescription.gcodeMachineCategoryName), isEmpty);
    });

    test('a program in one frame draws no other frame category', () async {
      await load('G0 X0 Y0\nG1 X10 Y0 F300\n');

      expect(
        backend.rebuilt,
        isNot(contains(CncSceneDescription.gcodeSpanCategoryName)),
      );
      expect(
        backend.rebuilt,
        isNot(contains(CncSceneDescription.gcodeMachineCategoryName)),
      );
    });
  });

  /// @spec §spec:reference-frame-transforms — each frame signature of the toolpath is placed by its own per-axis translation
  group('SceneManager frame-signature toolpath', () {
    const startName = 'gcode:s,s,s';
    final workOffset = vm.Vector3(-100, -50, -20);
    final start = Point.xyz(-150, -150, -10);
    final jogged = Point.xyz(-140, -145, -10);
    late _Patches patches;
    late SceneManager manager;
    late _RecordingBackend backend;

    List<(vm.Vector3, vm.Vector3)> lines(String name) => [
      for (final element
          in backend.categories[name]?.elements ?? const <SceneElement>[])
        if (element case PrimitiveElement(primitive: final LinePrimitive line))
          (line.start, line.end),
    ];

    /// The lines the renderer's worker builds from the category's source.
    List<(vm.Vector3, vm.Vector3)> toolpathLines(String name) {
      final source = backend.categories[name]!.toolpath!;

      return [
        for (final line in source.buildSegments(source.program.parse()))
          (line.start, line.end),
      ];
    }

    Iterable<String> signatureNames(Iterable<String> names) =>
        names.where((name) => name.startsWith('gcode:'));

    /// The corners of the job envelope's box, in program coordinates.
    (vm.Vector3, vm.Vector3) jobEnvelopeBox() {
      final ends = [
        for (final element
            in backend
                .categories[CncSceneDescription.jobEnvelopeCategoryName]!
                .elements)
          if (element case PrimitiveElement(
            primitive: final LinePrimitive line,
            :final id?,
          ) when id.startsWith('toolpath_bbox')) ...[
            line.start,
            line.end,
          ],
      ];
      final low = vm.Vector3.copy(ends.first);
      final high = vm.Vector3.copy(ends.first);
      for (final end in ends) {
        vm.Vector3.min(low, end, low);
        vm.Vector3.max(high, end, high);
      }

      return (low, high);
    }

    vm.Vector3 at(Point p) => vm.Vector3(p.x, p.y, p.z);

    void moveTo(Point position) => patches.push(
      MachineCoordinatesPatch(
        machinePosition: position,
        workCoordinateOffset: workOffset,
      ),
    );

    Future<void> load(String program) async {
      patches = _Patches();
      backend = _RecordingBackend();
      manager = SceneManager(
        [patches],
        _Snapshots(),
        _MockCameraDirectorService(),
        _LoadedProgram(program),
        const FakeLabelTextResolver(),
      );
      addTearDown(manager.dispose);
      await Future<void>.delayed(Duration.zero);
      manager
        ..updateWorkCoordinateOffset(workOffset)
        ..registerBackend(backend);
      moveTo(start);
    }

    const square = 'G91\nG1 X5 F600\nG1 Y5\nG1 X-5\nG1 Y-5\nG90\n';

    test(
      'a G91 square is one start-relative category that follows a jog',
      () async {
        await load(square);
        expect(signatureNames(backend.categories.keys), [startName]);
        expect(toolpathLines(startName), [
          (vm.Vector3(5, 0, 0), vm.Vector3(5, 5, 0)),
          (vm.Vector3(5, 5, 0), vm.Vector3(0, 5, 0)),
          (vm.Vector3(0, 5, 0), vm.Vector3(0, 0, 0)),
        ]);
        expect(backend.translationsOf(startName).last, at(start));
        backend.clear();

        moveTo(jogged);

        expect(backend.translationsOf(startName), [at(jogged)]);
        expect(backend.rebuilt, isNot(contains(startName)));
        expect(backend.rebuilt, isNot(contains('gcode')));
      },
    );

    test('holds the run start position during a run', () async {
      await load(square);
      patches.push(
        ExecutionPatch(
          cursor: null,
          clearsProgress: false,
          runPhase: RunPhase.running,
          runStartPosition: start,
        ),
      );
      backend.clear();

      moveTo(jogged);

      expect(backend.translationsOf(startName), isEmpty);
      patches.push(
        const ExecutionPatch(
          cursor: null,
          clearsProgress: true,
          runPhase: RunPhase.ended,
        ),
      );
      expect(backend.translationsOf(startName), [at(jogged)]);
    });

    test('a 2D program follows Z on a Z jog', () async {
      await load('G0 X0 Y0\nG1 X10 Y0 F300\nG1 X10 Y10\n');
      const flat = 'gcode:w,w,s';
      expect(signatureNames(backend.categories.keys), [flat]);
      expect(toolpathLines(flat), [
        (vm.Vector3(0, 0, 0), vm.Vector3(10, 0, 0)),
        (vm.Vector3(10, 0, 0), vm.Vector3(10, 10, 0)),
      ]);
      expect(backend.translationsOf(flat).last, vm.Vector3(-100, -50, -10));
      backend.clear();

      moveTo(Point.xyz(-150, -150, -30));

      expect(backend.translationsOf(flat), [vm.Vector3(-100, -50, -30)]);
      expect(backend.rebuilt, isEmpty);
    });

    test('G90 Z5 before X and Y are named places Z by the work offset and '
        'X and Y at the start', () async {
      await load('G90\nG0 Z5\nG0 Z3\nG0 X10 Y10\nG1 Z-1 F300\n');
      const lifted = 'gcode:s,s,w';

      expect(toolpathLines(lifted), [
        (vm.Vector3(0, 0, 5), vm.Vector3(0, 0, 3)),
      ]);
      expect(backend.translationsOf(lifted).last, vm.Vector3(-150, -150, -20));
      expect(lines(CncSceneDescription.gcodeSpanCategoryName), [
        (vm.Vector3(-150, -150, -17), vm.Vector3(-90, -40, -17)),
      ]);
    });

    test('G91 then G90 on one axis splits into start-relative and work-X '
        'categories with a spanning segment', () async {
      await load('G91\nG1 X5 F600\nG1 X5\nG90\nG1 X20\nG1 X30\n');

      expect(signatureNames(backend.categories.keys), [
        startName,
        'gcode:w,s,s',
      ]);
      expect(toolpathLines(startName), [
        (vm.Vector3(5, 0, 0), vm.Vector3(10, 0, 0)),
      ]);
      expect(toolpathLines('gcode:w,s,s'), [
        (vm.Vector3(20, 0, 0), vm.Vector3(30, 0, 0)),
      ]);
      expect(
        backend.translationsOf('gcode:w,s,s').last,
        vm.Vector3(-100, -150, -10),
      );
      expect(lines(CncSceneDescription.gcodeSpanCategoryName), [
        (vm.Vector3(-140, -150, -10), vm.Vector3(-80, -150, -10)),
      ]);

      moveTo(jogged);

      expect(lines(CncSceneDescription.gcodeSpanCategoryName), [
        (vm.Vector3(-130, -145, -10), vm.Vector3(-80, -145, -10)),
      ]);
    });

    test('an all-absolute program has no signature category', () async {
      await load('G90\nG0 X0 Y0 Z5\nG1 X10 Y0 Z-1 F300\n');
      moveTo(jogged);

      expect(signatureNames(backend.rebuilt), isEmpty);
      expect(signatureNames(backend.transforms.keys), isEmpty);
      expect(
        backend.rebuilt,
        isNot(contains(CncSceneDescription.gcodeSpanCategoryName)),
      );
      final work = backend.categories['gcode']!;
      expect(work.toolpath?.signature, FrameSignature.work);
    });

    /// The ids of the points of interest the category [name] holds.
    List<String> poiIds(String name) => [
      for (final element
          in backend.categories[name]?.elements ?? const <SceneElement>[])
        if (ElementView(element).id case final id when id.startsWith('poi_'))
          id,
    ];

    test('a G91 program places its point of interest at the start, and it '
        'follows a jog', () async {
      await load('G91\nG1 X5 F600\nM0\nG1 Y5\n');

      expect(poiIds(startName), [
        startsWith('poi_marker_pause'),
        startsWith('poi_callout_pause'),
      ]);
      expect(poiIds('gcode'), isEmpty);
      backend.clear();

      moveTo(jogged);

      expect(backend.translationsOf(startName), [at(jogged)]);
      expect(backend.rebuilt, isNot(contains(startName)));
    });

    test('a point of interest at a start-relative position holds during a '
        'run', () async {
      await load('G91\nG1 X5 F600\nM0\nG1 Y5\n');
      patches.push(
        ExecutionPatch(
          cursor: null,
          clearsProgress: false,
          runPhase: RunPhase.running,
          runStartPosition: start,
        ),
      );
      backend.clear();

      moveTo(jogged);

      expect(backend.translationsOf(startName), isEmpty);
      expect(poiIds(startName), hasLength(2));
    });

    test('an all-work program keeps its points of interest in the work '
        'category', () async {
      await load('G90\nG0 X0 Y0 Z5\nM0\nG1 X10 Y0 Z-1 F300\n');

      expect(poiIds('gcode'), hasLength(2));
      expect(signatureNames(backend.categories.keys), isEmpty);
    });

    test('unloading the program clears its signature categories', () async {
      final program = _ClearableProgram(square);
      patches = _Patches();
      backend = _RecordingBackend();
      manager = SceneManager(
        [patches],
        _Snapshots(),
        _MockCameraDirectorService(),
        program,
        const FakeLabelTextResolver(),
      );
      addTearDown(manager.dispose);
      await Future<void>.delayed(Duration.zero);
      manager.registerBackend(backend);
      moveTo(start);
      expect(backend.categories[startName], isNotNull);

      program.clear();
      await Future<void>.delayed(Duration.zero);

      expect(backend.categories[startName], isNull);
    });

    test('the job envelope of a G91 program follows a jog', () async {
      await load(square);
      // The square reaches 5 mm along X and Y from the start, which is
      // (-50, -100, 10) from work zero.
      expect(jobEnvelopeBox(), (
        vm.Vector3(-50, -100, 10),
        vm.Vector3(-45, -95, 10),
      ));

      moveTo(jogged);

      expect(jobEnvelopeBox(), (
        vm.Vector3(-40, -95, 10),
        vm.Vector3(-35, -90, 10),
      ));
    });

    test('the job envelope holds during a run', () async {
      await load(square);
      patches.push(
        ExecutionPatch(
          cursor: null,
          clearsProgress: false,
          runPhase: RunPhase.running,
          runStartPosition: start,
        ),
      );

      moveTo(jogged);

      expect(jobEnvelopeBox(), (
        vm.Vector3(-50, -100, 10),
        vm.Vector3(-45, -95, 10),
      ));
    });
  });

  /// @spec §spec:off-isolate-geometry — the scene hands the renderer the toolpath's source, not its segments
  test('the toolpath reaches the renderer as its source', () async {
    final program = _LoadedProgram('G0 X0 Y0\nG1 X10 Y0 F300\n');
    final manager = SceneManager(
      const [],
      _Snapshots(),
      _MockCameraDirectorService(),
      program,
      const FakeLabelTextResolver(),
    );
    addTearDown(manager.dispose);
    await Future<void>.delayed(Duration.zero);

    final gcode = manager.sceneDescription.gcodeCategory;
    expect(gcode?.toolpath, isNotNull);
    expect(gcode!.toolpath?.program, program.toolpathProgram);
    expect(
      gcode.elements.views.where((e) => e.kind == ElementKind.line),
      isEmpty,
    );
  });
}

/// The elements of [category] besides its toolpath: its points of
/// interest, which a recolor keeps as the same instances.
List<SceneElement> _pointsOfInterest(SceneCategory category) => [
  for (final element in category.elements)
    if (element is! ToolpathSource) element,
];
