import 'dart:async';
import 'dart:math' as math;

import 'package:logging/logging.dart';
import 'package:tech_lines/tech_lines.dart';
import 'package:tech_vis/tech_vis.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:tech_vis_thermion/tech_vis_thermion.dart';
import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

// Exercises ThermionSceneRenderer with neutral keys. The CNC backend's
// characterization tests in rove_rendering pin the exact Filament calls;
// these cover the renderer's own paths: setup, rebuilds, recolors, stale
// builds, live callout text, ground grid redraws and teardown.

const _convention = CoordinateConvention(
  up: SpatialAxis.z,
  handedness: Handedness.right,
);

final _space = FilamentSpace(_convention);

/// Every call a fake records, in order.
final _log = <String>[];

/// The vertical field of view of [_frame]'s lens, in radians.
const _lens = 0.8;

/// A frame of an 800 × 600 viewport through [_lens].
final _frame = FrameContext(
  viewportSize: vm.Vector2(800, 600),
  devicePixelRatio: 1,
  verticalFovRadians: _lens,
);

/// A frame like [_frame] through a lens of [verticalFovRadians].
FrameContext _frameThrough(double verticalFovRadians) => FrameContext(
  viewportSize: _frame.viewportSize,
  devicePixelRatio: _frame.devicePixelRatio,
  verticalFovRadians: verticalFovRadians,
);

/// An asset that records its transforms.
class _Asset implements ThermionAsset<dynamic> {
  _Asset([this.name = 'asset']);

  static var _next = 1;

  final String name;

  @override
  final int entity = _next++;

  vm.Matrix4? transform;

  @override
  Future<void> setTransform(vm.Matrix4 transform, {int? entity}) async =>
      this.transform = transform;

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// A line batch that records what is set on it.
class _Batch implements LineBatch {
  _Batch() : assets = [_Asset('line')];

  @override
  final List<ThermionAsset<dynamic>> assets;

  @override
  int vertexCount = 4;

  @override
  bool hasVertexColors = true;

  @override
  bool colorsWritable = true;

  final colors = <LinearRgba>[];
  final progress = <(double, double)>[];
  final writes = <Float32List>[];
  bool? visible;
  vm.Matrix4? transform;
  int destroyed = 0;

  @override
  Future<void> setColor(LinearRgba color) async => colors.add(color);

  @override
  Future<void> setProgress(double cursor, {double windowEnd = -1}) async =>
      progress.add((cursor, windowEnd));

  @override
  Future<void> setVisible(bool visible) async => this.visible = visible;

  @override
  Future<void> setTransform(vm.Matrix4 transform) async =>
      this.transform = transform;

  @override
  Future<bool> writeColors(Float32List colors) async {
    writes.add(colors);
    return true;
  }

  @override
  Future<void> destroy() async => destroyed++;

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _Style implements ConsumerStyle {
  @override
  String get name => 'ground_grid';
}

/// A line renderer that hands out [_Batch]es and keeps them.
class _Renderer implements ScreenLineRenderer {
  final batches = <_Batch>[];
  final scales = <double>[];

  @override
  Future<LineBatch> createPackedBatch(
    Object? packed,
    Object? style, {
    ConsumerStyle? consumerStyle,
  }) async {
    final batch = _Batch();
    batches.add(batch);
    return batch;
  }

  @override
  Future<ConsumerStyle> loadStyle({
    required String bodyAsset,
    required String edgeAsset,
  }) async => _Style();

  @override
  Future<void> setPixelScale(double scale) async => scales.add(scale);

  @override
  Future<void> dispose() async => _log.add('dispose lines');

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// A camera that records its projection and placement.
class _Camera implements Camera<dynamic> {
  /// Each projection set, as its vertical field of view in degrees and its
  /// aspect.
  final projections = <(double, double)>[];
  final placements = <Vector3>[];

  @override
  Future<void> setProjectionFromVerticalFieldOfView(
    double degrees,
    double near,
    double far,
    double aspect,
  ) async => projections.add((degrees, aspect));

  @override
  Future<void> lookAt(Vector3 position, {Vector3? focus, Vector3? up}) async =>
      placements.add(position);

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// A viewer that records what the renderer asks of it.
class _Viewer implements ThermionViewer {
  _Viewer({this.failIbl = false, this.failDestroy = false});

  final bool failIbl;
  final bool failDestroy;
  final camera = _Camera();
  final lights = <DirectLight>[];
  final destroyed = <ThermionAsset<dynamic>>[];
  final priorities = <int, int>{};
  String? ibl;

  @override
  Future<ThermionEntity> addDirectLight(DirectLight light) async {
    lights.add(light);
    return 0;
  }

  @override
  Future<void> loadIbl(
    String lightingPath, {
    double intensity = 30000,
    bool destroyExisting = true,
  }) async {
    if (failIbl) throw Exception('no IBL');
    ibl = lightingPath;
  }

  @override
  Future<Camera<dynamic>> getActiveCamera() async => camera;

  @override
  Future<Skybox> setBackgroundColor(
    double r,
    double g,
    double b,
    double alpha,
  ) async => _Skybox();

  @override
  Future<void> destroyAsset(ThermionAsset<dynamic> asset) async {
    if (failDestroy) throw Exception('destroy failed');
    destroyed.add(asset);
  }

  @override
  Future<void> setPriority(ThermionEntity entity, int priority) async =>
      priorities[entity] = priority;

  @override
  Future<void> dispose() async => _log.add('dispose viewer');

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _Skybox implements Skybox {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// A Filament app that keeps a transform hierarchy.
class _App implements FilamentApp<dynamic> {
  var _next = 1000;
  final parents = <int, int>{};
  final transforms = <int, vm.Matrix4>{};

  @override
  Future<ThermionEntity> createEntity({
    bool createTransformComponent = true,
  }) async => _next++;

  @override
  Future<void> setTransform(
    ThermionEntity entity,
    vm.Matrix4 transform,
  ) async => transforms[entity] = transform.clone();

  @override
  Future<void> setParent(
    ThermionEntity child,
    ThermionEntity? parent, {
    bool preserveScaling = false,
  }) async => parents[child] = parent!;

  @override
  Future<void> destroyEntity(ThermionEntity entity) async =>
      _log.add('destroy root $entity');

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// Material instances that record what the renderer releases.
class _Materials implements CategoryMaterials {
  _Materials(this.name);

  final String name;

  @override
  Future<void> initialize(AssetLoader loadAsset) async =>
      _log.add('initialize $name');

  @override
  Future<void> destroyCategoryInstances(String category) async =>
      _log.add('destroy $name $category');

  @override
  void clearCategoryInstances(String category) =>
      _log.add('clear $name $category');

  @override
  Future<void> dispose() async => _log.add('dispose $name');
}

/// Ground fill materials that record what the renderer releases.
class _Fills extends _Materials implements GroundFillMaterialService {
  _Fills() : super('fills');

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// A converter that returns scripted results by category, and records
/// each conversion.
class _Converter implements ThermionObjectConverter {
  _Converter(this.lines);

  final SceneLineService lines;
  final results = <String, ThermionCategoryResult Function()>{};
  final converted = <String>[];
  final fades = <GroundFadeParameters?>[];

  /// Gates each conversion when set.
  Completer<void>? gate;

  /// Whether each conversion draws one line batch that carries progress.
  bool drawsLines = false;

  /// What each dimension label converts to.
  BillboardAsset? dimensionLabel;

  @override
  SceneStyleResolver styles = const _Styles(SceneColor(1, 1, 1, 1));

  @override
  Future<ThermionCategoryResult> convertCategory(
    ThermionViewer viewer,
    SceneCategory? category, {
    required String categoryName,
    List<PackedLineBatch>? packedLines,
    GroundFadeParameters? groundFade,
  }) async {
    converted.add(categoryName);
    fades.add(groundFade);
    await gate?.future;
    final result =
        results[categoryName]?.call() ?? const ThermionCategoryResult([]);
    if (!drawsLines) return result;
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
      calloutBillboardResults: result.calloutBillboardResults,
      markers: result.markers,
      groundPlanes: result.groundPlanes,
      dimensions: result.dimensions,
      lineBatches: [LineBatchAssets(batch)],
    );
  }

  @override
  Future<ThermionAsset<dynamic>?> convertGroundFill(
    ThermionViewer viewer,
    GroundPlaneElement element, {
    required GroundFadeParameters fade,
    required String categoryName,
  }) async => _Asset('fill');

  @override
  Future<BillboardAsset?> createDimensionLabel(
    ThermionViewer viewer,
    BillboardContent content,
    Object? key,
  ) async => dimensionLabel;

  @override
  List<PackedLineBatch> packOwnLines(SceneCategory? category) => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// One packed line, keyed [key].
PackedLineBatch _packedBatch(Object key) => PackedLineBatch(
  key: key,
  opacity: 1,
  carriesProgress: false,
  lines: packLineSegments(
    LineSegments(endpoints: Float32List.fromList([0, 0, 0, 1, 0, 0])),
    widthPixels: 1,
  ),
);

/// Gives every key one color, one pixel wide.
class _Styles implements SceneStyleResolver {
  const _Styles(this.color);

  final SceneColor color;

  @override
  SceneColor colorOf(Object? key) => color;

  @override
  SceneLineStyle lineStyleOf(Object? key) =>
      const SceneLineStyle(widthPixels: 1);
}

/// The resolver of a theme that keeps the colors of [_Styles] and gives
/// its labels another style, which the rasterizer applies.
class _RestyledLabels extends _Styles {
  // Not const, so it is another resolver than any canonical [_Styles].
  _RestyledLabels(super.color);
}

/// A rasterizer whose callouts keep a live 64 × 16 texture.
class _Rasterizer implements BillboardRasterizer {
  final drawn = <String?>[];

  /// Gates each rasterization when set.
  Completer<void>? gate;

  @override
  BillboardTextureSize? liveTextureSize(BillboardContent content) =>
      (width: 64, height: 16);

  @override
  String? textOf(BillboardContent content) => content.value as String?;

  @override
  Future<BillboardImage?> rasterize(
    BillboardContent content, {
    required Object? key,
    required SceneStyleResolver styles,
    BillboardTextureSize? size,
    String? text,
  }) async {
    await gate?.future;
    drawn.add(text);
    return BillboardImage(
      pixels: Uint8List(64 * 16 * 4),
      width: 64,
      height: 16,
    );
  }
}

/// A texture that counts its image writes.
class _Texture implements Texture<dynamic> {
  int writes = 0;

  @override
  Future<void> setImage(
    int level,
    Uint8List buffer,
    int width,
    int height,
    PixelDataFormat format,
    PixelDataType type, {
    int depth = 1,
    int xOffset = 0,
    int yOffset = 0,
    int zOffset = 0,
  }) async => writes++;

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// A program line builder that packs one batch per build and records
/// what it is asked.
class _Builder implements ProgramLineBuilder {
  final calls = <String>[];

  /// Gates each build when set.
  Completer<void>? gate;

  /// What a recolor returns: the built colors, or a layout of its own.
  List<LineBatchColors>? Function()? recolors;

  @override
  Future<List<PackedLineBatch>?> build(
    String key,
    ProgramLinesElement<Object?, Object?> lines,
  ) async {
    calls.add('build $key');
    await gate?.future;
    return [_packedBatch('program')];
  }

  @override
  Future<List<LineBatchColors>?> recolor(
    String key,
    ProgramLinesElement<Object?, Object?> lines,
  ) async {
    calls.add('recolor $key');
    return recolors?.call() ??
        [LineBatchColors(hasVertexColors: true, colors: Float32List(16))];
  }

  @override
  void release(String key) => calls.add('release $key');

  @override
  Future<void> dispose() async => calls.add('dispose');
}

/// A program of one line.
final class _Program implements LineProgram<Object?, Object?> {
  const _Program(this.id);

  final int id;

  @override
  Object? prepare() => null;

  @override
  List<LinePrimitive> build(Object? prepared, Object? inputs) => const [];

  @override
  bool operator ==(Object other) => other is _Program && other.id == id;

  @override
  int get hashCode => id;
}

final class _ProgramLines extends ProgramLinesElement<Object?, Object?> {
  const _ProgramLines(this.program, this.inputs);

  @override
  final LineProgram<Object?, Object?> program;

  @override
  final Object? inputs;
}

GroundPlaneElement _ground() => GroundPlaneElement(
  id: 'g',
  origin: vm.Vector3.zero(),
  patch: const CircularGroundPatch(radius: 200),
  convention: _convention,
  format: DisplayFormat.metric,
  worldUnits: UnitSystem.metric,
  minorKey: 'minor',
  majorKey: 'major',
  labelKey: 'label',
  fillKey: 'fill',
);

DimensionElement _dimension() => DimensionElement(
  id: 'd',
  from: vm.Vector3.zero(),
  to: vm.Vector3(100, 0, 0),
  drafting: DraftingConvention.isoOriented,
  format: DisplayFormat.metric,
  worldUnits: UnitSystem.metric,
  key: 'dimension',
);

BillboardContent _text(TextRequest request) => BillboardContent(
  value: request.text,
  widthPixels: request.text.length * 8.0,
  heightPixels: request.heightPixels,
);

ThermionSceneSetup _setup({String? iblAsset = 'ibl.ktx'}) => ThermionSceneSetup(
  space: _space,
  lighting: ThermionLighting(
    lights: [
      DirectLight.sun(
        color: LinearColor.neutralWhite,
        direction: Vector3(0, -1, 0),
      ),
    ],
    iblAsset: iblAsset,
    iblIntensity: 1000,
  ),
  initialCamera: CameraBasis.lookAt(
    position: vm.Vector3(0, -300, 300),
    target: vm.Vector3.zero(),
    convention: _convention,
  ),
  initialTarget: vm.Vector3.zero(),
  dimensionKey: 'dimension',
  calloutBorderWidth: 1,
  groundLabelText: _text,
  dimensionLabelText: _text,
);

BillboardMetadata _callout(String id, vm.Vector3 anchor) =>
    BillboardMetadata.callout(
      billboard: BillboardPrimitive(
        content: const BillboardContent(
          value: 'X 0.000',
          widthPixels: 64,
          heightPixels: 16,
        ),
        anchor: anchor,
        key: 'callout',
      ),
      calloutId: id,
      calloutQuadrant: CalloutQuadrant.topRight,
      leaderStyle: const LeaderLineStyle(),
      chromeKey: 'chrome',
    );

/// A renderer over fakes, and the fakes it draws through.
class _Fixture {
  _Fixture({
    _Viewer? viewer,
    bool initialized = true,
    String? iblAsset = 'ibl.ktx',
  }) : viewer = viewer ?? _Viewer() {
    lines = SceneLineService(
      createRenderer: (_, _) async => lineRenderer,
      groundGridStyleAssets: (body: 'body', edge: 'edge'),
    );
    converter = _Converter(lines);
    final services = ThermionSceneServices(
      converter: converter,
      lines: lines,
      meshMaterials: meshes,
      groundFills: fills,
      billboardMaterials: BillboardMaterialService(),
      rasterizer: rasterizer,
      programLines: builder,
    );
    renderer = initialized
        ? ThermionSceneRenderer.withViewer(
            this.viewer,
            services: services,
            setup: _setup(iblAsset: iblAsset),
            styles: const _Styles(SceneColor(1, 1, 1, 1)),
            filamentApp: app,
          )
        : ThermionSceneRenderer(
            createViewer: () async => this.viewer,
            loadAsset: (key) async => Uint8List(0),
            services: services,
            setup: _setup(iblAsset: iblAsset),
            styles: const _Styles(SceneColor(1, 1, 1, 1)),
            filamentApp: app,
          );
  }

  final _Viewer viewer;
  final app = _App();
  final lineRenderer = _Renderer();
  final meshes = _Materials('meshes');
  final fills = _Fills();
  final rasterizer = _Rasterizer();
  final builder = _Builder();
  late final SceneLineService lines;
  late final _Converter converter;
  late final ThermionSceneRenderer renderer;

  /// Initializes the line service, as the renderer's setup would.
  Future<void> startLines() => lines.initialize(viewer, (key) async {
    return Uint8List(0);
  });
}

void main() {
  setUp(_log.clear);

  group('ThermionSceneRenderer setup', () {
    test('creates the viewer and sets up materials and lights, and waits for '
        "a frame's lens", () async {
      final fixture = _Fixture(initialized: false);
      final renderer = fixture.renderer;
      expect(renderer.isInitialized, isFalse);
      expect(renderer.viewCamera, isNull);

      expect(await renderer.initialize(), isTrue);

      expect(renderer.isInitialized, isTrue);
      expect(renderer.viewer, same(fixture.viewer));
      expect(_log, ['initialize meshes', 'initialize fills']);
      expect(fixture.viewer.lights, hasLength(1));
      expect(fixture.viewer.ibl, 'ibl.ktx');
      // The renderer holds no lens of its own, so it projects nothing
      // until a frame hands it one.
      expect(fixture.viewer.camera.projections, isEmpty);
    });

    test('draws without the image-based light when it fails to load', () async {
      final fixture = _Fixture(
        viewer: _Viewer(failIbl: true),
        initialized: false,
      );

      expect(await fixture.renderer.initialize(), isTrue);
    });

    test('loads no image-based light when the setup has none', () async {
      final fixture = _Fixture(initialized: false, iblAsset: null);

      await fixture.renderer.initialize();

      expect(fixture.viewer.ibl, isNull);
    });

    test('reports a failed viewer', () async {
      final renderer = ThermionSceneRenderer(
        createViewer: () async => throw Exception('no GPU'),
        loadAsset: (key) async => Uint8List(0),
        services: ThermionSceneServices(
          converter: _Converter(SceneLineService()),
          lines: SceneLineService(),
          meshMaterials: _Materials('meshes'),
          groundFills: _Fills(),
          billboardMaterials: BillboardMaterialService(),
          rasterizer: _Rasterizer(),
          programLines: _Builder(),
        ),
        setup: _setup(),
        styles: const _Styles(SceneColor(1, 1, 1, 1)),
      );

      expect(await renderer.initialize(), isFalse);
      expect(renderer.isInitialized, isFalse);
    });

    /// @spec §spec:camera-lens — the renderer projects through the lens and
    /// viewport each frame hands it, and owns neither
    test("places the camera, and projects through each frame's lens and "
        'viewport only when either changes', () async {
      final fixture = _Fixture(initialized: false);
      await fixture.renderer.initialize();
      final camera = fixture.viewer.camera;
      const wider = 1.2;

      fixture.renderer.setCameraState(
        position: vm.Vector3(0, -100, 0),
        target: vm.Vector3.zero(),
      );
      fixture.renderer
        ..prepareFrame(_frame)
        ..prepareFrame(_frame)
        ..prepareFrame(_frameThrough(wider))
        ..prepareFrame(_frameThrough(wider))
        ..prepareFrame(
          FrameContext(
            viewportSize: vm.Vector2(400, 100),
            devicePixelRatio: 2,
            verticalFovRadians: wider,
          ),
        );
      await pumpEventQueue();

      // CNC -Y maps to Filament +Z.
      expect(camera.placements.single.z, closeTo(100, 1e-9));
      expect(camera.projections, [
        (vm.degrees(_lens), 800 / 600),
        (vm.degrees(wider), 800 / 600),
        (vm.degrees(wider), 4.0),
      ]);
      expect(fixture.lineRenderer.scales, [1.0, 2.0]);
      final view = fixture.renderer.viewCamera!;
      expect(view.target, vm.Vector3.zero());
    });

    test('keeps its projection while the viewport has no area', () async {
      final fixture = _Fixture(initialized: false);
      await fixture.renderer.initialize();
      FrameContext sized(double width, double height) => FrameContext(
        viewportSize: vm.Vector2(width, height),
        devicePixelRatio: 1,
        verticalFovRadians: _lens,
      );

      fixture.renderer
        ..prepareFrame(_frame)
        ..prepareFrame(sized(0, 500))
        ..prepareFrame(sized(double.infinity, 500))
        ..prepareFrame(_frame);
      await pumpEventQueue();

      expect(fixture.viewer.camera.projections, [
        (vm.degrees(_lens), 800 / 600),
      ]);
    });

    test('projects again through the same lens after a restart', () async {
      final fixture = _Fixture(initialized: false);
      await fixture.renderer.initialize();
      fixture.renderer.prepareFrame(_frame);

      fixture.renderer.dispose();
      await fixture.renderer.initialize();
      fixture.renderer.prepareFrame(_frame);
      await pumpEventQueue();

      expect(fixture.viewer.camera.projections, [
        (vm.degrees(_lens), 800 / 600),
        (vm.degrees(_lens), 800 / 600),
      ]);
      expect(fixture.lineRenderer.scales, [1.0, 1.0]);
    });

    test('ignores camera state and frames before it is initialized', () {
      final fixture = _Fixture(initialized: false);

      fixture.renderer
        ..setCameraState(
          position: vm.Vector3(0, -100, 0),
          target: vm.Vector3.zero(),
        )
        ..prepareFrame(_frame);

      expect(fixture.viewer.camera.placements, isEmpty);
    });

    test('ignores category updates before a viewer exists', () async {
      final fixture = _Fixture(initialized: false);

      await fixture.renderer.updateCategory('a', null);
      await fixture.renderer.recolorCategory(
        'a',
        const SceneCategory(name: 'a', elements: []),
      );

      expect(fixture.converter.converted, isEmpty);
    });
  });

  group('ThermionSceneRenderer categories', () {
    test('hangs every asset under its category root, placed by the '
        "category's transform", () async {
      final fixture = _Fixture();
      final asset = _Asset();
      fixture.converter.results['a'] = () => ThermionCategoryResult([asset]);
      final transform = vm.Matrix4.translation(vm.Vector3(1, 2, 3));
      fixture.renderer.setCategoryTransform('a', transform);

      await fixture.renderer.updateCategory('a', null);
      final root = fixture.app.parents[asset.entity]!;

      expect(fixture.app.transforms[root], _space.placement(transform));
      expect(fixture.converter.converted, ['a']);

      // An unchanged transform sets nothing; a new one moves the root.
      fixture.app.transforms.clear();
      fixture.renderer.setCategoryTransform('a', transform);
      expect(fixture.app.transforms, isEmpty);
      final moved = vm.Matrix4.translation(vm.Vector3(4, 5, 6));
      fixture.renderer.setCategoryTransform('a', moved);
      await pumpEventQueue();
      expect(fixture.app.transforms[root], _space.placement(moved));
    });

    /// @spec §spec:tool-activity-glyphs — the toolpath shows over the tool
    /// from below
    test('draws a category that stands above its origin last from above '
        'and first from below', () async {
      final fixture = _Fixture();
      final holder = _Asset();
      final cutter = _Asset();
      fixture.converter.results['tool'] = () =>
          ThermionCategoryResult([holder, cutter], lastDrawn: [holder]);
      fixture.renderer.setCategoryTransform(
        'tool',
        vm.Matrix4.translation(vm.Vector3(0, 0, 10)),
      );
      await fixture.renderer.updateCategory(
        'tool',
        const SceneCategory(
          name: 'tool',
          elements: [],
          standsAboveOrigin: true,
        ),
      );
      final priorities = fixture.viewer.priorities;
      void viewFrom(double z) => fixture.renderer
        ..setCameraState(
          position: vm.Vector3(0, -100, z),
          target: vm.Vector3(0, 0, 10),
        )
        ..prepareFrame(_frame);

      viewFrom(50);
      expect(
        priorities[holder.entity],
        ThermionObjectConverter.translucentMeshPriority,
      );
      // Below the tool's origin, though above the scene's.
      viewFrom(5);
      expect(
        priorities[holder.entity],
        ThermionObjectConverter.translucentMeshUndersidePriority,
      );
      expect(priorities, isNot(contains(cutter.entity)));

      // A frame from the same side sets nothing.
      priorities.clear();
      viewFrom(4);
      expect(priorities, isEmpty);
      viewFrom(50);
      expect(
        priorities[holder.entity],
        ThermionObjectConverter.translucentMeshPriority,
      );
    });

    test('leaves the order of a category that does not stand above its '
        'origin', () async {
      final fixture = _Fixture();
      final mesh = _Asset();
      fixture.converter.results['a'] = () =>
          ThermionCategoryResult([mesh], lastDrawn: [mesh]);
      await fixture.renderer.updateCategory(
        'a',
        const SceneCategory(name: 'a', elements: []),
      );

      fixture.renderer
        ..setCameraState(
          position: vm.Vector3(0, -100, -50),
          target: vm.Vector3.zero(),
        )
        ..prepareFrame(_frame);

      expect(fixture.viewer.priorities, isNot(contains(mesh.entity)));
    });

    test('a rebuild destroys the assets it replaces and their mesh '
        'instances', () async {
      final fixture = _Fixture();
      final first = _Asset();
      fixture.converter.results['a'] = () => ThermionCategoryResult([first]);
      await fixture.renderer.updateCategory('a', null);

      fixture.converter.results['a'] = () => ThermionCategoryResult([_Asset()]);
      await fixture.renderer.updateCategory('a', null);

      expect(fixture.viewer.destroyed, [first]);
      expect(_log, contains('destroy meshes a'));
    });

    test(
      'keeps the mesh instances when an asset survives its teardown',
      () async {
        final fixture = _Fixture(viewer: _Viewer(failDestroy: true));
        fixture.converter.results['a'] = () =>
            ThermionCategoryResult([_Asset()]);
        await fixture.renderer.updateCategory('a', null);

        await fixture.renderer.updateCategory('a', null);

        expect(_log, contains('clear meshes a'));
      },
    );

    test('applies only the newest of overlapping updates', () async {
      final fixture = _Fixture();
      final gate = Completer<void>();
      fixture.builder.gate = gate;
      const program = SceneCategory(
        name: 'a',
        elements: [_ProgramLines(_Program(1), null)],
      );

      final first = fixture.renderer.updateCategory('a', program);
      final second = fixture.renderer.updateCategory('a', program);
      gate.complete();
      await Future.wait([first, second]);

      expect(fixture.converter.converted, ['a']);
      expect(fixture.builder.calls, ['build a', 'build a']);
    });

    test('releases the program of a category built without one', () async {
      final fixture = _Fixture();

      await fixture.renderer.updateCategory('a', null);

      expect(fixture.builder.calls, ['release a']);
    });

    test("sends a category's progress to its progress-carrying lines, and "
        'to lines built later', () async {
      final fixture = _Fixture();
      await fixture.startLines();
      fixture.converter.drawsLines = true;
      fixture.renderer.setCategoryProgress('a', 0.25);

      await fixture.renderer.updateCategory('a', null);
      fixture.renderer.setCategoryProgress('a', null, windowEnd: 0.5);
      await pumpEventQueue();

      expect(fixture.lineRenderer.batches.single.progress, [
        (0.25, progressOff),
        (progressOff, 0.5),
      ]);
    });

    test('places markers at their pixel diameter each frame', () async {
      final fixture = _Fixture();
      final marker = _Asset();
      fixture.converter.results['a'] = () => ThermionCategoryResult(
        [marker],
        markers: {
          marker: MarkerFactory.create(
            position: vm.Vector3.zero(),
            convention: _convention,
            key: 'marker',
          ),
        },
      );
      await fixture.renderer.updateCategory('a', null);

      fixture.renderer.prepareFrame(_frame);

      expect(marker.transform, isNotNull);
    });

    /// @spec §spec:camera-lens — screen-space sizing reads the lens the
    /// framing reads
    test("sizes markers by the frame's lens", () async {
      final fixture = _Fixture();
      final marker = _Asset();
      fixture.converter.results['a'] = () => ThermionCategoryResult(
        [marker],
        markers: {
          marker: MarkerFactory.create(
            position: vm.Vector3.zero(),
            convention: _convention,
            key: 'marker',
          ),
        },
      );
      await fixture.renderer.updateCategory('a', null);
      const wider = 1.2;

      fixture.renderer.prepareFrame(_frame);
      final narrowScale = marker.transform!.getMaxScaleOnAxis();
      fixture.renderer.prepareFrame(_frameThrough(wider));
      final wideScale = marker.transform!.getMaxScaleOnAxis();

      // A pixel spans more of the scene through a wider lens, so the
      // marker grows in scene units to keep its pixel diameter.
      expect(
        wideScale / narrowScale,
        closeTo(math.tan(wider / 2) / math.tan(_lens / 2), 1e-9),
      );
    });
  });

  group('ThermionSceneRenderer recolor', () {
    SceneCategory program(int id) =>
        SceneCategory(name: 'a', elements: [_ProgramLines(_Program(id), null)]);

    Future<_Fixture> built() async {
      final fixture = _Fixture();
      await fixture.startLines();
      fixture.converter.drawsLines = true;
      await fixture.renderer.updateCategory('a', program(1));
      return fixture;
    }

    test('writes the new colors into the built lines', () async {
      final fixture = await built();

      await fixture.renderer.recolorCategory('a', program(1));

      expect(fixture.lineRenderer.batches.single.writes, hasLength(1));
      expect(fixture.converter.converted, ['a']);
    });

    test('rebuilds a category whose program changed', () async {
      final fixture = await built();

      await fixture.renderer.recolorCategory('a', program(2));

      expect(fixture.converter.converted, ['a', 'a']);
    });

    test('rebuilds when the line layout changed', () async {
      final fixture = await built();
      fixture.builder.recolors = () => [
        LineBatchColors(hasVertexColors: true, colors: Float32List(32)),
      ];

      await fixture.renderer.recolorCategory('a', program(1));

      expect(fixture.converter.converted, ['a', 'a']);
    });

    test('rebuilds when the batch count or vertex colors changed', () async {
      final fixture = await built();
      fixture.builder.recolors = () => [
        LineBatchColors(hasVertexColors: false, colors: Float32List(16)),
      ];
      await fixture.renderer.recolorCategory('a', program(1));
      fixture.builder.recolors = () => [
        LineBatchColors(hasVertexColors: true, colors: Float32List(16)),
        LineBatchColors(hasVertexColors: true, colors: Float32List(16)),
      ];
      await fixture.renderer.recolorCategory('a', program(1));

      expect(fixture.converter.converted, ['a', 'a', 'a']);
    });

    test('rebuilds when a buffer is not writable', () async {
      final fixture = await built();
      fixture.lineRenderer.batches.single.colorsWritable = false;

      await fixture.renderer.recolorCategory('a', program(1));

      expect(fixture.converter.converted, ['a', 'a']);
    });

    test('rebuilds a category with no lines built', () async {
      final fixture = _Fixture();

      await fixture.renderer.recolorCategory(
        'a',
        const SceneCategory(name: 'a', elements: []),
      );

      expect(fixture.converter.converted, ['a']);
    });
  });

  group('ThermionSceneRenderer callouts', () {
    late _Fixture fixture;
    late _Asset near;
    late _Asset far;
    late _Texture texture;

    setUp(() async {
      fixture = _Fixture();
      await fixture.startLines();
      near = _Asset('near');
      far = _Asset('far');
      texture = _Texture();
      final nearMeta = _callout('near', vm.Vector3(0, 100, 0));
      fixture.converter.results['a'] = () => ThermionCategoryResult(
        [near, far],
        billboardMetadata: {
          near: nearMeta,
          far: _callout('far', vm.Vector3(0, 900, 0)),
        },
        calloutBillboardResults: {
          'near': BillboardConversionResult(
            asset: near,
            texture: texture,
            metadata: nearMeta,
          ),
        },
      );
      await fixture.renderer.updateCategory('a', null);
    });

    test('draws a leader and border per callout, in its chrome color at '
        'its opacity', () {
      fixture.renderer.prepareFrame(_frame);

      // Two leader segments and four border segments per callout.
      final chrome = fixture.lineRenderer.batches;
      expect(chrome, hasLength(12));
      for (final batch in chrome) {
        expect(batch.colors.single.r, 1);
        expect((batch.assets.single as _Asset).transform, isNotNull);
      }
      expect(near.transform, isNotNull);

      // A second frame from the same camera leaves the opacity as it is.
      fixture.renderer.prepareFrame(_frame);
      for (final batch in chrome) {
        expect(batch.colors, hasLength(1));
      }
    });

    /// @spec §spec:camera-lens — screen-space sizing reads the lens the
    /// framing reads
    test("sizes each label by the frame's lens", () {
      const wider = 1.2;

      fixture.renderer.prepareFrame(_frame);
      final narrowScale = near.transform!.getMaxScaleOnAxis();
      fixture.renderer.prepareFrame(_frameThrough(wider));
      final wideScale = near.transform!.getMaxScaleOnAxis();

      expect(
        wideScale / narrowScale,
        closeTo(math.tan(wider / 2) / math.tan(_lens / 2), 1e-9),
      );
    });

    test('draws the nearer callout on top', () {
      fixture.renderer.prepareFrame(_frame);

      final priorities = fixture.viewer.priorities;
      expect(priorities[near.entity], greaterThan(priorities[far.entity]!));
    });

    /// @spec §spec:memoized-derivations — the priorities are keyed by the
    /// assets they were applied to, so a rebuild's assets take them
    test('gives a rebuilt callout the draw order of the one it '
        'replaces', () async {
      fixture.renderer.prepareFrame(_frame);
      final nearAgain = _Asset('near');
      final farAgain = _Asset('far');
      final nearMeta = _callout('near', vm.Vector3(0, 100, 0));
      fixture.converter.results['a'] = () => ThermionCategoryResult(
        [nearAgain, farAgain],
        billboardMetadata: {
          nearAgain: nearMeta,
          farAgain: _callout('far', vm.Vector3(0, 900, 0)),
        },
      );
      await fixture.renderer.updateCategory('a', null);

      fixture.renderer.prepareFrame(_frame);

      final priorities = fixture.viewer.priorities;
      expect(
        priorities[nearAgain.entity],
        greaterThan(priorities[farAgain.entity]!),
      );
    });

    test('redraws live text in place, newest first', () async {
      final gate = Completer<void>();
      fixture.rasterizer.gate = gate;

      fixture.renderer
        ..updateCalloutText('near', 'X 1.000')
        ..updateCalloutText('near', 'X 2.000')
        ..updateCalloutText('near', 'X 3.000')
        ..updateCalloutText('near', 'X 3.000');
      gate.complete();
      await fixture.renderer.pendingCalloutTextUpdate;

      expect(fixture.rasterizer.drawn, ['X 1.000', 'X 3.000']);
      expect(texture.writes, 2);
    });

    test(
      'draws text set before a rebuild once the callout is rebuilt',
      () async {
        fixture.renderer.updateCalloutText('far', 'Y 1.000');
        await pumpEventQueue();
        expect(fixture.rasterizer.drawn, isEmpty);

        fixture.renderer.updateCalloutText('near', 'X 9.000');
        await fixture.renderer.pendingCalloutTextUpdate;
        fixture.rasterizer.drawn.clear();
        await fixture.renderer.updateCategory('a', null);
        await fixture.renderer.pendingCalloutTextUpdate;

        expect(fixture.rasterizer.drawn, ['X 9.000']);
      },
    );

    test('drops a redraw whose callout was torn down meanwhile', () async {
      final gate = Completer<void>();
      fixture.rasterizer.gate = gate;
      fixture.renderer.updateCalloutText('near', 'X 1.000');

      fixture.converter.results.remove('a');
      await fixture.renderer.updateCategory('a', null);
      gate.complete();
      await fixture.renderer.pendingCalloutTextUpdate;

      expect(texture.writes, 0);
    });
  });

  group('ThermionSceneRenderer measurements', () {
    test('redraws a ground grid only when its step changes, and releases '
        'the grid it replaces', () async {
      final fixture = _Fixture();
      fixture.converter.results['m'] = () =>
          ThermionCategoryResult(const [], groundPlanes: [_ground()]);
      await fixture.renderer.updateCategory('m', null);

      fixture.renderer.prepareFrame(_frame);
      await fixture.renderer.pendingGroundRebuild;
      fixture.renderer.prepareFrame(_frame);
      await fixture.renderer.pendingGroundRebuild;
      expect(fixture.converter.converted, ['m', 'm/ground/g#0']);
      expect(fixture.converter.fades.last!.radius, 200);

      fixture.renderer.setCameraState(
        position: vm.Vector3(0, -5000, 5000),
        target: vm.Vector3.zero(),
      );
      fixture.renderer.prepareFrame(_frame);
      await fixture.renderer.pendingGroundRebuild;

      expect(fixture.converter.converted.last, 'm/ground/g#1');
      expect(_log, contains('destroy fills m/ground/g#0'));
    });

    /// @spec §spec:camera-lens — the ground grid's step reads the lens the
    /// framing reads
    test('a wider lens redraws the ground grid at the step it shows', () async {
      const wider = 2.4;
      final fixture = _Fixture();
      fixture.converter.results['m'] = () =>
          ThermionCategoryResult(const [], groundPlanes: [_ground()]);
      await fixture.renderer.updateCategory('m', null);
      fixture.renderer.prepareFrame(_frame);
      await fixture.renderer.pendingGroundRebuild;
      fixture.renderer.prepareFrame(_frame);
      await fixture.renderer.pendingGroundRebuild;
      expect(fixture.converter.converted, ['m', 'm/ground/g#0']);

      // A lens several times wider shows several times the ground per
      // pixel, which crosses a step boundary.
      fixture.renderer.prepareFrame(_frameThrough(wider));
      await fixture.renderer.pendingGroundRebuild;

      expect(fixture.converter.converted.last, 'm/ground/g#1');
    });

    /// @spec §spec:memoized-derivations — the grid drawn is keyed by its
    /// step and the resolver its colors and label style come from
    test('a new style resolver redraws the grid at the same step', () async {
      final fixture = _Fixture();
      fixture.converter.results['m'] = () =>
          ThermionCategoryResult(const [], groundPlanes: [_ground()]);
      await fixture.renderer.updateCategory('m', null);
      fixture.renderer.prepareFrame(_frame);
      await fixture.renderer.pendingGroundRebuild;
      final styles = fixture.converter.styles;

      // The resolver drawn keeps the grid; another one redraws it.
      fixture.renderer
        ..setStyleResolver(styles)
        ..prepareFrame(_frame);
      await fixture.renderer.pendingGroundRebuild;
      expect(fixture.converter.converted, hasLength(2));
      fixture.renderer
        ..setStyleResolver(const _Styles(SceneColor(1, 0, 0, 1)))
        ..prepareFrame(_frame);
      await fixture.renderer.pendingGroundRebuild;

      expect(fixture.converter.converted, hasLength(3));
      expect(
        fixture.converter.styles.colorOf(null),
        const SceneColor(1, 0, 0, 1),
      );
    });

    // The app restyles the labels before it hands the renderer the
    // resolver of the new theme, so a theme whose ground colors match the
    // old one's still draws the grid's labels in its own style.
    test('a new style resolver with the same ground colors redraws the '
        'grid', () async {
      final fixture = _Fixture();
      fixture.converter.results['m'] = () =>
          ThermionCategoryResult(const [], groundPlanes: [_ground()]);
      await fixture.renderer.updateCategory('m', null);
      fixture.renderer.prepareFrame(_frame);
      await fixture.renderer.pendingGroundRebuild;
      final color = fixture.converter.styles.colorOf(null);

      fixture.renderer
        ..setStyleResolver(_RestyledLabels(color))
        ..prepareFrame(_frame);
      await fixture.renderer.pendingGroundRebuild;

      expect(fixture.converter.converted, hasLength(3));
    });

    test('tearing down a category releases its ground grid', () async {
      final fixture = _Fixture();
      fixture.converter.results['m'] = () =>
          ThermionCategoryResult(const [], groundPlanes: [_ground()]);
      await fixture.renderer.updateCategory('m', null);
      fixture.renderer.prepareFrame(_frame);
      await fixture.renderer.pendingGroundRebuild;

      fixture.converter.results.remove('m');
      await fixture.renderer.updateCategory('m', null);

      expect(_log, contains('destroy fills m/ground/g#0'));
    });

    test('a dimension places its pool, hides the rest, and draws its label '
        'once', () async {
      final fixture = _Fixture();
      await fixture.startLines();
      final label = _Asset('label');
      fixture.converter.results['m'] = () =>
          ThermionCategoryResult(const [], dimensions: [_dimension()]);
      fixture.converter.dimensionLabel = BillboardAsset(
        asset: label,
        texture: _Texture(),
      );
      await fixture.renderer.updateCategory('m', null);

      fixture.renderer.prepareFrame(_frame);
      await pumpEventQueue();
      fixture.renderer.prepareFrame(_frame);
      await pumpEventQueue();

      final pool = fixture.lineRenderer.batches;
      expect(pool, hasLength(DimensionElement.maxLines));
      expect(pool.where((b) => b.transform != null), isNotEmpty);
      expect(pool.where((b) => b.visible == false), isNotEmpty);
      expect(label.transform, isNotNull);

      // A camera behind the dimension collapses its label.
      fixture.renderer.setCameraState(
        position: vm.Vector3(50, 300, 0),
        target: vm.Vector3(50, 600, 0),
      );
      fixture.renderer.prepareFrame(_frame);
      expect(label.transform!.getMaxScaleOnAxis(), 0);
    });
  });

  group('ThermionSceneRenderer movable segments', () {
    late _Fixture fixture;

    setUp(() async {
      fixture = _Fixture();
      await fixture.startLines();
      await fixture.renderer.updateCategory(
        'r',
        SceneCategory(
          name: 'r',
          elements: [
            MovableSegmentsElement(
              segments: [
                MovableSegment(
                  id: 's0',
                  start: vm.Vector3.zero(),
                  end: vm.Vector3(10, 0, 0),
                ),
              ],
              key: 'route',
              opacity: 0.5,
            ),
          ],
        ),
      );
    });

    test('draws each segment dimmed at its endpoints', () {
      fixture.renderer.prepareFrame(_frame);

      final batch = fixture.lineRenderer.batches.single;
      expect(batch.colors.single.g, closeTo(0.5, 1e-9));
      final transform = (batch.assets.single as _Asset).transform!;
      expect(
        transform.transformed3(vm.Vector3(1, 0, 0)),
        _space.point(vm.Vector3(10, 0, 0)),
      );
    });

    test('moves the segments and dims them without rebuilding', () async {
      fixture.renderer
        ..updateLineEndpoints('r', [(vm.Vector3.zero(), vm.Vector3(0, 5, 0))])
        ..setCategoryOpacity('r', 0.5)
        ..setCategoryOpacity('r', 0.25)
        ..prepareFrame(_frame);
      await pumpEventQueue();

      final batch = fixture.lineRenderer.batches.single;
      expect(batch.colors.last.g, closeTo(0.25, 1e-9));
      final transform = (batch.assets.single as _Asset).transform!;
      expect(
        transform.transformed3(vm.Vector3(1, 0, 0)),
        _space.point(vm.Vector3(0, 5, 0)),
      );
      expect(fixture.converter.converted, ['r']);
    });

    test('endpoints and opacity set while a rebuild is in flight apply once '
        'it lands', () async {
      final rebuilt = fixture.renderer.updateCategory(
        'r',
        SceneCategory(
          name: 'r',
          elements: [
            MovableSegmentsElement(
              segments: [
                MovableSegment(
                  id: 's0',
                  start: vm.Vector3.zero(),
                  end: vm.Vector3(10, 0, 0),
                ),
              ],
              key: 'route',
            ),
          ],
        ),
      );
      fixture.renderer
        ..updateLineEndpoints('r', [(vm.Vector3.zero(), vm.Vector3(0, 5, 0))])
        ..setCategoryOpacity('r', 0.25);
      await rebuilt;
      await pumpEventQueue();
      fixture.renderer.prepareFrame(_frame);

      final batch = fixture.lineRenderer.batches.last;
      expect(batch.colors.last.g, closeTo(0.25, 1e-9));
      final transform = (batch.assets.single as _Asset).transform!;
      expect(
        transform.transformed3(vm.Vector3(1, 0, 0)),
        _space.point(vm.Vector3(0, 5, 0)),
      );
    });

    test('ignores updates of another count, or to another category', () {
      final records = <LogRecord>[];
      final subscription = Logger.root.onRecord.listen(records.add);
      Logger.root.level = Level.ALL;

      fixture.renderer
        ..updateLineEndpoints('r', const [])
        ..updateLineEndpoints('other', const [])
        ..setCategoryOpacity('other', 0.5);
      unawaited(subscription.cancel());

      expect(records.map((r) => r.message), [
        contains('count mismatch'),
        contains('unsupported: other'),
        contains('unsupported: other'),
      ]);
    });
  });

  group('ThermionSceneRenderer dispose', () {
    test(
      'releases the lines, then the viewer, the roots and the materials',
      () async {
        final fixture = _Fixture();
        await fixture.startLines();
        fixture.converter.results['a'] = () =>
            ThermionCategoryResult([_Asset()]);
        await fixture.renderer.updateCategory('a', null);
        _log.clear();

        fixture.renderer.dispose();
        await pumpEventQueue();

        expect(fixture.renderer.isInitialized, isFalse);
        expect(fixture.renderer.viewer, isNull);
        expect(fixture.builder.calls.last, 'dispose');
        expect(_log, [
          'dispose lines',
          'dispose viewer',
          'destroy root 1000',
          'dispose meshes',
          'dispose fills',
        ]);
      },
    );

    test('a renderer that never had a viewer stops its builder alone', () {
      final fixture = _Fixture(initialized: false);

      fixture.renderer.dispose();

      expect(fixture.builder.calls, ['dispose']);
      expect(_log, isEmpty);
    });
  });
}
