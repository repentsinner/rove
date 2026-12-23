import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_rendering/src/thermion/cnc_scene_drawing.dart';
import 'package:rove_rendering/src/thermion/filament_space.dart';
import 'package:rove_rendering/src/thermion/thermion_label_text_resolver.dart';
import 'package:rove_rendering/src/thermion/tool_indicator_material_service.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:tech_vis_thermion/tech_vis_thermion.dart';
import 'package:thermion_flutter/thermion_flutter.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

class _MockViewer extends Mock implements ThermionViewer {}

class _MockAsset extends Mock implements ThermionAsset<dynamic> {}

class _MockApp extends Mock implements FilamentApp<dynamic> {}

class _MockLines extends Mock implements SceneLineService {}

class _MockToolMaterials extends Mock implements ToolIndicatorMaterialService {}

class _FakeGeometry extends Fake implements Geometry {}

class _FakeMatrix4 extends Fake implements Matrix4 {}

/// A material instance that records the parameters set on it.
class _RecordingInstance implements MaterialInstance<dynamic> {
  final float4 = <String, List<double>>{};
  bool? depthWrite;
  CullingMode? culling;

  @override
  Future<void> setParameterFloat4(
    String name,
    double x,
    double y,
    double z,
    double w,
  ) async => float4[name] = [x, y, z, w];

  @override
  Future<void> setDepthWriteEnabled(bool enabled) async => depthWrite = enabled;

  @override
  Future<void> setCullingMode(CullingMode mode) async => culling = mode;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// A resolver that gives every key [color].
class _OneColor implements SceneStyleResolver {
  const _OneColor(this.color);

  final SceneColor color;

  @override
  SceneColor colorOf(Object? key) => color;

  @override
  SceneLineStyle lineStyleOf(Object? key) =>
      const SceneLineStyle(widthPixels: 1);
}

/// sRGB (0.5, 0.25, 1.0) in linear RGB, per IEC 61966-2-1.
const _linear = [0.21404114, 0.05087609, 1.0];

/// Characterization of the Filament calls, geometry and transforms the
/// converter produces for quads and markers, pinned before the primitive
/// conversion moves to `tech_vis_thermion` (§spec:renderer-interface).
void main() {
  setUpAll(() {
    registerFallbackValue(_FakeGeometry());
    registerFallbackValue(_FakeMatrix4());
    registerFallbackValue(AlphaMode.OPAQUE);
  });

  late _MockViewer viewer;
  late _MockApp app;
  late ThermionObjectConverter converter;
  late List<Geometry> geometries;
  late List<List<MaterialInstance<dynamic>>> materials;
  late _RecordingInstance unlit;
  late _RecordingInstance blended;
  late _MockAsset asset;

  setUp(() {
    viewer = _MockViewer();
    app = _MockApp();
    asset = _MockAsset();
    unlit = _RecordingInstance();
    blended = _RecordingInstance();
    geometries = [];
    materials = [];
    FilamentApp.instance = app;
    when(app.createUnlitMaterialInstance).thenAnswer((_) async => unlit);
    when(
      () => app.createUbershaderMaterialInstance(
        unlit: true,
        alphaMode: AlphaMode.BLEND,
      ),
    ).thenAnswer((_) async => blended);
    when(
      () => viewer.createGeometry(
        any(),
        materialInstances: any(named: 'materialInstances'),
      ),
    ).thenAnswer((invocation) async {
      geometries.add(invocation.positionalArguments[0] as Geometry);
      materials.add(
        (invocation.namedArguments[#materialInstances] as List)
            .cast<MaterialInstance<dynamic>>(),
      );

      return asset;
    });
    when(() => asset.setTransform(any())).thenAnswer((_) async {});
    converter = cncObjectConverter(
      _MockLines(),
      _MockToolMaterials(),
      rasterizer: ThermionLabelTextResolver(),
      groundFillMaterialService: GroundFillMaterialService(
        groundFillMaterialAsset,
      ),
    )..styles = const _OneColor(SceneColor(0.5, 0.25, 1.0, 0.8));
  });

  tearDown(() => FilamentApp.instance = null);

  Future<ThermionCategoryResult> convert(Primitive primitive) =>
      converter.convertCategory(
        viewer,
        SceneCategory(name: 'test', elements: [PrimitiveElement(primitive)]),
        categoryName: 'test',
      );

  QuadPrimitive quad({double opacity = 1.0}) => QuadPrimitive(
    corners: [
      vm.Vector3(0, 0, 0),
      vm.Vector3(10, 0, 0),
      vm.Vector3(10, 20, 0),
      vm.Vector3(0, 20, 0),
    ],
    key: LineCategory.jobEnvelope,
    opacity: opacity,
  );

  group('quad', () {
    test('uploads its corners in Filament coordinates as two triangles, '
        'with its face normal at every corner', () async {
      final drawn = quad();

      await convert(drawn);

      final geometry = geometries.single;
      expect(geometry.vertices, [
        for (final corner in drawn.corners)
          ...cncFilamentSpace.point(corner).storage,
      ]);
      expect(geometry.indices, [0, 1, 2, 0, 2, 3]);
      expect(geometry.primitiveType, PrimitiveType.TRIANGLES);
      // CNC +Z, the face's normal, is Filament +Y.
      expect(geometry.normals, [
        for (var i = 0; i < 4; i++) ...[0.0, 1.0, 0.0],
      ]);
    });

    test('draws opaque in the unlit material, in the linear color its key '
        'resolves to', () async {
      await convert(quad());

      expect(materials.single, [unlit]);
      final [r, g, b, a] = unlit.float4['baseColorFactor']!;
      expect([r, g, b], [for (final c in _linear) closeTo(c, 1e-6)]);
      expect(a, closeTo(0.8, 1e-6));
    });

    test('draws translucent blended, both sides, without depth writes, at '
        'its color alpha times its opacity', () async {
      await convert(quad(opacity: 0.5));

      expect(materials.single, [blended]);
      final [r, g, b, a] = blended.float4['baseColorFactor']!;
      expect([r, g, b], [for (final c in _linear) closeTo(c, 1e-6)]);
      expect(a, closeTo(0.4, 1e-6));
      expect(blended.depthWrite, isFalse);
      expect(blended.culling, CullingMode.NONE);
    });

    test('draws nothing below the visible opacity', () async {
      final result = await convert(quad(opacity: 0.0005));

      expect(result.assets, isEmpty);
      expect(geometries, isEmpty);
    });
  });

  group('marker', () {
    MarkerPrimitive marker({double opacity = 1.0}) => MarkerFactory.create(
      position: vm.Vector3(10, 20, 30),
      convention: cncConvention,
      key: LineCategory.machinePosition,
      opacity: opacity,
    );

    test('uploads its mesh as generated, normals included, and places it '
        'at its position in Filament coordinates', () async {
      final drawn = marker();

      final result = await convert(drawn);

      final geometry = geometries.single;
      expect(geometry.vertices, drawn.mesh.positions);
      expect(geometry.indices, drawn.mesh.indices);
      expect(geometry.normals, drawn.mesh.normals);
      expect(result.markers, {asset: drawn});
      verify(
        () => asset.setTransform(
          cncFilamentSpace.transform(vm.Matrix4.translation(drawn.position)),
        ),
      ).called(1);
    });

    test('draws opaque in the unlit material', () async {
      await convert(marker());

      expect(materials.single, [unlit]);
      expect(unlit.float4['baseColorFactor']![3], closeTo(0.8, 1e-6));
    });

    test('draws translucent blended at its color alpha times its '
        'opacity', () async {
      await convert(marker(opacity: 0.5));

      expect(materials.single, [blended]);
      expect(blended.float4['baseColorFactor']![3], closeTo(0.4, 1e-6));
    });

    test('draws nothing below the visible opacity', () async {
      final result = await convert(marker(opacity: 0));

      expect(result.assets, isEmpty);
      expect(result.markers, isEmpty);
    });
  });
}
