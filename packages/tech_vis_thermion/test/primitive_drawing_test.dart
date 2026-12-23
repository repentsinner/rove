import 'package:tech_vis/tech_vis.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart' show SceneColor;
import 'package:tech_vis_thermion/tech_vis_thermion.dart';
import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'fakes.dart';

/// A right-handed Z-up convention.
const _zUp = CoordinateConvention(
  up: SpatialAxis.z,
  handedness: Handedness.right,
);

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

/// A Filament app that hands out [unlit] and [blended] instances, the
/// blended one only for an unlit, blending ubershader.
class _MaterialApp implements FilamentApp<dynamic> {
  final unlit = _RecordingInstance();
  final blended = _RecordingInstance();

  @override
  Future<MaterialInstance<dynamic>> createUnlitMaterialInstance() async =>
      unlit;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #createUbershaderMaterialInstance &&
        invocation.namedArguments[#unlit] == true &&
        invocation.namedArguments[#alphaMode] == AlphaMode.BLEND) {
      return Future<MaterialInstance<dynamic>>.value(blended);
    }
    throw Exception('not faked: ${invocation.memberName}');
  }
}

void main() {
  group('srgbToLinear', () {
    test('maps the ends to themselves', () {
      expect(srgbToLinear(0), 0);
      expect(srgbToLinear(1), 1);
    });

    test('follows IEC 61966-2-1 on both segments', () {
      expect(srgbToLinear(0.03), closeTo(0.03 / 12.92, 1e-12));
      expect(srgbToLinear(0.5), closeTo(0.21404114, 1e-8));
    });
  });

  group('ThermionPrimitives.quadGeometry', () {
    test('converts the corners into two triangles with the face '
        'normal', () {
      final quad = QuadPrimitive(
        corners: [
          vm.Vector3(0, 0, 0),
          vm.Vector3(10, 0, 0),
          vm.Vector3(10, 20, 0),
          vm.Vector3(0, 20, 0),
        ],
        key: null,
      );

      final geometry = ThermionPrimitives.quadGeometry(
        quad,
        FilamentSpace(_zUp),
      );

      expect(geometry.vertices, [0, 0, 0, 10, 0, 0, 10, 0, -20, 0, 0, -20]);
      expect(geometry.indices, [0, 1, 2, 0, 2, 3]);
      expect(geometry.normals, [
        for (var i = 0; i < 4; i++) ...[0.0, 1.0, 0.0],
      ]);
    });
  });

  group('ThermionPrimitives.unlitMaterial', () {
    late _MaterialApp app;

    setUp(() => FilamentApp.instance = app = _MaterialApp());
    tearDown(() => FilamentApp.instance = null);

    const color = SceneColor(0.5, 0.5, 1.0, 0.8);

    test('is opaque at full opacity, in linear color', () async {
      final material = await ThermionPrimitives.unlitMaterial(color);

      expect(material, same(app.unlit));
      final [r, g, b, a] = app.unlit.float4['baseColorFactor']!;
      expect(
        [r, g, b],
        [closeTo(0.21404114, 1e-6), closeTo(0.21404114, 1e-6), 1.0],
      );
      expect(a, closeTo(0.8, 1e-9));
      expect(app.unlit.depthWrite, isNull);
    });

    test('blends below full opacity, both sides, without depth '
        'writes', () async {
      final material = await ThermionPrimitives.unlitMaterial(
        color,
        opacity: 0.5,
      );

      expect(material, same(app.blended));
      expect(app.blended.float4['baseColorFactor']![3], closeTo(0.4, 1e-9));
      expect(app.blended.depthWrite, isFalse);
      expect(app.blended.culling, CullingMode.NONE);
    });

    test('is null without a running Filament app', () async {
      FilamentApp.instance = null;

      expect(await ThermionPrimitives.unlitMaterial(color), isNull);
    });
  });

  group('ThermionPrimitives.drawMarker', () {
    setUp(() => FilamentApp.instance = _MaterialApp());
    tearDown(() => FilamentApp.instance = null);

    test('draws nothing below the visible opacity', () async {
      final marker = MarkerFactory.create(
        position: vm.Vector3(1, 2, 3),
        convention: _zUp,
        key: null,
        opacity: 0,
      );

      final asset = await ThermionPrimitives.drawMarker(
        _NoViewer(),
        marker,
        const SceneColor(1, 1, 1, 1),
        space: FilamentSpace(_zUp),
      );

      expect(asset, isNull);
    });

    test('places the sphere at its position in Filament space', () async {
      final asset = RecordingAsset();
      final marker = MarkerFactory.create(
        position: vm.Vector3(1, 2, 3),
        convention: _zUp,
        key: null,
      );

      await ThermionPrimitives.drawMarker(
        _OneAssetViewer(asset),
        marker,
        const SceneColor(1, 1, 1, 1),
        space: FilamentSpace(_zUp),
      );

      expect(asset.transform!.getTranslation(), vm.Vector3(1, 3, -2));
    });
  });
}

/// A viewer that fails on every call.
class _NoViewer implements ThermionViewer {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// A viewer whose every geometry is [asset].
class _OneAssetViewer implements ThermionViewer {
  _OneAssetViewer(this.asset);

  final ThermionAsset<dynamic> asset;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #createGeometry) {
      return Future<ThermionAsset<dynamic>>.value(asset);
    }
    throw Exception('not faked: ${invocation.memberName}');
  }
}
