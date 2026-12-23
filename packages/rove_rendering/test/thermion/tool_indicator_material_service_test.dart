import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:cnc_scene_description/cnc_scene_description.dart'
    show SpinningToolShading;
import 'package:flutter_test/flutter_test.dart';
import 'package:rove_rendering/src/thermion/tool_indicator_material_service.dart';
import 'package:thermion_flutter/thermion_flutter.dart'
    show Material, MaterialInstance, Texture, TextureSampler;
import 'package:vector_math/vector_math_64.dart' as vm;

/// A material whose instances and destruction append to [log].
class _LoggingMaterial implements Material<dynamic> {
  _LoggingMaterial(this.log);

  final List<String> log;
  var _instances = 0;

  @override
  Future<MaterialInstance<dynamic>> createInstance() async =>
      _LoggingInstance('instance#${_instances++}', log);

  @override
  Future<void> destroy() async => log.add('destroy material');

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// An instance that records its float parameters and textures, and logs
/// its destruction.
class _LoggingInstance implements MaterialInstance<dynamic> {
  _LoggingInstance(this.name, this.log);

  final String name;
  final List<String> log;
  final floats = <String, double>{};
  final textures = <String, Texture<dynamic>>{};

  @override
  Future<void> destroy() async => log.add('destroy $name');

  @override
  Future<void> setParameterFloat(String name, double value) async =>
      floats[name] = value;

  @override
  Future<void> setParameterTexture(
    String name,
    Texture<dynamic> texture,
    TextureSampler sampler,
  ) async => textures[name] = texture;

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _FakeTexture implements Texture<dynamic> {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _FakeSampler implements TextureSampler {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

final _shading = SpinningToolShading(
  section: Float32List(2048),
  sectionSlope: Float32List(2048),
  envelope: Float32List(512),
  fluteCount: 2,
  twistPerMm: 0.18,
  twistTop: 22,
  runoutStart: 19,
  runoutEnd: 22,
  castHeight: 22,
  boundRadius: 3.2,
);

final _lights = (
  key: vm.Vector3(0, 0, 1),
  fill: vm.Vector3.zero(),
  rim: vm.Vector3.zero(),
);

void main() {
  /// @spec §spec:frame-budget — the renderer releases what it creates
  group('ToolIndicatorMaterialService', () {
    test('destroying a category destroys only its instances', () async {
      final log = <String>[];
      final service = ToolIndicatorMaterialService.withMaterial(
        _LoggingMaterial(log),
      );
      const color = Color(0xFFFFFFFF);
      await service.createInstance(color, category: 'machine');
      await service.createInstance(color, category: 'background');

      await service.destroyCategoryInstances('machine');

      expect(log, ['destroy instance#0']);
    });

    test('dispose destroys every instance before the material', () async {
      final log = <String>[];
      final service = ToolIndicatorMaterialService.withMaterial(
        _LoggingMaterial(log),
      );
      const color = Color(0xFFFFFFFF);

      await service.createInstance(color, category: 'machine');
      // A category update stops tracking the old instances by category.
      service.clearCategoryInstances('machine');
      await service.createInstance(color, category: 'machine');
      await service.dispose();

      expect(log.last, 'destroy material');
      expect(
        log.take(2),
        unorderedEquals(['destroy instance#0', 'destroy instance#1']),
      );
    });

    test('a spinning instance uploads the shading tables and sets its '
        'occupancy', () async {
      final log = <String>[];
      final uploads = <(int, int, DataTextureFormat)>[];
      final service = ToolIndicatorMaterialService.withMaterial(
        _LoggingMaterial(log),
        spinning: _LoggingMaterial(log),
        uploadTexture:
            (data, {required width, required height, required format}) async {
              uploads.add((width, height, format));
              return (texture: _FakeTexture(), sampler: _FakeSampler());
            },
      );

      final instance =
          await service.createSpinningInstance(
                _shading,
                category: 'tool',
                color: const Color(0xFFFFFFFF),
                lights: _lights,
              )
              as _LoggingInstance?;

      expect(uploads, [
        (2048, 1, DataTextureFormat.rg32f),
        (512, 1, DataTextureFormat.r32f),
        (2048, 256, DataTextureFormat.rgba8),
      ]);
      expect(
        instance!.textures.keys,
        unorderedEquals(['section', 'envelope', 'insideMask']),
      );
      expect(instance.floats['castHeight'], 22);
      expect(instance.floats['pitch'], closeTo(3.14159, 1e-4));
      expect(instance.floats['maskLevels'], 256);
      expect(instance.floats['shadeStride'], 2);
      expect(instance.floats['sectionTexels'], 2048);
      expect(instance.floats['envelopeTexels'], 512);
    });

    test('destroying a category destroys its spinning textures after its '
        'instances', () async {
      final log = <String>[];
      final service = ToolIndicatorMaterialService.withMaterial(
        _LoggingMaterial(log),
        spinning: _LoggingMaterial(log),
        uploadTexture:
            (data, {required width, required height, required format}) async =>
                (texture: _FakeTexture(), sampler: _FakeSampler()),
        destroyTexture: (texture, sampler) async => log.add('destroy texture'),
      );
      await service.createSpinningInstance(
        _shading,
        category: 'tool',
        color: const Color(0xFFFFFFFF),
        lights: _lights,
      );

      await service.destroyCategoryInstances('tool');

      expect(log, [
        'destroy instance#0',
        'destroy texture',
        'destroy texture',
        'destroy texture',
      ]);
    });
  });
}
