import 'package:mocktail/mocktail.dart';
import 'package:tech_lines/tech_lines.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart' show SceneColor;
import 'package:tech_vis_thermion/tech_vis_thermion.dart';
import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

class _MockRenderer extends Mock implements ScreenLineRenderer {}

class _MockViewer extends Mock implements ThermionViewer {}

class _MockBatch extends Mock implements LineBatch {}

class _MockAsset extends Mock implements ThermionAsset<dynamic> {}

/// A material whose destruction fails, and whose instances fail to set
/// parameters when [failInstances] is set.
class _Material implements Material<dynamic> {
  _Material({this.failInstances = false, this.failDestroy = false});

  final bool failInstances;
  final bool failDestroy;
  final destroyed = <String>[];

  @override
  Future<MaterialInstance<dynamic>> createInstance() async =>
      _Instance(destroyed, fail: failInstances);

  @override
  Future<void> destroy() async {
    if (failDestroy) throw Exception('material in use');
    destroyed.add('material');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

class _Instance implements MaterialInstance<dynamic> {
  _Instance(this.destroyed, {required this.fail});

  final List<String> destroyed;
  final bool fail;

  @override
  Future<void> destroy() async => destroyed.add('instance');

  @override
  dynamic noSuchMethod(Invocation invocation) => fail
      ? Future<void>.error(Exception('parameter rejected'))
      : Future<void>.value();
}

/// A Filament app that builds [material] from any bytes, or fails to
/// when it has none.
class _App implements FilamentApp<dynamic> {
  _App([this.material]);

  final Material<dynamic>? material;

  @override
  Future<Material<dynamic>> createMaterial(Uint8List data) async {
    final material = this.material;
    if (material == null) throw Exception('unparseable material');
    return material;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

final _fade = GroundFadeParameters(
  center: vm.Vector3.zero(),
  u: vm.Vector3(1, 0, 0),
  v: vm.Vector3(0, 0, -1),
  radius: 1,
);

const _grey = SceneColor(0.5, 0.5, 0.5, 1);

void main() {
  final keys = <String>[];
  Future<Uint8List> load(String key) async {
    keys.add(key);
    return Uint8List(4);
  }

  setUpAll(() {
    registerFallbackValue(
      packLineSegments(LineSegments(endpoints: Float32List(6)), widthPixels: 1),
    );
    registerFallbackValue(
      const LineStyle(widthPixels: 1, color: LinearRgba(1, 1, 1)),
    );
  });
  setUp(keys.clear);
  tearDown(() => FilamentApp.instance = null);

  /// @spec §spec:renderer-interface — the renderer loads every material through the caller's loader
  group('BillboardMaterialService', () {
    test('loads nothing without a running Filament app', () async {
      final service = BillboardMaterialService();

      await service.initialize(load);

      expect(service.material, isNull);
      expect(keys, isEmpty);
    });

    test("loads the package's billboard material once", () async {
      final material = _Material();
      FilamentApp.instance = _App(material);
      final service = BillboardMaterialService();

      await service.initialize(load);
      await service.initialize(load);

      expect(service.material, same(material));
      expect(keys, [
        'packages/tech_vis_thermion/assets/materials/billboard.filamat',
      ]);
    });

    test('stays unloaded when Filament rejects the material', () async {
      FilamentApp.instance = _App();
      final service = BillboardMaterialService();

      await service.initialize(load);

      expect(service.material, isNull);
    });
  });

  group('GroundFillMaterialService loading', () {
    test('loads its material from the asset it is given, once', () async {
      FilamentApp.instance = _App(_Material());
      final service = GroundFillMaterialService('fill.filamat');

      await service.initialize(load);
      await service.initialize(load);

      expect(service.isInitialized, isTrue);
      expect(keys, ['fill.filamat']);
    });

    test('loads nothing over a material already loaded', () async {
      FilamentApp.instance = _App(_Material());
      final service = GroundFillMaterialService.withMaterial(_Material());

      await service.initialize(load);

      expect(keys, isEmpty);
    });

    test('loads nothing without a running Filament app', () async {
      final service = GroundFillMaterialService('fill.filamat');

      await service.initialize(load);

      expect(service.isInitialized, isFalse);
      expect(keys, isEmpty);
    });

    test('stays unloaded when Filament rejects the material', () async {
      FilamentApp.instance = _App();
      final service = GroundFillMaterialService('fill.filamat');

      await service.initialize(load);

      expect(service.isInitialized, isFalse);
    });

    test('makes no instance when its parameters are rejected', () async {
      final service = GroundFillMaterialService.withMaterial(
        _Material(failInstances: true),
      );

      expect(
        await service.createInstance(_grey, category: 'g', fade: _fade),
        isNull,
      );
    });

    test('keeps a cleared category for dispose to destroy', () async {
      final material = _Material(failDestroy: true);
      final service = GroundFillMaterialService.withMaterial(material);
      await service.createInstance(_grey, category: 'g', fade: _fade);

      service.clearCategoryInstances('g');
      await service.destroyCategoryInstances('g');
      expect(material.destroyed, isEmpty);

      // The material's failed destruction is logged, not thrown.
      await service.dispose();
      expect(material.destroyed, ['instance']);
      expect(service.isInitialized, isFalse);
    });
  });

  group('SceneLineService loading', () {
    test('stays uninitialized when the line materials fail to load', () async {
      final service = SceneLineService(
        createRenderer: (_, _) async => throw Exception('stale material'),
      );

      await service.initialize(_MockViewer(), load);

      expect(service.isInitialized, isFalse);
    });

    test('applies a pixel scale set before it loads', () async {
      final renderer = _MockRenderer();
      when(() => renderer.setPixelScale(any())).thenAnswer((_) async {});
      final service = SceneLineService(
        createRenderer: (_, _) async => renderer,
      );

      await service.setPixelScale(2);
      await service.initialize(_MockViewer(), load);

      verify(() => renderer.setPixelScale(2)).called(1);
    });

    test('destroys one batch and forgets it', () async {
      final renderer = _MockRenderer();
      final batch = _MockBatch();
      final asset = _MockAsset();
      when(() => batch.assets).thenReturn([asset]);
      when(batch.destroy).thenAnswer((_) async {});
      when(
        () => renderer.createPackedBatch(
          any(),
          any(),
          consumerStyle: any(named: 'consumerStyle'),
        ),
      ).thenAnswer((_) async => batch);
      final service = SceneLineService(
        createRenderer: (_, _) async => renderer,
      );
      await service.initialize(_MockViewer(), load);
      await service.createBatch(
        packLineSegments(
          LineSegments(endpoints: Float32List(6)),
          widthPixels: 1,
        ),
        const LineStyle(widthPixels: 1, color: LinearRgba(1, 1, 1)),
        category: 'c',
      );

      await service.destroyBatch(batch);

      verify(batch.destroy).called(1);
      expect(service.batchOf(asset), isNull);
    });
  });
}
