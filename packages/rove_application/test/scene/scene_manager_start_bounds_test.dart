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

class _LoadedProgram extends Mock implements GCodeProcessingService {
  _LoadedProgram(this._program);

  final GCodePath _program;

  @override
  Stream<GCodeProcessingEvent> get events => const Stream.empty();

  @override
  bool get hasValidFile => true;

  @override
  GCodePath? get currentParsedData => _program;
}

class _NoSnapshots implements SceneSnapshots {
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

/// Records the categories the scene manager pushes to the renderer.
class _RecordingBackend extends Mock implements CncSceneRendererBackend {
  final List<String> rebuilt = [];
  final Map<String, SceneCategory?> categories = {};

  @override
  Future<void> updateCategory(String name, SceneCategory? category) async {
    rebuilt.add(name);
    categories[name] = category;
  }

  @override
  Future<void> recolorCategory(String name, SceneCategory category) async =>
      categories[name] = category;

  @override
  void setCategoryTransform(String name, vm.Matrix4 transform) {}
}

/// A square drawn in G91 from wherever the tool starts: it reaches 5 mm
/// toward the X max edge of the travel.
const _square = 'G91\nG1 X5 F600\nG1 Y5\nG1 X-5\nG1 Y-5\nG90\n';

/// Travel from -300 to 0 on X and Y, and from -100 to 0 on Z.
final _envelope = WorkEnvelope(
  bounds: BoundingBox(
    minBounds: vm.Vector3(-300, -300, -100),
    maxBounds: vm.Vector3.zero(),
  ),
);

final Point _nearMaxEdge = Point.xyz(-2, -150, -10);
final Point _midTravel = Point.xyz(-150, -150, -10);

/// Each frame the scene shows whether the toolpath placed from the machine
/// position leaves the envelope, and by how much on each axis
/// (§spec:pre-run-validation). It shows it on the job envelope, where the
/// verdict's envelope status shows.
void main() {
  late _Patches patches;
  late _RecordingBackend backend;
  late SceneManager manager;

  Future<void> load(String program) async {
    patches = _Patches();
    backend = _RecordingBackend();
    manager = SceneManager(
      [patches],
      _NoSnapshots(),
      _MockCameraDirectorService(),
      _LoadedProgram(GCodeParser().parseString(program)),
      const FakeLabelTextResolver(),
    );
    addTearDown(manager.dispose);
    await Future<void>.delayed(Duration.zero);
    manager
      ..updateWorkCoordinateOffset(vm.Vector3(-100, -100, -20))
      ..updateWorkEnvelope(_envelope)
      ..registerBackend(backend);
  }

  void moveTo(Point position) => patches.push(
    MachineCoordinatesPatch(
      machinePosition: position,
      workCoordinateOffset: vm.Vector3(-100, -100, -20),
    ),
  );

  List<ElementView> jobEnvelope() => [
    for (final element
        in backend
                .categories[CncSceneDescription.jobEnvelopeCategoryName]
                ?.elements ??
            const <SceneElement>[])
      ElementView(element),
  ];

  Set<LineCategory?> jobEnvelopeCategories() =>
      jobEnvelope().map((e) => e.lineCategory).toSet();

  String? jobEnvelopeLabel() =>
      jobEnvelope().firstWhere((e) => e.id == 'job_envelope_label').text;

  group('a G91 square', () {
    test('jogged near the max edge shows the overage on X', () async {
      await load(_square);
      moveTo(_midTravel);
      expect(jobEnvelopeCategories(), {LineCategory.jobEnvelopeActive});

      moveTo(_nearMaxEdge);

      expect(jobEnvelopeCategories(), {LineCategory.jobEnvelopeViolation});
      expect(jobEnvelopeLabel(), contains('X 3.0 mm out'));
      expect(jobEnvelopeLabel(), isNot(contains('Y ')));
    });

    test('jogged back to mid-travel fits again', () async {
      await load(_square);
      moveTo(_nearMaxEdge);

      moveTo(_midTravel);

      expect(jobEnvelopeCategories(), {LineCategory.jobEnvelopeActive});
      expect(jobEnvelopeLabel(), isNot(contains('mm')));
    });

    test('holds the run start position while the program runs', () async {
      await load(_square);
      moveTo(_midTravel);
      patches.push(
        ExecutionPatch(
          cursor: null,
          clearsProgress: false,
          runPhase: RunPhase.running,
          runStartPosition: _midTravel,
        ),
      );

      moveTo(_nearMaxEdge);
      expect(jobEnvelopeCategories(), {LineCategory.jobEnvelopeActive});

      patches.push(
        const ExecutionPatch(
          cursor: null,
          clearsProgress: true,
          runPhase: RunPhase.ended,
        ),
      );
      expect(jobEnvelopeCategories(), {LineCategory.jobEnvelopeViolation});
    });

    /// @spec §spec:derived-state — the scene reads the run's start from
    /// the run's owner, and latches no position of its own
    test('follows the machine through a run whose start is unknown, as one '
        'found running on reconnect', () async {
      await load(_square);
      moveTo(_midTravel);
      patches.push(
        const ExecutionPatch(
          cursor: null,
          clearsProgress: false,
          runPhase: RunPhase.running,
        ),
      );

      moveTo(_nearMaxEdge);

      expect(jobEnvelopeCategories(), {LineCategory.jobEnvelopeViolation});
    });
  });

  test(
    'an all-absolute program is not rebuilt when the machine moves',
    () async {
      await load('G90\nG1 X-10 Y-10 Z-5 F600\nG1 X-20\n');
      moveTo(_midTravel);
      backend.rebuilt.clear();

      moveTo(_nearMaxEdge);

      expect(
        backend.rebuilt,
        isNot(contains(CncSceneDescription.jobEnvelopeCategoryName)),
      );
    },
  );
}
