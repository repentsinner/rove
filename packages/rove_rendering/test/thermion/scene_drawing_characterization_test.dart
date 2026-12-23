import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_rendering/src/thermion/cnc_scene_drawing.dart';
import 'package:rove_rendering/src/thermion/thermion_label_text_resolver.dart';
import 'package:rove_rendering/src/thermion/tool_indicator_material_service.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:tech_vis_thermion/tech_vis_thermion.dart';
import 'package:thermion_flutter/thermion_flutter.dart'
    show
        FilamentApp,
        Geometry,
        Material,
        MaterialInstance,
        Matrix4,
        ThermionAsset,
        ThermionEntity,
        ThermionViewer;
import 'package:vector_math/vector_math_64.dart' as vm;

// Pins what the converter and the backend send to Filament for models and
// meshes, which tech_vis_thermion draws and the CNC wrapper configures
// (§spec:renderer-interface).

class _MockViewer extends Mock implements ThermionViewer {}

class _MockToolIndicatorMaterials extends Mock
    implements ToolIndicatorMaterialService {}

class _MockMaterialInstance extends Mock implements MaterialInstance<dynamic> {}

class _FakeGeometry extends Fake implements Geometry {}

/// A loaded glTF that records the transforms set on it.
class _ModelAsset implements ThermionAsset<dynamic> {
  final transforms = <Matrix4>[];

  @override
  ThermionEntity get entity => 7;

  @override
  Future<void> setTransform(
    Matrix4 transform, {
    ThermionEntity? entity,
  }) async => transforms.add(transform.clone());

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// A drawn mesh that records the transforms set on it.
class _MeshAsset extends _ModelAsset {}

/// A Filament app whose category roots and unlit materials the test can
/// stand up.
class _App implements FilamentApp<dynamic> {
  /// The unlit instance every unlit material request returns.
  final unlit = _MockMaterialInstance();

  var _nextEntity = 100;

  @override
  Future<ThermionEntity> createEntity({
    bool createTransformComponent = true,
  }) async => _nextEntity++;

  @override
  Future<MaterialInstance<dynamic>> createUnlitMaterialInstance() async =>
      unlit;

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

ModelElement _model({String path = 'models/parts/bracket.glb'}) => ModelElement(
  id: 'part',
  assetPath: path,
  position: vm.Vector3(300, 200, -50),
  scale: 2,
  key: LineCategory.jobEnvelope,
  front: const SignedAxis(SpatialAxis.x),
);

ThermionObjectConverter _converter(ToolIndicatorMaterialService tools) {
  final text = ThermionLabelTextResolver();

  return cncObjectConverter(
    cncSceneLines(),
    tools,
    rasterizer: text,
    groundFillMaterialService: GroundFillMaterialService(
      groundFillMaterialAsset,
    ),
    billboardMaterialService: BillboardMaterialService.withMaterial(
      _InertMaterial(),
    ),
  );
}

class _InertMaterial implements Material<dynamic> {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

SceneCategory _meshCategory() => SceneCategory(
  name: 'tool',
  elements: [
    PrimitiveElement(
      MeshPrimitive(
        mesh: TriangleMesh(
          positions: Float32List.fromList([0, 0, 0, 1, 0, 0, 0, 1, 0]),
          normals: Float32List.fromList([0, 0, 1, 0, 0, 1, 0, 0, 1]),
          indices: Uint16List.fromList([0, 1, 2]),
        ),
        key: LineCategory.machinePosition,
      ),
    ),
  ],
);

void main() {
  setUpAll(() {
    registerFallbackValue(_FakeGeometry());
    registerFallbackValue(const Color(0xFFFFFFFF));
    registerFallbackValue(_ModelAsset());
  });

  late _App app;
  late _MockViewer viewer;
  late _ModelAsset modelAsset;

  setUp(() {
    app = _App();
    FilamentApp.instance = app;
    viewer = _MockViewer();
    modelAsset = _ModelAsset();
    when(() => viewer.loadGltf(any())).thenAnswer((_) async => modelAsset);
    when(() => viewer.destroyAsset(any())).thenAnswer((_) async {});
  });

  tearDown(() => FilamentApp.instance = null);

  /// @spec §spec:renderer-interface — the Thermion extraction draws as before
  group('scene drawing characterization', () {
    test('a model loads its file as an asset URI and is placed at its '
        'scale and Filament position', () async {
      await _converter(_MockToolIndicatorMaterials()).convertCategory(
        viewer,
        SceneCategory(name: 'part', elements: [_model()]),
        categoryName: 'part',
      );

      verify(() => viewer.loadGltf('asset://models/parts/bracket.glb'));
      final expected = Matrix4.identity()
        ..scaleByVector3(vm.Vector3.all(2))
        ..setTranslation(vm.Vector3(300, -50, -200));
      expect(modelAsset.transforms, [expected]);
    });

    test('a model path that is already an asset URI loads unchanged', () async {
      await _converter(_MockToolIndicatorMaterials()).convertCategory(
        viewer,
        SceneCategory(
          name: 'part',
          elements: [_model(path: 'asset://models/part.glb')],
        ),
        categoryName: 'part',
      );

      verify(() => viewer.loadGltf('asset://models/part.glb'));
    });

    test('a mesh draws in the tool indicator material, steel grey, once '
        'that material has loaded', () async {
      final tools = _MockToolIndicatorMaterials();
      final instance = _MockMaterialInstance();
      when(() => tools.isInitialized).thenReturn(true);
      when(
        () => tools.createInstance(
          any(),
          category: any(named: 'category'),
          metallic: any(named: 'metallic'),
          roughness: any(named: 'roughness'),
        ),
      ).thenAnswer((_) async => instance);
      final mesh = _MeshAsset();
      when(
        () => viewer.createGeometry(
          any(),
          materialInstances: any(named: 'materialInstances'),
        ),
      ).thenAnswer((_) async => mesh);

      await _converter(
        tools,
      ).convertCategory(viewer, _meshCategory(), categoryName: 'tool');

      verify(
        () => tools.createInstance(
          const Color(0xFFE0E4E8),
          category: 'tool',
          metallic: 0.7,
          roughness: 0.35,
        ),
      );
      final materials =
          verify(
                () => viewer.createGeometry(
                  any(),
                  materialInstances: captureAny(named: 'materialInstances'),
                ),
              ).captured.single
              as List<MaterialInstance<dynamic>?>;
      expect(materials, [same(instance)]);
    });

    test('a mesh draws unlit in the same grey until the tool indicator '
        'material has loaded', () async {
      final tools = _MockToolIndicatorMaterials();
      when(() => tools.isInitialized).thenReturn(false);
      when(
        () => app.unlit.setParameterFloat4(any(), any(), any(), any(), any()),
      ).thenAnswer((_) async {});
      when(
        () => viewer.createGeometry(
          any(),
          materialInstances: any(named: 'materialInstances'),
        ),
      ).thenAnswer((_) async => _MeshAsset());

      await _converter(
        tools,
      ).convertCategory(viewer, _meshCategory(), categoryName: 'tool');

      const grey = Color(0xFFE0E4E8);
      verify(
        () => app.unlit.setParameterFloat4(
          'baseColorFactor',
          srgbToLinear(grey.r),
          srgbToLinear(grey.g),
          srgbToLinear(grey.b),
          1,
        ),
      );
      verifyNever(
        () => tools.createInstance(
          any(),
          category: any(named: 'category'),
          metallic: any(named: 'metallic'),
          roughness: any(named: 'roughness'),
        ),
      );
    });
  });
}
