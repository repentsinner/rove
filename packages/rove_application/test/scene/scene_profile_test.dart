import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../services/scene_manager_harness.dart';
import '../support/in_memory_profile_repository.dart';

class _MockCameraDirectorService extends Mock
    implements CameraDirectorService {}

class _NoProgram extends Mock implements GCodeProcessingService {
  @override
  Stream<GCodeProcessingEvent> get events => const Stream.empty();

  @override
  bool get hasValidFile => false;
}

class _Snapshots implements SceneSnapshots {
  @override
  ExecutionTimeProfile? timeProfileFor(GCodeFile? program) => null;

  @override
  int get feedOverridePercent => fullOverridePercent;

  @override
  int get rapidOverridePercent => fullOverridePercent;

  @override
  bool get isOperational => true;

  @override
  String? get wcsLabel => null;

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

/// Travel of 300 x 300 x 100 mm.
final _envelope = WorkEnvelope(
  bounds: BoundingBox(
    minBounds: vm.Vector3(-300, -300, -100),
    maxBounds: vm.Vector3.zero(),
  ),
);

final _profile = MachineProfile(
  id: 'mill',
  name: 'Mill',
  controllerAddress: 'mill.local',
  clearanceHeightOffset: 20,
  machineFront: MachineFront.positiveY,
);

/// @spec §spec:scene-composition — the scene reads the active profile
/// from the repository that holds it
void main() {
  late InMemoryProfileRepository profiles;
  late _Patches patches;
  late _MockCameraDirectorService camera;
  late SceneManager manager;

  Future<void> build() async {
    patches = _Patches();
    camera = _MockCameraDirectorService();
    manager = SceneManager(
      [patches, ProfileSceneContributor(profiles)],
      _Snapshots(),
      camera,
      _NoProgram(),
      const FakeLabelTextResolver(),
    );
    addTearDown(manager.dispose);
    await Future<void>.delayed(Duration.zero);
    patches.push(
      const LifecyclePatch(
        isOperational: true,
        canJog: true,
        machineName: null,
        configuration: MachineConfigurationPatch(
          isOperational: true,
          configuration: null,
        ),
      ),
    );
    manager.updateWorkEnvelope(_envelope);
  }

  /// The ids of the machine category's elements.
  List<String> machineIds() => [
    for (final element
        in manager.sceneDescription.machineCategory?.elements ??
            const <SceneElement>[])
      ElementView(element).id,
  ];

  setUpAll(() => registerFallbackValue(vm.Vector3.zero()));

  setUp(() {
    profiles = InMemoryProfileRepository();
  });

  test('a profile active before the scene is built draws its clearance '
      'plane and faces its operator', () async {
    await profiles.addProfile(_profile);

    await build();

    expect(manager.machineFront, MachineFront.positiveY);
    expect(machineIds(), contains(startsWith('clearance')));
  });

  test('a profile activated later reaches the scene', () async {
    await build();
    expect(machineIds(), isNot(contains(startsWith('clearance'))));

    await profiles.addProfile(_profile);
    await Future<void>.delayed(Duration.zero);

    expect(manager.machineFront, MachineFront.positiveY);
    expect(machineIds(), contains(startsWith('clearance')));
  });

  test(
    'a profile the repository no longer holds leaves no clearance plane',
    () async {
      await profiles.addProfile(_profile);
      await build();

      await profiles.deleteProfile(_profile.id);
      await Future<void>.delayed(Duration.zero);

      expect(manager.machineFront, MachineFront.standard);
      expect(machineIds(), isNot(contains(startsWith('clearance'))));
    },
  );
}
