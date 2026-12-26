import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/services/scene_composer.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../services/scene_manager_harness.dart';

class _MockCameraDirectorService extends Mock
    implements CameraDirectorService {}

/// A processor with no program loaded.
class _NoProgram extends Mock implements GCodeProcessingService {
  @override
  GCodeParseKey? get currentParseKey => null;

  @override
  Stream<GCodeProcessingEvent> get events => const Stream.empty();

  @override
  bool get hasValidFile => false;

  @override
  GCodePath? get currentParsedData => null;
}

/// Values of an operational link.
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
  String? get wcsLabel => 'G54';

  @override
  List<Destination>? get destinations => null;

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

/// Records the categories and transforms the scene manager sets.
class _RecordingBackend extends Mock implements CncSceneRendererBackend {
  final Map<String, SceneCategory?> categories = {};
  final Map<String, vm.Matrix4> transforms = {};

  @override
  Future<void> updateCategory(String name, SceneCategory? category) async {
    categories[name] = category;
  }

  @override
  Future<void> recolorCategory(String name, SceneCategory category) async {
    categories[name] = category;
  }

  @override
  void setCategoryTransform(String name, vm.Matrix4 transform) =>
      transforms[name] = transform.clone();
}

const _running = SpindleActivityPatch(
  SpindleActivity(running: true, clockwise: true),
);

void main() {
  /// @spec §spec:tool-activity-glyphs — rotation streaks orbit the tool while the spindle runs
  group('SceneManager spindle rotation streaks', () {
    late _Patches patches;
    late _RecordingBackend backend;
    late SceneManager manager;

    setUp(() async {
      patches = _Patches();
      backend = _RecordingBackend();
      manager = SceneManager(
        [patches],
        _Snapshots(),
        _MockCameraDirectorService(),
        _NoProgram(),
        const FakeLabelTextResolver(),
      );
      await Future<void>.delayed(Duration.zero);
      manager
        ..registerBackend(backend)
        ..updateMachinePosition(Point.xyz(10, 20, 5));
    });

    tearDown(() => manager.dispose());

    /// The streak categories drawn now, by name.
    Map<String, SceneCategory> streaks() => {
      for (final MapEntry(:key, :value) in backend.categories.entries)
        if (key.startsWith(CncSceneDescription.spindleStreakCategoryPrefix) &&
            value != null)
          key: value,
    };

    /// Runs frames [step] apart until [total] has passed.
    void runFrames(Duration total, {Duration start = Duration.zero}) {
      const step = Duration(milliseconds: 16);
      for (var t = start; t <= start + total; t += step) {
        manager.prepareFrame(t);
      }
    }

    test('a resting spindle draws no streaks', () {
      runFrames(const Duration(seconds: 1));
      expect(streaks(), isEmpty);
    });

    test('a running spindle draws at least two streaks about the tool', () {
      patches.push(_running);
      runFrames(const Duration(seconds: 2));

      expect(streaks().length, greaterThanOrEqualTo(2));
      for (final category in streaks().values) {
        expect(category.elements, isNotEmpty);
        // An arc orbits the tool, so it draws in the tool's order.
        expect(category.standsAboveOrigin, isTrue);
      }
    });

    test('each streak follows the machine position at its own height and '
        'turns about the tool axis', () {
      patches.push(_running);
      runFrames(const Duration(seconds: 2));
      final span = SceneComposer.spindleStreakSpan;

      for (final name in streaks().keys) {
        final transform = backend.transforms[name]!;
        final origin = transform.getTranslation();
        expect(origin.x, 10);
        expect(origin.y, 20);
        expect(origin.z, inInclusiveRange(5 + span.low, 5 + span.high));
        final turned = transform.transformed3(vm.Vector3(1, 0, 0));
        expect(turned.z, closeTo(origin.z, 1e-9));
      }
    });

    test('the streaks die away after the spindle stops', () {
      patches.push(_running);
      runFrames(const Duration(seconds: 1));
      patches.push(const SpindleActivityPatch(SpindleActivity(running: false)));
      runFrames(const Duration(seconds: 3), start: const Duration(seconds: 1));

      expect(streaks(), isEmpty);
    });

    test('a controller in laser mode draws no streaks', () {
      patches
        ..push(
          MachineConfigurationPatch(
            isOperational: true,
            configuration: MachineConfiguration(
              settings: const {32: ConfigurationEntry(index: 32, value: '1')},
            ),
          ),
        )
        ..push(_running);
      runFrames(const Duration(seconds: 1));

      expect(streaks(), isEmpty);
    });
  });

  /// @spec §spec:tool-activity-glyphs — the tool draws spinning while the spindle runs
  group('SceneManager spinning tool', () {
    late _Patches patches;
    late _RecordingBackend backend;
    late SceneManager manager;

    setUp(() async {
      patches = _Patches();
      backend = _RecordingBackend();
      manager = SceneManager(
        [patches],
        _Snapshots(),
        _MockCameraDirectorService(),
        _NoProgram(),
        const FakeLabelTextResolver(),
      );
      await Future<void>.delayed(Duration.zero);
      manager
        ..registerBackend(backend)
        ..updateMachinePosition(Point.xyz(10, 20, 5));
    });

    tearDown(() => manager.dispose());

    void runFrames(Duration total, {Duration start = Duration.zero}) {
      const step = Duration(milliseconds: 16);
      for (var t = start; t <= start + total; t += step) {
        manager.prepareFrame(t);
      }
    }

    bool spinning() => backend
        .categories[CncSceneDescription.toolCategoryName]!
        .elements
        .any((e) => e is ShadedMeshElement);

    test('a resting spindle draws the still tool', () {
      runFrames(const Duration(seconds: 1));
      expect(spinning(), isFalse);
    });

    test('a running spindle draws the spinning tool', () {
      patches.push(_running);
      runFrames(const Duration(seconds: 2));
      expect(spinning(), isTrue);
    });

    /// @spec §spec:tool-activity-glyphs — the toolpath shows over the tool
    /// from below
    test('the tool stands above its tip, over the toolpath', () {
      runFrames(const Duration(seconds: 1));
      expect(
        backend
            .categories[CncSceneDescription.toolCategoryName]!
            .standsAboveOrigin,
        isTrue,
      );
    });

    test('the tool draws still again once the spindle spins down', () {
      patches.push(_running);
      runFrames(const Duration(seconds: 2));
      patches.push(const SpindleActivityPatch(SpindleActivity(running: false)));
      runFrames(const Duration(seconds: 3), start: const Duration(seconds: 2));

      expect(spinning(), isFalse);
    });

    test('a controller in laser mode draws the still tool', () {
      patches
        ..push(
          MachineConfigurationPatch(
            isOperational: true,
            configuration: MachineConfiguration(
              settings: const {32: ConfigurationEntry(index: 32, value: '1')},
            ),
          ),
        )
        ..push(_running);
      runFrames(const Duration(seconds: 2));

      expect(spinning(), isFalse);
    });

    /// @spec §spec:tool-activity-glyphs — a tool at a last known position
    /// draws faded
    group('while status reports are overdue', () {
      const overdue = ReportFreshnessPatch(overdue: true);
      const onTime = ReportFreshnessPatch(overdue: false);

      List<SceneElement> tool() =>
          backend.categories[CncSceneDescription.toolCategoryName]!.elements;

      /// The opacity of each mesh and of the position callout, by id.
      Map<String, double> opacities() => {
        for (final element in tool())
          ...switch (element) {
            PrimitiveElement(
              primitive: MeshPrimitive(:final opacity),
              :final id?,
            ) =>
              {id: opacity},
            CalloutElement(:final id, :final opacity) => {id: opacity},
            _ => const <String, double>{},
          },
      };

      test('every part of the tool and its callout fade, and return', () {
        final live = opacities();
        expect(live, hasLength(greaterThan(3)));

        patches.push(overdue);
        final faded = opacities();
        expect(faded.keys, live.keys);
        for (final id in live.keys) {
          expect(faded[id], lessThan(live[id]!), reason: id);
          expect(faded[id], greaterThan(0), reason: id);
        }

        patches.push(onTime);
        expect(opacities(), live);
      });

      test('the tool stays where it was last reported', () {
        final place = backend.transforms[CncSceneDescription.toolCategoryName]!;
        patches.push(overdue);
        expect(backend.transforms[CncSceneDescription.toolCategoryName], place);
      });

      test('a spinning tool still draws spinning', () {
        patches.push(_running);
        runFrames(const Duration(seconds: 2));
        patches.push(overdue);
        expect(spinning(), isTrue);
      });

      test('the tool is built once per change', () {
        patches.push(overdue);
        final built = backend.categories[CncSceneDescription.toolCategoryName];
        patches.push(overdue);
        manager.updateMachinePosition(Point.xyz(11, 20, 5));
        expect(
          backend.categories[CncSceneDescription.toolCategoryName],
          same(built),
        );
      });
    });
  });
}
