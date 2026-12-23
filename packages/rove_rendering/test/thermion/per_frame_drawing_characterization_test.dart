import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_rendering/rove_rendering.dart';
import 'package:rove_rendering/src/thermion/cnc_scene_drawing.dart';
import 'package:rove_rendering/src/thermion/tool_indicator_material_service.dart';
import 'package:tech_lines/tech_lines.dart'
    show
        AssetLoader,
        ConsumerStyle,
        LineBatch,
        LineSegments,
        LineStyle,
        LinearRgba,
        ScreenLineRenderer,
        packLineSegments;
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:tech_vis_thermion/tech_vis_thermion.dart';
import 'package:thermion_flutter/thermion_flutter.dart'
    show
        Camera,
        DirectLight,
        FilamentApp,
        Matrix4,
        Skybox,
        ThermionAsset,
        ThermionEntity,
        ThermionViewer,
        Vector3;
import 'package:vector_math/vector_math_64.dart' as vm;

// Pins the Filament calls the backend makes each frame: callout labels,
// leaders and borders with their opacity and draw order, markers, movable
// segments, dimension segment pools, ground grid redraws and category
// progress. It also pins the viewer, light and camera setup, and how the
// camera follows the camera state and the viewport. tech_vis_thermion's
// scene renderer does this drawing under the CNC wrapper
// (§spec:renderer-interface); the calls were recorded before it moved
// there.
//
// The expected calls live in goldens/. A run with UPDATE_GOLDENS=1
// rewrites them.

const _goldenPath = 'test/thermion/goldens/per_frame_drawing.json';
const _setupGoldenPath = 'test/thermion/goldens/viewer_setup.json';

/// The vertical field of view of the app's lens, a 28 mm lens on a 24 mm
/// sensor, which each frame hands the backend.
final _lens = 2 * math.atan(24 / (2 * 28));

/// Every call a fake records, in order, as one line of text each.
final _calls = <String>[];

String _matrix(Matrix4 m) => m.storage
    .map((v) => (v.abs() < 5e-7 ? 0.0 : v).toStringAsFixed(6))
    .join(',');

String _color(LinearRgba c) =>
    [c.r, c.g, c.b, c.a].map((v) => v.toStringAsFixed(6)).join(',');

/// An asset that records its transforms under [name].
class _Asset implements ThermionAsset<dynamic> {
  _Asset(this.name, this.entity);

  final String name;

  @override
  final ThermionEntity entity;

  @override
  Future<void> setTransform(Matrix4 transform, {int? entity}) async =>
      _calls.add('$name.setTransform ${_matrix(transform)}');

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// A line batch that records what is set on it under [name].
class _Batch implements LineBatch {
  _Batch(this.name, int entity) : assets = [_Asset('$name.asset', entity)];

  final String name;

  @override
  final List<ThermionAsset<dynamic>> assets;

  @override
  Future<void> setColor(LinearRgba color) async =>
      _calls.add('$name.setColor ${_color(color)}');

  @override
  Future<void> setProgress(double cursor, {double windowEnd = -1}) async =>
      _calls.add('$name.setProgress $cursor $windowEnd');

  @override
  Future<void> setVisible(bool visible) async =>
      _calls.add('$name.setVisible $visible');

  @override
  Future<void> setTransform(Matrix4 transform) async =>
      _calls.add('$name.setTransform ${_matrix(transform)}');

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _Style implements ConsumerStyle {
  @override
  String get name => 'ground_grid';
}

/// A line renderer that numbers the batches it hands out.
class _Renderer implements ScreenLineRenderer {
  var _next = 0;

  @override
  Future<LineBatch> createPackedBatch(
    Object? packed,
    Object? style, {
    ConsumerStyle? consumerStyle,
  }) async {
    final id = _next++;
    _calls.add('createBatch $id');
    return _Batch('batch$id', 500 + id);
  }

  @override
  Future<ConsumerStyle> loadStyle({
    required String bodyAsset,
    required String edgeAsset,
  }) async => _Style();

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// A viewer that records render priorities.
class _Viewer implements ThermionViewer {
  @override
  Future<void> setPriority(ThermionEntity entity, int priority) async =>
      _calls.add('setPriority $entity $priority');

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// A Filament app that numbers its entities and records root transforms.
class _App implements FilamentApp<dynamic> {
  var _next = 1000;

  @override
  Future<ThermionEntity> createEntity({
    bool createTransformComponent = true,
  }) async => _next++;

  @override
  Future<void> setTransform(ThermionEntity entity, Matrix4 transform) async =>
      _calls.add('root $entity.setTransform ${_matrix(transform)}');

  @override
  Future<void> setParent(
    ThermionEntity child,
    ThermionEntity? parent, {
    bool preserveScaling = false,
  }) async => _calls.add('setParent $child $parent');

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// A converter that returns [results] by category, and records each
/// conversion's category name and ground fade.
class _Converter implements ThermionObjectConverter {
  _Converter(this.lines, this.results);

  final Map<String, ThermionCategoryResult> results;

  /// Draws the `callouts` category's progress-carrying line batch.
  final SceneLineService lines;

  @override
  SceneStyleResolver styles = VisualizerTheme.createTheme(.classic);

  @override
  Future<ThermionCategoryResult> convertCategory(
    ThermionViewer viewer,
    SceneCategory? category, {
    required String categoryName,
    List<PackedLineBatch>? packedLines,
    GroundFadeParameters? groundFade,
  }) async {
    final fade = groundFade == null
        ? 'none'
        : '${groundFade.center} ${groundFade.radius}';
    final count = category?.elements.whereType<PrimitiveElement>().length;
    _calls.add('convert $categoryName primitives=$count fade=$fade');
    final result = results[categoryName] ?? const ThermionCategoryResult([]);
    if (categoryName != 'callouts') return result;
    final batch = await lines.createBatch(
      packLineSegments(
        LineSegments(endpoints: Float32List.fromList([0, 0, 0, 1, 0, 0])),
        widthPixels: 1,
      ),
      const LineStyle(widthPixels: 1, color: LinearRgba(1, 1, 1)),
      category: categoryName,
      carriesProgress: true,
    );
    return ThermionCategoryResult(
      [...result.assets, ...batch!.assets],
      billboardMetadata: result.billboardMetadata,
      markers: result.markers,
      lineBatches: [LineBatchAssets(batch)],
    );
  }

  @override
  Future<ThermionAsset<dynamic>?> convertGroundFill(
    ThermionViewer viewer,
    GroundPlaneElement element, {
    required GroundFadeParameters fade,
    required String categoryName,
  }) async {
    _calls.add('convertGroundFill $categoryName');
    return null;
  }

  @override
  Future<BillboardAsset?> createDimensionLabel(
    ThermionViewer viewer,
    BillboardContent content,
    Object? key,
  ) async {
    _calls.add('createDimensionLabel');
    return null;
  }

  @override
  List<PackedLineBatch> packOwnLines(SceneCategory? category) => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

BillboardMetadata _callout(String id, vm.Vector3 anchor) =>
    BillboardMetadata.callout(
      billboard: BillboardPrimitive(
        content: const BillboardContent(
          value: LabelText('X 0.000', LabelType.calloutLabel),
          widthPixels: 64,
          heightPixels: 16,
        ),
        anchor: anchor,
        key: LineCategory.poiPause,
      ),
      calloutId: id,
      calloutQuadrant: CalloutQuadrant.topRight,
      leaderStyle: CncLayoutConstants.calloutLeaderStyle,
      chromeKey: LineCategory.destinationCallout,
    );

final _frame = FrameContext(
  viewportSize: vm.Vector2(800, 600),
  devicePixelRatio: 1,
  verticalFovRadians: _lens,
);

/// Runs one scripted session against a backend and returns every call it
/// made, by step.
Future<Map<String, List<String>>> _session() async {
  _calls.clear();
  final steps = <String, List<String>>{};
  void step(String name) {
    steps[name] = List.of(_calls);
    _calls.clear();
  }

  final near = _Asset('near', 11);
  final far = _Asset('far', 12);
  final marker = _Asset('marker', 13);
  final lines = cncSceneLines(createRenderer: (_, _) async => _Renderer());
  await lines.initialize(_Viewer(), loadBundledMaterial);
  _calls.clear();

  final backend = ThermionBackend.withViewer(
    _Viewer(),
    converter: _Converter(lines, {
      'callouts': ThermionCategoryResult(
        [near, far, marker],
        billboardMetadata: {
          near: _callout('near', vm.Vector3(100, 150, 20)),
          far: _callout('far', vm.Vector3(300, 600, 0)),
        },
        markers: {
          marker: MarkerFactory.create(
            position: vm.Vector3(50, 120, 10),
            convention: cncConvention,
            key: LineCategory.poiPause,
          ),
        },
      ),
      'measure': ThermionCategoryResult(
        const [],
        groundPlanes: [
          cncGroundPlane(
            id: 'g',
            origin: vm.Vector3.zero(),
            patch: const CircularGroundPatch(radius: 200),
          ),
        ],
        dimensions: [
          cncDimension(
            id: 'd',
            from: vm.Vector3.zero(),
            to: vm.Vector3(100, 0, 0),
          ),
        ],
      ),
    }),
    filamentApp: _App(),
    lines: lines,
  );
  backend.setCameraState(
    position: vm.Vector3(100, -300, 300),
    target: vm.Vector3(100, 100, 0),
  );
  backend.setCategoryTransform(
    'callouts',
    vm.Matrix4.translation(vm.Vector3(5, 10, 15)),
  );

  await backend.updateCategory('callouts', null);
  step('build callouts');

  await backend.updateCategory(
    'routes',
    SceneCategory(
      name: 'routes',
      elements: [
        MovableSegmentsElement(
          segments: [
            MovableSegment(
              id: 's0',
              start: vm.Vector3.zero(),
              end: vm.Vector3(10, 0, 0),
            ),
            MovableSegment(
              id: 's1',
              start: vm.Vector3(10, 0, 0),
              end: vm.Vector3(10, 20, 0),
            ),
          ],
          key: LineCategory.routeSegment,
          opacity: 0.5,
        ),
      ],
    ),
  );
  await pumpEventQueue();
  step('build routes');

  await backend.updateCategory('measure', null);
  step('build measurements');

  backend.prepareFrame(_frame);
  await backend.renderer.pendingGroundRebuild;
  await pumpEventQueue();
  step('first frame');

  backend.prepareFrame(_frame);
  await backend.renderer.pendingGroundRebuild;
  await pumpEventQueue();
  step('same frame');

  backend
    ..updateLineEndpoints('routes', [
      (vm.Vector3(1, 2, 3), vm.Vector3(4, 5, 6)),
      (vm.Vector3(4, 5, 6), vm.Vector3(7, 8, 9)),
    ])
    ..setCategoryOpacity('routes', 0.25)
    ..setCategoryProgress('callouts', 0.4, windowEnd: 0.6)
    ..setCategoryTransform(
      'callouts',
      vm.Matrix4.translation(vm.Vector3(-5, 0, 0)),
    )
    ..setCameraState(
      position: vm.Vector3(100, -5000, 5000),
      target: vm.Vector3(100, 100, 0),
    )
    ..prepareFrame(_frame);
  await backend.renderer.pendingGroundRebuild;
  await pumpEventQueue();
  step('moved frame');

  return steps;
}

String _vector(Vector3? v) =>
    v == null ? 'null' : [v.x, v.y, v.z].map(_number).join(',');

String _number(double v) => (v.abs() < 5e-7 ? 0.0 : v).toStringAsFixed(6);

/// A camera that records its lens and placement.
class _Camera implements Camera<dynamic> {
  @override
  Future<void> setProjectionFromVerticalFieldOfView(
    double degrees,
    double near,
    double far,
    double aspect,
  ) async => _calls.add(
    'camera.setProjectionFromVerticalFieldOfView '
    'degrees=${_number(degrees)} near=$near far=$far '
    'aspect=${_number(aspect)}',
  );

  @override
  Future<void> lookAt(Vector3 position, {Vector3? focus, Vector3? up}) async =>
      _calls.add(
        'camera.lookAt ${_vector(position)} focus=${_vector(focus)} '
        'up=${_vector(up)}',
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// A viewer that records the setup calls the backend makes on it.
class _SetupViewer implements ThermionViewer {
  final camera = _Camera();

  @override
  Future<void> setRendering(bool render) async =>
      _calls.add('setRendering $render');

  @override
  Future<Skybox> setBackgroundColor(
    double r,
    double g,
    double b,
    double alpha,
  ) async {
    _calls.add('setBackgroundColor $r $g $b $alpha');
    return _Skybox();
  }

  @override
  Future<void> setPostProcessing(bool enabled) async =>
      _calls.add('setPostProcessing $enabled');

  @override
  Future<ThermionEntity> addDirectLight(DirectLight light) async {
    _calls.add(
      'addDirectLight ${light.type.name} color=${light.color} '
      'intensity=${light.intensity} castShadows=${light.castShadows} '
      'direction=${_vector(light.direction)}',
    );
    return 0;
  }

  @override
  Future<void> loadIbl(
    String lightingPath, {
    double intensity = 30000,
    bool destroyExisting = true,
  }) async => _calls.add('loadIbl $lightingPath $intensity');

  @override
  Future<Camera<dynamic>> getActiveCamera() async => camera;

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _Skybox implements Skybox {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// A line renderer that records its pixel scale.
class _ScaledRenderer extends _Renderer {
  @override
  Future<void> setPixelScale(double scale) async =>
      _calls.add('lines.setPixelScale $scale');
}

class _MockToolIndicatorMaterials extends Mock
    implements ToolIndicatorMaterialService {}

class _MockGroundFillMaterials extends Mock
    implements GroundFillMaterialService {}

/// Runs the backend's setup, camera and viewport handling and returns
/// every call it made, by step.
Future<Map<String, List<String>>> _setupSession() async {
  _calls.clear();
  final steps = <String, List<String>>{};
  void step(String name) {
    steps[name] = List.of(_calls);
    _calls.clear();
  }

  final tools = _MockToolIndicatorMaterials();
  when(() => tools.initialize(any<AssetLoader>())).thenAnswer((_) async {
    _calls.add('toolIndicator.initialize');
  });
  final fills = _MockGroundFillMaterials();
  when(() => fills.initialize(any<AssetLoader>())).thenAnswer((_) async {
    _calls.add('groundFill.initialize');
  });
  final viewer = _SetupViewer();
  final backend = ThermionBackend.withViewerFactory(
    () async {
      _calls.add('createViewer');
      return viewer;
    },
    loadAsset: loadBundledMaterial,
    converter: _Converter(cncSceneLines(), const {}),
    filamentApp: _App(),
    lines: cncSceneLines(createRenderer: (_, _) async => _ScaledRenderer()),
    toolIndicatorMaterials: tools,
    groundFillMaterials: fills,
  );

  final initialized = await backend.initialize();
  _calls.add('initialized $initialized');
  step('initialize');

  backend.setCameraState(
    position: vm.Vector3(100, -300, 300),
    target: vm.Vector3(100, 100, 0),
  );
  await pumpEventQueue();
  step('camera');

  backend.prepareFrame(_frame);
  await pumpEventQueue();
  step('first frame');

  backend.prepareFrame(_frame);
  await pumpEventQueue();
  step('same viewport');

  final resized = FrameContext(
    viewportSize: vm.Vector2(1200, 300),
    devicePixelRatio: 2,
    verticalFovRadians: _lens,
  );
  backend.prepareFrame(resized);
  await pumpEventQueue();
  step('resized viewport');

  backend.prepareFrame(
    FrameContext(
      viewportSize: resized.viewportSize,
      devicePixelRatio: resized.devicePixelRatio,
      verticalFovRadians: _lens * 2,
    ),
  );
  await pumpEventQueue();
  step('wider lens');

  return steps;
}

/// Compares [actual] with the golden at [path], rewriting it first under
/// UPDATE_GOLDENS=1.
void _expectGolden(String path, Map<String, List<String>> actual) {
  final file = File(path);
  const encoder = JsonEncoder.withIndent('  ');
  if (Platform.environment['UPDATE_GOLDENS'] == '1') {
    file
      ..createSync(recursive: true)
      ..writeAsStringSync('${encoder.convert(actual)}\n');
  }
  final expected = (jsonDecode(file.readAsStringSync()) as Map)
      .cast<String, List<dynamic>>();

  expect(actual.keys, expected.keys);
  for (final MapEntry(key: step, value: calls) in expected.entries) {
    expect(actual[step], calls, reason: step);
  }
}

void main() {
  test('the backend makes the same Filament calls each frame', () async {
    _expectGolden(_goldenPath, await _session());
  });

  test('the backend sets up the viewer, lights and camera the same '
      'way', () async {
    _expectGolden(_setupGoldenPath, await _setupSession());
  });
}
