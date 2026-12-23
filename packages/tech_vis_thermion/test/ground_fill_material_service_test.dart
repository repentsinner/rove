import 'package:tech_vis_renderer/tech_vis_renderer.dart' show SceneColor;
import 'package:tech_vis_thermion/tech_vis_thermion.dart';
import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart'
    show Material, MaterialInstance;
import 'package:vector_math/vector_math_64.dart' as vm;

/// A material whose instances record their parameters, and whose
/// instances' and own destruction append to [log].
class _RecordingMaterial implements Material<dynamic> {
  _RecordingMaterial(this.log);

  final List<String> log;
  final List<_RecordingInstance> instances = [];

  @override
  Future<MaterialInstance<dynamic>> createInstance() async {
    final instance = _RecordingInstance('instance#${instances.length}', log);
    instances.add(instance);

    return instance;
  }

  @override
  Future<void> destroy() async => log.add('destroy material');

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// An instance that records each float parameter set on it.
class _RecordingInstance implements MaterialInstance<dynamic> {
  _RecordingInstance(this.name, this.log);

  final String name;
  final List<String> log;
  final Map<String, List<double>> floats = {};

  @override
  Future<void> setParameterFloat(String name, double x) async =>
      floats[name] = [x];

  @override
  Future<void> setParameterFloat2(String name, double x, double y) async =>
      floats[name] = [x, y];

  @override
  Future<void> setParameterFloat3(
    String name,
    double x,
    double y,
    double z,
  ) async => floats[name] = [x, y, z];

  @override
  Future<void> setParameterFloat4(
    String name,
    double x,
    double y,
    double z,
    double w,
  ) async => floats[name] = [x, y, z, w];

  @override
  Future<void> destroy() async => log.add('destroy $name');

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

final _fade = GroundFadeParameters(
  center: vm.Vector3(1, 2, 3),
  u: vm.Vector3(1, 0, 0),
  v: vm.Vector3(0, 0, -1),
  radius: 80,
);

void main() {
  /// @spec §spec:model-measurements — a faint fill under the grid, over its patch
  group('GroundFillMaterialService', () {
    test('creates nothing before its material loads', () async {
      final service = GroundFillMaterialService('ground_fill.filamat');

      expect(service.isInitialized, isFalse);
      expect(
        await service.createInstance(
          const SceneColor(0.125, 0.19, 0.25, 1),
          category: 'background',
          fade: _fade,
        ),
        isNull,
      );
    });

    test(
      'tints the fill in linear RGB at its alpha and sets its fade',
      () async {
        final material = _RecordingMaterial([]);
        final service = GroundFillMaterialService.withMaterial(material);
        const color = SceneColor(0.125, 0.19, 0.25, 0.25);

        await service.createInstance(
          color,
          category: 'background',
          fade: _fade,
        );

        final floats = material.instances.single.floats;
        expect(floats[GroundFillMaterialService.paramFillColor], [
          srgbToLinear(color.r),
          srgbToLinear(color.g),
          srgbToLinear(color.b),
          color.a,
        ]);
        for (final MapEntry(:key, :value) in _fade.values.entries) {
          expect(floats[key], value, reason: key);
        }
      },
    );

    test('destroying a category destroys only its instances', () async {
      final log = <String>[];
      final service = GroundFillMaterialService.withMaterial(
        _RecordingMaterial(log),
      );
      const color = SceneColor(0.125, 0.19, 0.25, 1);
      await service.createInstance(color, category: 'a', fade: _fade);
      await service.createInstance(color, category: 'b', fade: _fade);

      await service.destroyCategoryInstances('a');

      expect(log, ['destroy instance#0']);
    });

    test('dispose destroys every instance before the material', () async {
      final log = <String>[];
      final service = GroundFillMaterialService.withMaterial(
        _RecordingMaterial(log),
      );
      await service.createInstance(
        const SceneColor(0.125, 0.19, 0.25, 1),
        category: 'a',
        fade: _fade,
      );

      await service.dispose();

      expect(log, ['destroy instance#0', 'destroy material']);
    });
  });
}
