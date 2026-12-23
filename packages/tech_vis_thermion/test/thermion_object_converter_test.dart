import 'package:mocktail/mocktail.dart';
import 'package:tech_lines/tech_lines.dart'
    show
        ConsumerStyle,
        LineBatch,
        LineSegments,
        LineStyle,
        LinearRgba,
        PackedLines,
        packLineSegments;
import 'package:tech_vis/tech_vis.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:tech_vis_thermion/tech_vis_thermion.dart';
import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

const _convention = CoordinateConvention(
  up: SpatialAxis.z,
  handedness: Handedness.right,
);
final _space = FilamentSpace(_convention);

class _MockLines extends Mock implements SceneLineService {}

class _MockBatch extends Mock implements LineBatch {}

class _MockFill extends Mock implements GroundFillMaterialService {}

class _GroundStyle implements ConsumerStyle {
  @override
  String get name => 'ground_grid';
}

/// Answers every call with a completed future, and records transforms.
class _Inert
    implements
        ThermionAsset<dynamic>,
        Texture<dynamic>,
        TextureSampler,
        MaterialInstance<dynamic> {
  _Inert([this.entityId = 1]);

  final int entityId;
  final transforms = <vm.Matrix4>[];
  final floats4 = <String, List<double>>{};

  @override
  ThermionEntity get entity => entityId;

  @override
  Future<void> setTransform(
    vm.Matrix4 transform, {
    ThermionEntity? entity,
  }) async => transforms.add(transform.clone());

  @override
  Future<void> setParameterFloat4(
    String name,
    double x,
    double y,
    double z,
    double w,
  ) async => floats4[name] = [x, y, z, w];

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _Material implements Material<dynamic> {
  final instances = <_Inert>[];

  @override
  Future<MaterialInstance<dynamic>> createInstance() async {
    final instance = _Inert();
    instances.add(instance);
    return instance;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// A Filament app that hands out inert unlit materials and textures.
class _App implements FilamentApp<dynamic> {
  final unlit = <_Inert>[];

  /// Records and returns a new unlit instance.
  _Inert _newUnlit() {
    final instance = _Inert();
    unlit.add(instance);
    return instance;
  }

  @override
  Future<MaterialInstance<dynamic>> createUnlitMaterialInstance() async =>
      _newUnlit();

  @override
  Future<MaterialInstance<dynamic>> createUbershaderMaterialInstance({
    bool doubleSided = false,
    bool unlit = false,
    bool hasVertexColors = false,
    bool hasBaseColorTexture = false,
    bool hasNormalTexture = false,
    bool hasOcclusionTexture = false,
    bool hasEmissiveTexture = false,
    bool useSpecularGlossiness = false,
    AlphaMode alphaMode = AlphaMode.OPAQUE,
    bool enableDiagnostics = false,
    bool hasMetallicRoughnessTexture = false,
    int metallicRoughnessUV = 0,
    int baseColorUV = 0,
    bool hasClearCoatTexture = false,
    int clearCoatUV = 0,
    bool hasClearCoatRoughnessTexture = false,
    int clearCoatRoughnessUV = 0,
    bool hasClearCoatNormalTexture = false,
    int clearCoatNormalUV = 0,
    bool hasClearCoat = false,
    bool hasTransmission = false,
    bool hasTextureTransforms = false,
    int emissiveUV = 0,
    int aoUV = 0,
    int normalUV = 0,
    bool hasTransmissionTexture = false,
    int transmissionUV = 0,
    bool hasSheenColorTexture = false,
    int sheenColorUV = 0,
    bool hasSheenRoughnessTexture = false,
    int sheenRoughnessUV = 0,
    bool hasVolumeThicknessTexture = false,
    int volumeThicknessUV = 0,
    bool hasSheen = false,
    bool hasIOR = false,
    bool hasVolume = false,
  }) async => _newUnlit();

  @override
  Future<Texture<dynamic>> createTexture(
    int width,
    int height, {
    int depth = 1,
    int levels = 1,
    Set<TextureUsage> flags = const {TextureUsage.TEXTURE_USAGE_SAMPLEABLE},
    TextureSamplerType textureSamplerType = TextureSamplerType.SAMPLER_2D,
    TextureFormat textureFormat = TextureFormat.RGBA32F,
    int? importedTextureHandle,
  }) async => _Inert();

  @override
  Future<TextureSampler> createTextureSampler({
    TextureMinFilter minFilter = TextureMinFilter.LINEAR,
    TextureMagFilter magFilter = TextureMagFilter.LINEAR,
    TextureWrapMode wrapS = TextureWrapMode.CLAMP_TO_EDGE,
    TextureWrapMode wrapT = TextureWrapMode.CLAMP_TO_EDGE,
    TextureWrapMode wrapR = TextureWrapMode.CLAMP_TO_EDGE,
    double anisotropy = 0.0,
    TextureCompareMode compareMode = TextureCompareMode.NONE,
    TextureCompareFunc compareFunc = TextureCompareFunc.LESS_EQUAL,
  }) async => _Inert();

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// A viewer that records the geometry, models and priorities asked of it.
class _Viewer implements ThermionViewer {
  final geometries = <(Geometry, List<MaterialInstance<dynamic>?>?)>[];
  final created = <_Inert>[];
  final gltfs = <String>[];
  final priorities = <(ThermionEntity, int)>[];
  late final model = _Inert(7);

  @override
  Future<ThermionAsset<dynamic>> createGeometry(
    Geometry geometry, {
    List<MaterialInstance<dynamic>?>? materialInstances,
    bool keepData = false,
    bool addToScene = true,
  }) async {
    geometries.add((geometry, materialInstances));
    final asset = _Inert(100 + created.length);
    created.add(asset);
    return asset;
  }

  @override
  Future<ThermionAsset<dynamic>> loadGltf(
    String uri, {
    bool addToScene = true,
    int initialInstances = 1,
    bool releaseSourceData = false,
    Set<SceneAssetGeometryCapability> requiredGeometryCapabilities = const {},
    String? resourceUri,
    bool loadAsync = false,
  }) async {
    gltfs.add(uri);
    return model;
  }

  @override
  Future<void> setPriority(ThermionEntity entity, int priority) async =>
      priorities.add((entity, priority));

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// Gives each key a color of its own and every line one pixel.
class _Styles implements SceneStyleResolver {
  static const _colors = {
    'x': SceneColor(1, 0, 0, 1),
    'y': SceneColor(0, 1, 0, 1),
    'grid': SceneColor(0.5, 0.5, 0.5, 1),
    'fill': SceneColor(0.2, 0.3, 0.4, 0.25),
    'quad': SceneColor(0, 0, 1, 1),
    'label': SceneColor(1, 1, 1, 1),
  };

  @override
  SceneColor colorOf(Object? key) =>
      _colors[key] ?? const SceneColor(0, 0, 0, 1);

  @override
  SceneLineStyle lineStyleOf(Object? key) => key == 'glyph'
      ? const SceneLineStyle(widthPixels: 1, priority: 7)
      : const SceneLineStyle(widthPixels: 1);
}

/// A rasterizer that draws every content but 'skip' as a 2 by 1 image,
/// and gives 'live' content a fixed texture.
class _Rasterizer implements BillboardRasterizer {
  final calls = <(BillboardContent, Object?, BillboardTextureSize?)>[];

  @override
  BillboardTextureSize? liveTextureSize(BillboardContent content) =>
      content.value == 'live' ? (width: 8, height: 4) : null;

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
    calls.add((content, key, size));
    if (content.value == 'skip') return null;
    final width = size?.width ?? 2;
    final height = size?.height ?? 1;
    return BillboardImage(
      pixels: Uint8List(width * height * 4),
      width: width,
      height: height,
    );
  }
}

/// One packed batch per key, in key order, through a source that reads
/// the key of each line and carries progress for key 'y'.
List<PackedLineBatch> _pack(List<LinePrimitive> lines) =>
    packLineBatches(lines, _Data(lines), space: _space);

final class _Data implements LineDataSource {
  _Data(this.lines);

  final List<LinePrimitive> lines;

  @override
  Object batchKeyOf(int i) => lines[i].key!;

  @override
  SceneColor? colorOf(int i) => null;

  @override
  bool hasProgress(int i) => lines[i].key == 'y';

  @override
  double progressStartOf(int i) => 0;

  @override
  double progressEndOf(int i) => 1;

  @override
  bool vertexColorsOf(int i) => false;

  @override
  bool fadesWithGround(Object batchKey) => batchKey == 'grid';
}

LinePrimitive _line(Object key, {double y = 0}) => LinePrimitive(
  start: vm.Vector3(0, y, 0),
  end: vm.Vector3(10, y, 0),
  widthPixels: 1,
  key: key,
);

const _content = BillboardContent(
  value: 'text',
  widthPixels: 20,
  heightPixels: 10,
);

GroundPlaneElement _ground() => GroundPlaneElement(
  id: 'g',
  origin: vm.Vector3(10, 20, 5),
  patch: const CircularGroundPatch(radius: 80),
  convention: _convention,
  format: DisplayFormat.metric,
  worldUnits: UnitSystem.metric,
  minorKey: 'grid',
  majorKey: 'grid',
  labelKey: 'label',
  fillKey: 'fill',
);

TriangleMesh _triangle() => TriangleMesh(
  positions: Float32List.fromList([0, 0, 0, 1, 0, 0, 0, 1, 0]),
  normals: Float32List.fromList([0, 0, 1, 0, 0, 1, 0, 0, 1]),
  indices: Uint16List.fromList([0, 1, 2]),
);

void main() {
  setUpAll(() {
    registerFallbackValue(
      packLineSegments(LineSegments(endpoints: Float32List(6)), widthPixels: 1),
    );
    registerFallbackValue(
      const LineStyle(widthPixels: 1, color: LinearRgba(1, 1, 1)),
    );
    registerFallbackValue(const SceneColor(1, 1, 1, 1));
    registerFallbackValue(
      GroundFadeParameters(
        center: vm.Vector3.zero(),
        u: vm.Vector3(1, 0, 0),
        v: vm.Vector3(0, 0, -1),
        radius: 1,
      ),
    );
    registerFallbackValue(<double>[]);
  });

  late _App app;
  late _Viewer viewer;
  late _MockLines lines;
  late _MockFill fill;
  late _Rasterizer rasterizer;
  late _Material billboardMaterial;
  late List<String> meshRequests;
  late List<double> meshOpacities;
  late MaterialInstance<dynamic>? meshInstance;
  late List<(String, Object)> shadedRequests;
  late MaterialInstance<dynamic>? shadedInstance;
  late List<
    ({
      PackedLines lines,
      LineStyle style,
      String category,
      bool carriesProgress,
    })
  >
  requests;
  late List<_MockBatch> batches;
  late ThermionObjectConverter converter;

  setUp(() {
    app = _App();
    FilamentApp.instance = app;
    viewer = _Viewer();
    lines = _MockLines();
    fill = _MockFill();
    rasterizer = _Rasterizer();
    billboardMaterial = _Material();
    meshRequests = [];
    meshOpacities = [];
    meshInstance = _Inert();
    shadedRequests = [];
    shadedInstance = _Inert();
    requests = [];
    batches = [];
    when(
      () => lines.createBatch(
        any(),
        any(),
        category: any(named: 'category'),
        carriesProgress: any(named: 'carriesProgress'),
        consumerStyle: any(named: 'consumerStyle'),
      ),
    ).thenAnswer((invocation) async {
      requests.add((
        lines: invocation.positionalArguments[0] as PackedLines,
        style: invocation.positionalArguments[1] as LineStyle,
        category: invocation.namedArguments[#category] as String,
        carriesProgress:
            invocation.namedArguments[#carriesProgress] as bool? ?? false,
      ));
      final batch = _MockBatch();
      when(() => batch.assets).thenReturn([_Inert()]);
      when(
        () => batch.setStyleParameter(any(), any()),
      ).thenAnswer((_) async {});
      batches.add(batch);
      return batch;
    });
    when(() => lines.groundGridStyle).thenReturn(null);
    converter = ThermionObjectConverter(
      lines,
      space: _space,
      rasterizer: rasterizer,
      styles: _Styles(),
      packLines: _pack,
      meshMaterial: (category, {opacity = 1.0}) async {
        meshRequests.add(category);
        meshOpacities.add(opacity);
        return meshInstance;
      },
      shadedMeshMaterial: (category, shading) async {
        shadedRequests.add((category, shading));
        return shadedInstance;
      },
      groundFillMaterialService: fill,
      billboardMaterialService: BillboardMaterialService.withMaterial(
        billboardMaterial,
      ),
    );
  });

  tearDown(() => FilamentApp.instance = null);

  /// @spec §spec:renderer-interface — the Thermion implementation draws each scene element
  group('ThermionObjectConverter', () {
    test('draws nothing for a missing or empty category', () async {
      expect(
        (await converter.convertCategory(
          viewer,
          null,
          categoryName: 'c',
        )).assets,
        isEmpty,
      );
      expect(
        (await converter.convertCategory(
          viewer,
          const SceneCategory(name: 'c', elements: []),
          categoryName: 'c',
        )).assets,
        isEmpty,
      );
    });

    test('packs its own lines with the packer and draws a batch per key in '
        "the key's linear color", () async {
      final result = await converter.convertCategory(
        viewer,
        SceneCategory(
          name: 'c',
          elements: [
            PrimitiveElement(_line('x')),
            PrimitiveElement(_line('y', y: 1)),
            PrimitiveElement(_line('x', y: 2)),
          ],
        ),
        categoryName: 'c',
      );

      expect(requests.map((r) => r.lines.segmentCount), [2, 1]);
      expect(requests.map((r) => r.style.color), [
        linearRgbaOf(const SceneColor(1, 0, 0, 1)),
        linearRgbaOf(const SceneColor(0, 1, 0, 1)),
      ]);
      expect(requests.every((r) => r.category == 'c'), isTrue);
      verify(
        () => lines.createBatch(
          any(),
          any(),
          category: 'c',
          carriesProgress: true,
          consumerStyle: any(named: 'consumerStyle'),
        ),
      ).called(1);
      expect(result.lineBatches.map((b) => b.batch), batches);
      expect(result.assets, hasLength(2));
    });

    test(
      "draws each batch at its key's priority, or the line default",
      () async {
        final result = await converter.convertCategory(
          viewer,
          SceneCategory(
            name: 'c',
            elements: [
              PrimitiveElement(_line('x')),
              PrimitiveElement(_line('glyph', y: 1)),
            ],
          ),
          categoryName: 'c',
        );

        expect(requests.map((r) => r.style.priority), [
          LineStyle.defaultPriority,
          7,
        ]);
        // The batch drawn with the translucent meshes moves with them.
        expect(result.lastDrawn, result.lineBatches.last.assets);
      },
    );

    test('fades the lines behind the progress cursor rather than darken '
        'them', () async {
      await converter.convertCategory(
        viewer,
        SceneCategory(
          name: 'c',
          elements: [
            PrimitiveElement(_line('x')),
            PrimitiveElement(_line('y', y: 1)),
          ],
        ),
        categoryName: 'c',
      );

      final traveled = requests.where((r) => r.carriesProgress);
      expect(traveled, isNotEmpty);
      for (final r in traveled) {
        expect(r.style.progressDim, 1);
        expect(r.style.progressFade, traveledFade);
        // The window glows instead, which reads over any background.
        expect(r.style.progressBoost, 1);
      }
    });

    test('draws the packed lines it is given in place of its own', () async {
      final packed = _pack([_line('y')]);

      await converter.convertCategory(
        viewer,
        SceneCategory(name: 'c', elements: [PrimitiveElement(_line('x'))]),
        categoryName: 'c',
        packedLines: packed,
      );

      expect(requests.single.lines, same(packed.single.lines));
    });

    test('stops drawing lines once the line materials are missing', () async {
      when(
        () => lines.createBatch(
          any(),
          any(),
          category: any(named: 'category'),
          carriesProgress: any(named: 'carriesProgress'),
          consumerStyle: any(named: 'consumerStyle'),
        ),
      ).thenAnswer((_) async => null);

      final result = await converter.convertCategory(
        viewer,
        SceneCategory(
          name: 'c',
          elements: [
            PrimitiveElement(_line('x')),
            PrimitiveElement(_line('y')),
          ],
        ),
        categoryName: 'c',
      );

      expect(result.lineBatches, isEmpty);
      verify(
        () => lines.createBatch(
          any(),
          any(),
          category: any(named: 'category'),
          carriesProgress: any(named: 'carriesProgress'),
          consumerStyle: any(named: 'consumerStyle'),
        ),
      ).called(1);
    });

    test('under a ground fade, draws the batches packed to fade with the '
        'ground in the ground grid style with the fade set', () async {
      final style = _GroundStyle();
      when(() => lines.groundGridStyle).thenReturn(style);
      final fade = GroundFadeParameters.ofElement(_ground(), _space);

      await converter.convertCategory(
        viewer,
        SceneCategory(
          name: 'g',
          elements: [
            PrimitiveElement(_line('grid')),
            PrimitiveElement(_line('x')),
          ],
        ),
        categoryName: 'g',
        groundFade: fade,
      );

      verify(
        () => lines.createBatch(
          any(),
          any(),
          category: 'g',
          carriesProgress: any(named: 'carriesProgress'),
          consumerStyle: style,
        ),
      ).called(1);
      verify(
        () => lines.createBatch(
          any(),
          any(),
          category: 'g',
          carriesProgress: any(named: 'carriesProgress'),
          consumerStyle: any(named: 'consumerStyle', that: isNull),
        ),
      ).called(1);
      for (final MapEntry(:key, :value) in fade.values.entries) {
        verify(() => batches.first.setStyleParameter(key, value)).called(1);
      }
      verifyNever(() => batches.last.setStyleParameter(any(), any()));
    });

    test('draws a quad and a marker unlit in their key colors', () async {
      final marker = MarkerFactory.create(
        position: vm.Vector3(1, 2, 3),
        convention: _convention,
        diameterPixels: 8,
        key: 'quad',
      );
      final result = await converter.convertCategory(
        viewer,
        SceneCategory(
          name: 'c',
          elements: [
            PrimitiveElement(
              QuadPrimitive(
                corners: [
                  vm.Vector3(0, 0, 0),
                  vm.Vector3(1, 0, 0),
                  vm.Vector3(1, 1, 0),
                  vm.Vector3(0, 1, 0),
                ],
                key: 'quad',
              ),
            ),
            PrimitiveElement(marker),
          ],
        ),
        categoryName: 'c',
      );

      expect(viewer.geometries, hasLength(2));
      expect(app.unlit.map((m) => m.floats4['baseColorFactor']), [
        [0, 0, 1, 1],
        [0, 0, 1, 1],
      ]);
      expect(result.markers.values.single, same(marker));
      expect(viewer.created.last.transforms.single, isNotNull);
    });

    test('asks the factory for a mesh material at the mesh opacity', () async {
      final mesh = MeshPrimitive(
        mesh: _triangle(),
        key: 'holder',
        opacity: 0.5,
      );

      await converter.convertCategory(
        viewer,
        SceneCategory(name: 'tool', elements: [PrimitiveElement(mesh)]),
        categoryName: 'tool',
      );

      expect(meshOpacities, [0.5]);
    });

    test('draws a mesh in the material the factory makes, converted to '
        'Filament once', () async {
      final mesh = MeshPrimitive(mesh: _triangle(), key: 'tool');

      final result = await converter.convertCategory(
        viewer,
        SceneCategory(name: 'tool', elements: [PrimitiveElement(mesh)]),
        categoryName: 'tool',
      );

      expect(meshRequests, ['tool']);
      expect(meshOpacities, [1.0]);
      expect(viewer.geometries.single.$2, [same(meshInstance)]);
      expect(result.assets, [same(viewer.created.single)]);
      expect(viewer.created.single.transforms, [
        _space.transform(vm.Matrix4.identity()),
      ]);
    });

    test('draws a shaded mesh in the material its shading asks for, '
        'converted to Filament once', () async {
      const shading = 'ray cast';
      final result = await converter.convertCategory(
        viewer,
        SceneCategory(
          name: 'tool',
          elements: [
            ShadedMeshElement(id: 'spun', mesh: _triangle(), shading: shading),
          ],
        ),
        categoryName: 'tool',
      );

      expect(shadedRequests, [('tool', shading)]);
      expect(meshRequests, isEmpty);
      // It blends, so it draws with the translucent meshes.
      expect(viewer.priorities, [
        (
          viewer.created.single.entity,
          ThermionObjectConverter.translucentMeshPriority,
        ),
      ]);
      expect(viewer.geometries.single.$2, [same(shadedInstance)]);
      expect(result.assets, [same(viewer.created.single)]);
      expect(result.lastDrawn, [same(viewer.created.single)]);
      expect(viewer.created.single.transforms, [
        _space.transform(vm.Matrix4.identity()),
      ]);
    });

    test('skips a shaded mesh its factory makes no material for', () async {
      shadedInstance = null;

      final result = await converter.convertCategory(
        viewer,
        SceneCategory(
          name: 'tool',
          elements: [
            ShadedMeshElement(id: 'spun', mesh: _triangle(), shading: 'x'),
          ],
        ),
        categoryName: 'tool',
      );

      expect(result.assets, isEmpty);
      expect(viewer.geometries, isEmpty);
    });

    test('draws a translucent mesh after every line, and leaves an opaque '
        'one to the opaque pass', () async {
      final result = await converter.convertCategory(
        viewer,
        SceneCategory(
          name: 'tool',
          elements: [
            PrimitiveElement(MeshPrimitive(mesh: _triangle(), key: 'tool')),
            PrimitiveElement(
              MeshPrimitive(mesh: _triangle(), key: 'holder', opacity: 0.5),
            ),
          ],
        ),
        categoryName: 'tool',
      );

      expect(viewer.priorities, [
        (
          viewer.created.last.entity,
          ThermionObjectConverter.translucentMeshPriority,
        ),
      ]);
      expect(
        ThermionObjectConverter.translucentMeshPriority,
        greaterThan(LineStyle.defaultPriority),
      );
      expect(result.lastDrawn, [same(viewer.created.last)]);
    });

    /// @spec §spec:tool-activity-glyphs — from below, the toolpath lies
    /// between the camera and the tool
    test('draws a translucent mesh viewed from below before every line, and '
        'after the ground fill', () {
      expect(
        ThermionObjectConverter.translucentMeshUndersidePriority,
        lessThan(LineStyle.defaultPriority),
      );
      expect(
        ThermionObjectConverter.translucentMeshUndersidePriority,
        greaterThan(ThermionObjectConverter.groundFillPriority),
      );
    });

    test('skips a mesh the factory makes no material for', () async {
      meshInstance = null;

      final result = await converter.convertCategory(
        viewer,
        SceneCategory(
          name: 'tool',
          elements: [
            PrimitiveElement(MeshPrimitive(mesh: _triangle(), key: 'tool')),
          ],
        ),
        categoryName: 'tool',
      );

      expect(result.assets, isEmpty);
      expect(viewer.geometries, isEmpty);
    });

    test('loads a model as an asset URI and places it at its scale and '
        'Filament position', () async {
      final model = ModelElement(
        id: 'part',
        assetPath: 'models/part.glb',
        position: vm.Vector3(300, 200, -50),
        scale: 2,
        key: 'model',
        front: const SignedAxis(SpatialAxis.x),
      );
      final result = await converter.convertCategory(
        viewer,
        SceneCategory(name: 'm', elements: [model]),
        categoryName: 'm',
      );

      final expected = vm.Matrix4.identity()
        ..scaleByVector3(vm.Vector3.all(2))
        ..setTranslation(_space.point(model.position));
      expect(viewer.gltfs, ['asset://models/part.glb']);
      expect(result.assets, [same(viewer.model)]);
      expect(viewer.model.transforms, [expected]);
      expect(result.assetsByObjectId['part'], same(viewer.model));
    });

    test('loads a model path that is already an asset URI as given', () async {
      await converter.convertCategory(
        viewer,
        SceneCategory(
          name: 'm',
          elements: [
            ModelElement(
              id: 'part',
              assetPath: 'asset://part.glb',
              position: vm.Vector3.zero(),
              key: 'model',
              front: const SignedAxis(SpatialAxis.x),
            ),
          ],
        ),
        categoryName: 'm',
      );

      expect(viewer.gltfs, ['asset://part.glb']);
      expect(viewer.model.transforms.single, vm.Matrix4.identity());
    });

    test('draws a billboard as its rasterized content and tracks it for '
        'placement', () async {
      final billboard = BillboardPrimitive(
        content: _content,
        anchor: vm.Vector3(1, 2, 3),
        key: 'label',
      );

      final result = await converter.convertCategory(
        viewer,
        SceneCategory(name: 'b', elements: [PrimitiveElement(billboard)]),
        categoryName: 'b',
      );

      expect(rasterizer.calls.single.$2, 'label');
      expect(rasterizer.calls.single.$3, isNull);
      expect(billboardMaterial.instances, hasLength(1));
      final meta = result.billboardMetadata.values.single;
      expect(meta.billboard, same(billboard));
      expect(meta.isCallout, isFalse);
    });

    test('skips content the rasterizer does not draw, and content with no '
        'height', () async {
      final result = await converter.convertCategory(
        viewer,
        SceneCategory(
          name: 'b',
          elements: [
            PrimitiveElement(
              BillboardPrimitive(
                content: const BillboardContent(
                  value: 'skip',
                  widthPixels: 2,
                  heightPixels: 1,
                ),
                anchor: vm.Vector3.zero(),
                key: 'label',
              ),
            ),
            PrimitiveElement(
              BillboardPrimitive(
                content: const BillboardContent(
                  value: 'flat',
                  widthPixels: 2,
                  heightPixels: 0,
                ),
                anchor: vm.Vector3.zero(),
                key: 'label',
              ),
            ),
          ],
        ),
        categoryName: 'b',
      );

      expect(result.assets, isEmpty);
      expect(rasterizer.calls, hasLength(1));
    });

    test('skips billboards while the billboard material is missing', () async {
      final unloaded = ThermionObjectConverter(
        lines,
        space: _space,
        rasterizer: rasterizer,
        styles: _Styles(),
        packLines: _pack,
        meshMaterial: (_, {opacity = 1.0}) async => null,
        groundFillMaterialService: fill,
      );

      final result = await unloaded.convertCategory(
        viewer,
        SceneCategory(
          name: 'b',
          elements: [
            PrimitiveElement(
              BillboardPrimitive(
                content: _content,
                anchor: vm.Vector3.zero(),
                key: 'label',
              ),
            ),
          ],
        ),
        categoryName: 'b',
      );

      expect(result.assets, isEmpty);
      expect(rasterizer.calls, isEmpty);
    });

    test("draws a callout's label at its live texture size and records its "
        'leader for placement', () async {
      const style = LeaderLineStyle(lineWidth: 3);
      final callout = CalloutElement(
        id: 'pos',
        anchor: vm.Vector3(1, 2, 3),
        label: const BillboardContent(
          value: 'live',
          widthPixels: 8,
          heightPixels: 4,
        ),
        key: 'label',
        chromeKey: 'x',
        leaderStyle: style,
        quadrant: CalloutQuadrant.bottomLeft,
        opacity: 0.5,
      );

      final result = await converter.convertCategory(
        viewer,
        SceneCategory(name: 'c', elements: [callout]),
        categoryName: 'c',
      );

      expect(rasterizer.calls.single.$3, (width: 8, height: 4));
      final drawn = result.calloutBillboardResults['pos']!;
      expect(drawn.texture, isNotNull);
      expect(result.assetsByObjectId['pos'], same(drawn.asset));
      final meta = drawn.metadata;
      expect(meta.isCallout, isTrue);
      expect(meta.calloutId, 'pos');
      expect(meta.calloutQuadrant, CalloutQuadrant.bottomLeft);
      expect(meta.leaderStyle, same(style));
      expect(meta.chromeKey, 'x');
      expect(meta.billboard.opacity, 0.5);
      expect(
        meta.billboard.alignment,
        calloutAnchorAlignment(CalloutQuadrant.bottomLeft),
      );
      expect(result.billboardMetadata[drawn.asset], same(meta));
    });

    test('passes ground planes and dimensions through undrawn', () async {
      final ground = _ground();
      final dimension = DimensionElement(
        id: 'd',
        from: vm.Vector3.zero(),
        to: vm.Vector3(10, 0, 0),
        drafting: DraftingConvention.isoOriented,
        format: DisplayFormat.metric,
        worldUnits: UnitSystem.metric,
        key: 'x',
      );

      final result = await converter.convertCategory(
        viewer,
        SceneCategory(name: 'm', elements: [ground, dimension]),
        categoryName: 'm',
      );

      expect(result.groundPlanes, [same(ground)]);
      expect(result.dimensions, [same(dimension)]);
      expect(result.assets, isEmpty);
    });

    group('ground fill', () {
      test('draws one quad over the patch in the fill material, first among '
          'translucent geometry', () async {
        final instance = _Inert();
        when(
          () => fill.createInstance(
            any(),
            category: any(named: 'category'),
            fade: any(named: 'fade'),
          ),
        ).thenAnswer((_) async => instance);
        final ground = _ground();
        final fade = GroundFadeParameters.ofElement(ground, _space);

        final asset = await converter.convertGroundFill(
          viewer,
          ground,
          fade: fade,
          categoryName: 'g',
        );

        expect(asset, same(viewer.created.single));
        final (geometry, materials) = viewer.geometries.single;
        expect(geometry.vertices.toList(), [
          for (final corner in groundFillCorners(ground, _convention))
            ..._space.point(corner).storage,
        ]);
        expect(geometry.indices, [0, 1, 2, 0, 2, 3]);
        expect(materials, [same(instance)]);
        verify(
          () => fill.createInstance(
            const SceneColor(0.2, 0.3, 0.4, 0.25),
            category: 'g',
            fade: fade,
          ),
        ).called(1);
        expect(viewer.priorities, [
          (asset!.entity, ThermionObjectConverter.groundFillPriority),
        ]);
      });

      test('draws nothing while the fill material is missing', () async {
        when(
          () => fill.createInstance(
            any(),
            category: any(named: 'category'),
            fade: any(named: 'fade'),
          ),
        ).thenAnswer((_) async => null);

        final asset = await converter.convertGroundFill(
          viewer,
          _ground(),
          fade: GroundFadeParameters.ofElement(_ground(), _space),
          categoryName: 'g',
        );

        expect(asset, isNull);
        expect(viewer.geometries, isEmpty);
      });
    });

    test("draws a dimension's value as rasterized content", () async {
      final label = await converter.createDimensionLabel(viewer, _content, 'x');

      expect(label, isNotNull);
      expect(rasterizer.calls.single.$2, 'x');
    });
  });
}
