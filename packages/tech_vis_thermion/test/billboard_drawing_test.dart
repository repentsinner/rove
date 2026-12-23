import 'package:tech_vis/tech_vis.dart'
    show BillboardContent, BillboardPrimitive;
import 'package:tech_vis_thermion/tech_vis_thermion.dart';
import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'fakes.dart';

/// A texture that records the images written to it.
class _RecordingTexture implements Texture<dynamic> {
  _RecordingTexture(this.log);

  final List<String> log;
  Uint8List? pixels;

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
  }) async {
    pixels = buffer;
    log.add('setImage $level ${width}x$height $format $type');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

class _Sampler implements TextureSampler {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// A material instance that records each call made on it.
class _RecordingInstance implements MaterialInstance<dynamic> {
  _RecordingInstance(this.log);

  final List<String> log;
  Object? texture;
  Object? sampler;

  @override
  Future<void> setParameterTexture(
    String name,
    covariant Texture<dynamic> texture,
    covariant TextureSampler sampler,
  ) async {
    this.texture = texture;
    this.sampler = sampler;
    log.add('setParameterTexture $name');
  }

  @override
  Future<void> setParameterFloat(String name, double x) async =>
      log.add('setParameterFloat $name $x');

  @override
  Future<void> setDepthCullingEnabled(bool enabled) async =>
      log.add('setDepthCullingEnabled $enabled');

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// A material that records the instances made of it.
class _RecordingMaterial implements Material<dynamic> {
  _RecordingMaterial(this.log);

  final List<String> log;
  late final instance = _RecordingInstance(log);

  @override
  Future<MaterialInstance<dynamic>> createInstance() async {
    log.add('createInstance');
    return instance;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// A Filament app that records the textures, samplers and materials a
/// billboard asks for.
class _RecordingApp implements FilamentApp<dynamic> {
  final log = <String>[];
  late final texture = _RecordingTexture(log);
  final sampler = _Sampler();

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
  }) async {
    final usage = flags.map((f) => f.name).toList()..sort();
    log.add(
      'createTexture ${width}x$height depth=$depth levels=$levels '
      '$textureSamplerType $textureFormat $usage',
    );
    return texture;
  }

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
  }) async {
    log.add(
      'createTextureSampler $minFilter $magFilter $wrapS $wrapT $wrapR '
      'anisotropy=$anisotropy $compareMode',
    );
    return sampler;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// A viewer that records the geometry and materials it is given.
class _RecordingViewer implements ThermionViewer {
  Geometry? geometry;
  List<MaterialInstance<dynamic>>? materials;
  final asset = RecordingAsset();

  @override
  Future<ThermionAsset<dynamic>> createGeometry(
    Geometry geometry, {
    List<MaterialInstance<dynamic>>? materialInstances,
    bool addToScene = true,
  }) async {
    this.geometry = geometry;
    materials = materialInstances;
    return asset;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// A billboard whose content reports 64 by 16 pixels.
BillboardPrimitive _billboard({double opacity = 1.0, vm.Vector2? alignment}) =>
    BillboardPrimitive(
      content: const BillboardContent(
        value: 'label',
        widthPixels: 64,
        heightPixels: 16,
      ),
      anchor: vm.Vector3.zero(),
      alignment: alignment,
      key: 'key',
      opacity: opacity,
    );

BillboardImage _image(int width, int height) => BillboardImage(
  pixels: Uint8List(width * height * 4),
  width: width,
  height: height,
);

void main() {
  /// @spec §spec:renderer-interface — billboard content arrives as RGBA pixels at its pixel size
  group('ThermionBillboards.create draws', () {
    late _RecordingApp app;
    late _RecordingMaterial material;
    late _RecordingViewer viewer;

    setUp(() {
      app = _RecordingApp();
      FilamentApp.instance = app;
      material = _RecordingMaterial(app.log);
      viewer = _RecordingViewer();
    });

    tearDown(() => FilamentApp.instance = null);

    test('an undecoded texture, a sampler and an instance of the material '
        'at the billboard opacity', () async {
      final image = _image(64, 16);

      final result = await ThermionBillboards.create(
        viewer: viewer,
        material: material,
        billboard: _billboard(opacity: 0.5),
        image: image,
      );

      expect(app.log, [
        'createTexture 64x16 depth=1 levels=1 '
            '${TextureSamplerType.SAMPLER_2D} ${TextureFormat.RGBA8} '
            '[TEXTURE_USAGE_SAMPLEABLE, TEXTURE_USAGE_UPLOADABLE]',
        'setImage 0 64x16 ${PixelDataFormat.RGBA} ${PixelDataType.UBYTE}',
        'createTextureSampler ${TextureMinFilter.LINEAR} '
            '${TextureMagFilter.LINEAR} ${TextureWrapMode.CLAMP_TO_EDGE} '
            '${TextureWrapMode.CLAMP_TO_EDGE} '
            '${TextureWrapMode.CLAMP_TO_EDGE} anisotropy=0.0 '
            '${TextureCompareMode.NONE}',
        'createInstance',
        'setParameterTexture content',
        'setParameterFloat opacity 0.5',
      ]);
      expect(app.texture.pixels, same(image.pixels));
      expect(material.instance.texture, same(app.texture));
      expect(material.instance.sampler, same(app.sampler));
      expect(viewer.materials, [same(material.instance)]);
      expect(result?.asset, same(viewer.asset));
      expect(result?.texture, same(app.texture));
    });

    test('with depth culling off when asked', () async {
      await ThermionBillboards.create(
        viewer: viewer,
        material: material,
        billboard: _billboard(),
        image: _image(64, 16),
        disableDepthCulling: true,
      );

      expect(app.log, contains('setParameterFloat opacity 1.0'));
      expect(app.log.last, 'setDepthCullingEnabled false');
    });

    test('a texture of the image size apart from the content size', () async {
      await ThermionBillboards.create(
        viewer: viewer,
        material: material,
        billboard: _billboard(),
        image: _image(128, 20),
      );

      expect(app.log.first, startsWith('createTexture 128x20 '));
      expect(viewer.geometry!.vertices[3], 2);
    });

    test('a quad one unit tall, centered by default', () async {
      await ThermionBillboards.create(
        viewer: viewer,
        material: material,
        billboard: _billboard(),
        image: _image(64, 16),
      );

      final geometry = viewer.geometry!;
      // dart format off
      expect(geometry.vertices, [
        -2, -0.5, 0,
        2, -0.5, 0,
        2, 0.5, 0,
        -2, 0.5, 0,
      ]);
      // dart format on
      expect(geometry.normals, [0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1]);
      expect(geometry.uvs, [0, 1, 1, 1, 1, 0, 0, 0]);
      expect(geometry.indices, [0, 1, 2, 0, 2, 3]);
    });

    test('a quad with its alignment at the origin', () async {
      await ThermionBillboards.create(
        viewer: viewer,
        material: material,
        billboard: _billboard(alignment: vm.Vector2(0, 1)),
        image: _image(64, 16),
      );

      expect(viewer.geometry!.vertices, [0, -1, 0, 4, -1, 0, 4, 0, 0, 0, 0, 0]);
    });

    test('nothing without a Filament app', () async {
      FilamentApp.instance = null;

      final result = await ThermionBillboards.create(
        viewer: viewer,
        material: material,
        billboard: _billboard(),
        image: _image(64, 16),
      );

      expect(result, isNull);
      expect(viewer.geometry, isNull);
    });
  });

  group('ThermionBillboards.writeImage', () {
    test('writes the whole texture as 8-bit RGBA', () async {
      final log = <String>[];
      final texture = _RecordingTexture(log);
      final image = _image(64, 16);

      await ThermionBillboards.writeImage(texture, image);

      expect(log, [
        'setImage 0 64x16 ${PixelDataFormat.RGBA} ${PixelDataType.UBYTE}',
      ]);
      expect(texture.pixels, same(image.pixels));
    });
  });
}
