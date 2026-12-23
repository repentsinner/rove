import 'dart:async';

import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/services/held_model_bounds.dart';
import 'package:rove_application/src/services/scene_composer.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../services/scene_manager_harness.dart';

class _MockCameraDirectorService extends Mock
    implements CameraDirectorService {}

class _GCodeService extends Mock implements GCodeProcessingService {
  @override
  Stream<GCodeProcessingEvent> get events => const Stream.empty();

  @override
  bool get hasValidFile => false;

  @override
  GCodePath? get currentParsedData => null;
}

class _Snapshots implements SceneSnapshots {
  @override
  ExecutionTimeProfile? timeProfileFor(GCodeFile? program) => null;

  @override
  int get feedOverridePercent => fullOverridePercent;

  @override
  int get rapidOverridePercent => fullOverridePercent;

  @override
  bool isOperational = false;

  @override
  String? wcsLabel;

  @override
  Map<String, ClearanceRoute> currentRoutes = const {};

  @override
  List<Destination>? get destinations => null;
}

/// Delivers the patches a test sends.
class _Patches implements SceneInputContributor {
  void Function(ScenePatch patch)? _onPatch;

  @override
  void attach(void Function(ScenePatch patch) onPatch) => _onPatch = onPatch;

  @override
  void dispose() => _onPatch = null;

  void send(ScenePatch patch) => _onPatch!(patch);
}

/// Answers each read when the test completes it.
class _Reader implements ModelBoundsReader {
  final requests = <ModelBoundsKey>[];
  final _answers = <Completer<BoundingBox?>>[];

  @override
  Future<BoundingBox?> read(ModelBoundsKey key) {
    requests.add(key);
    final answer = Completer<BoundingBox?>();
    _answers.add(answer);
    return answer.future;
  }

  /// Answers the read at [index] with [bounds].
  void answer(int index, BoundingBox? bounds) =>
      _answers[index].complete(bounds);
}

/// Bounds the reader gives `assets/models/bonsai.glb` at the origin and
/// unit scale, close to the file's accessor bounds.
final _bonsaiBounds = BoundingBox(
  minBounds: vm.Vector3(-35.2, -59, -2),
  maxBounds: vm.Vector3(52.8, 190, 263.5),
);

final _bonsaiKey = ModelBoundsKey(
  assetPath: 'assets/models/bonsai.glb',
  position: vm.Vector3.zero(),
);

LifecyclePatch _lifecycle({required bool operational}) => LifecyclePatch(
  isOperational: operational,
  canJog: operational,
  machineName: null,
  configuration: MachineConfigurationPatch(
    isOperational: operational,
    configuration: null,
  ),
);

/// A scene manager that reads model bounds through [reader].
class _Scene {
  _Scene(this.reader) {
    manager = SceneManager(
      [patches],
      snapshots,
      _MockCameraDirectorService(),
      _GCodeService(),
      const FakeLabelTextResolver(),
      modelBounds: reader,
    );
  }

  final _Reader reader;
  final patches = _Patches();
  final snapshots = _Snapshots();
  late final SceneManager manager;

  List<SceneElement>? get background =>
      manager.sceneDescription.backgroundCategory?.elements;

  void operate({required bool operational}) {
    snapshots.isOperational = operational;
    patches.send(_lifecycle(operational: operational));
  }
}

/// Checks that [elements] are [model] and the annotations
/// [SceneComposer.createModelAnnotations] composes from [bounds].
void _expectAnnotated(
  List<SceneElement>? elements, {
  required BoundingBox bounds,
  SignedAxis front = const SignedAxis(SpatialAxis.y, negative: true),
}) {
  expect(elements, isNotNull);
  final model = elements!.first as ModelElement;
  expect(model.id, 'default_background_model');
  expect(model.front, front);
  final expected = SceneComposer.createModelAnnotations(
    model,
    bounds,
    const FakeLabelTextResolver(),
  );
  final composed = elements.skip(1).toList();
  // Twelve box edges, the label, the ground plane and three dimensions.
  expect(composed, hasLength(17));
  expect(composed, hasLength(expected.length));
  for (var i = 0; i < expected.length; i++) {
    expect(_describe(composed[i]), _describe(expected[i]), reason: 'at $i');
  }
}

/// What a test compares of an annotation element.
Object _describe(SceneElement element) => switch (element) {
  PrimitiveElement(:final primitive) => _describePrimitive(primitive),
  GroundPlaneElement(:final id, :final origin, :final patch) => (
    'ground',
    id,
    '$origin',
    (patch as CircularGroundPatch).radius,
  ),
  DimensionElement(:final id, :final from, :final to, :final offsetDirection) =>
    ('dimension', id, '$from', '$to', '$offsetDirection'),
  _ => element,
};

/// What a test compares of an annotation primitive.
Object _describePrimitive(Primitive primitive) => switch (primitive) {
  LinePrimitive(:final start, :final end, :final key, :final widthPixels) => (
    'line',
    '$start',
    '$end',
    key,
    widthPixels,
  ),
  BillboardPrimitive(:final content, :final anchor, :final key) => (
    'label',
    content.value,
    content.widthPixels,
    '$anchor',
    key,
  ),
  _ => primitive,
};

void main() {
  /// @spec §spec:model-bounds — the scene composes the model's annotations from the bounds it is given
  group('SceneComposer.createModelAnnotations', () {
    final model = ModelElement(
      id: 'part',
      assetPath: 'models/parts/bracket.glb',
      position: vm.Vector3(300, 200, -50),
      scale: 2,
      key: LineCategory.jobEnvelope,
      front: const SignedAxis(SpatialAxis.x),
    );
    final bounds = BoundingBox(
      minBounds: vm.Vector3(280, 190, -50),
      maxBounds: vm.Vector3(340, 230, 10),
    );

    test('composes the box and label, then the ground plane and '
        'dimensions, from the bounds', () {
      const text = FakeLabelTextResolver();
      final elements = SceneComposer.createModelAnnotations(
        model,
        bounds,
        text,
      );

      final annotations = modelAnnotations(model, bounds, text);
      final measurements = modelMeasurements(
        bounds,
        id: 'part',
        front: const SignedAxis(SpatialAxis.x),
      );
      expect(elements, hasLength(annotations.length + measurements.length));
      final primitives = elements
          .take(annotations.length)
          .cast<PrimitiveElement>();
      expect(
        [for (final p in primitives) _describePrimitive(p.primitive)],
        [for (final a in annotations) _describePrimitive(a)],
      );
      expect(
        [for (final p in primitives) p.id],
        [for (var i = 0; i < annotations.length; i++) 'part_annotation_$i'],
      );
      expect(
        [for (final e in elements.skip(annotations.length)) _describe(e)],
        [for (final e in measurements) _describe(e)],
      );
    });

    test('composes nothing without bounds', () {
      expect(
        SceneComposer.createModelAnnotations(
          model,
          null,
          const FakeLabelTextResolver(),
        ),
        isEmpty,
      );
    });
  });

  /// @spec §spec:model-bounds — one keyed result; a result whose key no longer matches is discarded
  group('HeldModelBounds', () {
    late _Reader reader;
    late int settled;
    late HeldModelBounds held;

    final other = ModelBoundsKey(
      assetPath: 'assets/models/other.glb',
      position: vm.Vector3(10, 0, 0),
    );

    setUp(() {
      reader = _Reader();
      settled = 0;
      held = HeldModelBounds(reader, onSettled: () => settled++);
    });

    test('reads a key once and holds its result', () async {
      expect(held.request(_bonsaiKey), isNull);
      expect(held.request(_bonsaiKey), isNull);
      expect(reader.requests, [_bonsaiKey]);

      reader.answer(0, _bonsaiBounds);
      await pumpEventQueue();

      expect(settled, 1);
      expect(held.request(_bonsaiKey)?.bounds, _bonsaiBounds);
      expect(reader.requests, hasLength(1));
    });

    test('discards a result whose key a newer request replaced', () async {
      held.request(_bonsaiKey);
      held.request(other);

      reader.answer(0, _bonsaiBounds);
      await pumpEventQueue();

      expect(settled, 0);
      expect(held.request(other), isNull);
    });

    test('gives no bounds for a key other than the one it holds', () async {
      held.request(_bonsaiKey);
      reader.answer(0, _bonsaiBounds);
      await pumpEventQueue();

      expect(held.request(other), isNull);
    });

    test('moves its version when a result settles, and only then', () async {
      final before = held.version;
      held
        ..request(_bonsaiKey)
        ..request(other);
      expect(held.version, before);

      // The bonsai's read was replaced, so its answer settles nothing.
      reader.answer(0, _bonsaiBounds);
      await pumpEventQueue();
      expect(held.version, before);

      reader.answer(1, _bonsaiBounds);
      await pumpEventQueue();
      final settledOther = held.version;
      expect(settledOther, isNot(before));

      held.request(other);
      expect(held.version, settledOther);
    });

    test('gives the settled bounds of a key without starting a read', () async {
      expect(held.settledBounds(_bonsaiKey), isNull);
      expect(reader.requests, isEmpty);

      held.request(_bonsaiKey);
      reader.answer(0, _bonsaiBounds);
      await pumpEventQueue();

      expect(held.settledBounds(_bonsaiKey), _bonsaiBounds);
      expect(held.settledBounds(other), isNull);
      expect(reader.requests, [_bonsaiKey]);
    });

    test('settles an unreadable model with no bounds', () async {
      held.request(_bonsaiKey);
      reader.answer(0, null);
      await pumpEventQueue();

      expect(settled, 1);
      final result = held.request(_bonsaiKey);
      expect(result, isNotNull);
      expect(result!.bounds, isNull);
    });
  });

  /// @spec §spec:model-bounds — the scene composes the idle model's annotations from the reader's bounds
  group('SceneManager idle model annotations', () {
    test('reads the idle model by its bundle path and placement', () async {
      final scene = _Scene(_Reader());
      await pumpEventQueue();

      expect(scene.reader.requests, [_bonsaiKey]);
    });

    test('draws the model once its bounds settle, with the box, label, '
        'ground plane and dimensions composed from them', () async {
      final scene = _Scene(_Reader());
      await pumpEventQueue();
      expect(scene.background, isNull);

      scene.reader.answer(0, _bonsaiBounds);
      await pumpEventQueue();

      _expectAnnotated(scene.background, bounds: _bonsaiBounds);
    });

    test(
      'draws a model whose bounds are unreadable without annotations',
      () async {
        final scene = _Scene(_Reader());
        await pumpEventQueue();

        scene.reader.answer(0, null);
        await pumpEventQueue();

        expect(scene.background, [isA<ModelElement>()]);
      },
    );

    test('recomposes from the held bounds when the front changes', () async {
      final scene = _Scene(_Reader());
      await pumpEventQueue();
      scene.reader.answer(0, _bonsaiBounds);
      await pumpEventQueue();

      scene.patches.send(
        const ProfilePatch(
          clearanceHeightOffset: 0,
          machineFront: MachineFront.positiveX,
        ),
      );

      _expectAnnotated(
        scene.background,
        bounds: _bonsaiBounds,
        front: const SignedAxis(SpatialAxis.x),
      );
      expect(scene.reader.requests, hasLength(1));
    });

    test('returns with its annotations when the machine stops being '
        'operational', () async {
      final scene = _Scene(_Reader());
      await pumpEventQueue();
      scene.reader.answer(0, _bonsaiBounds);
      await pumpEventQueue();

      scene.operate(operational: true);
      expect(scene.background, isNull);
      scene.operate(operational: false);

      _expectAnnotated(scene.background, bounds: _bonsaiBounds);
      expect(scene.reader.requests, hasLength(1));
    });
  });
}
