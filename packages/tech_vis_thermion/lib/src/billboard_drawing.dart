import 'package:tech_vis/tech_vis.dart' show BillboardPrimitive;
import 'package:thermion_dart/thermion_dart.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// RGBA pixels of a billboard's content, eight bits per channel, sRGB,
/// rows from the top.
///
/// The pixels are premultiplied: each color channel is already scaled by
/// the pixel's alpha, as `dart:ui`'s `Image.toByteData()` returns them in
/// its default `ImageByteFormat.rawRgba`. A fully transparent pixel is
/// therefore all zeros.
class BillboardImage {
  /// An image [width] by [height] pixels.
  BillboardImage({
    required this.pixels,
    required this.width,
    required this.height,
  }) : assert(
         pixels.length == width * height * 4,
         'pixels must hold four bytes per pixel',
       );

  /// The pixel bytes, four per pixel.
  final Uint8List pixels;

  /// Width in pixels.
  final int width;

  /// Height in pixels.
  final int height;
}

/// A billboard's Thermion asset and the texture its content is drawn in.
class BillboardAsset {
  /// The [asset] drawing [texture].
  const BillboardAsset({required this.asset, required this.texture});

  /// The textured quad.
  final ThermionAsset<dynamic> asset;

  /// The texture holding the content's pixels.
  final Texture<dynamic> texture;
}

/// Draws `tech_vis` billboards as textured quads in a Thermion scene.
///
/// The quad is one unit tall and keeps the aspect of the billboard's
/// reported content size. Placing and scaling it each frame is left to the
/// caller.
abstract final class ThermionBillboards {
  /// Asset key of the billboard material, as Flutter serves package
  /// assets. A pure-Dart caller loads the same file from the package root.
  static const _materialAsset =
      'packages/tech_vis_thermion/assets/materials/billboard.filamat';

  /// Name of the material parameter holding a billboard's content.
  static const _contentParameter = 'content';

  /// Name of the material parameter holding a billboard's opacity.
  static const _opacityParameter = 'opacity';

  /// Loads the billboard material, which [create] draws instances of.
  ///
  /// [loadAsset] returns the bytes of an asset by its key, with the
  /// package prefix Flutter serves package assets under: `rootBundle` in
  /// an app, the package's own files in a pure-Dart test. The caller may
  /// check the bytes there before Filament parses them. Throws a
  /// [StateError] when no [FilamentApp] is running.
  static Future<Material<dynamic>> loadMaterial(
    Future<Uint8List> Function(String key) loadAsset,
  ) async {
    final filament = FilamentApp.instance;
    if (filament == null) throw StateError('No FilamentApp is running');

    return filament.createMaterial(await loadAsset(_materialAsset));
  }

  /// Creates the quad of [billboard], drawing [image] in an instance of
  /// [material], the package's billboard material from [loadMaterial].
  ///
  /// The point of the quad at its local origin is the billboard's
  /// alignment. The image blends with premultiplied alpha, and the
  /// billboard's opacity scales it. With [disableDepthCulling], the quad
  /// draws over geometry in front of it.
  ///
  /// Returns null when no [FilamentApp] is running.
  static Future<BillboardAsset?> create({
    required ThermionViewer viewer,
    required Material<dynamic> material,
    required BillboardPrimitive billboard,
    required BillboardImage image,
    bool disableDepthCulling = false,
  }) async {
    final filament = FilamentApp.instance;
    if (filament == null) return null;

    // The material decodes sRGB itself, after filtering the premultiplied
    // texels, so the texture keeps the content's bytes undecoded.
    final texture = await filament.createTexture(
      image.width,
      image.height,
      textureFormat: TextureFormat.RGBA8,
      flags: {
        TextureUsage.TEXTURE_USAGE_SAMPLEABLE,
        TextureUsage.TEXTURE_USAGE_UPLOADABLE,
      },
    );
    await writeImage(texture, image);

    final sampler = await filament.createTextureSampler();
    final instance = await material.createInstance();
    await instance.setParameterTexture(_contentParameter, texture, sampler);
    await instance.setParameterFloat(_opacityParameter, billboard.opacity);

    // A callout skips the depth test so it draws over opaque-pass geometry
    // such as line cores. Render priority orders callouts among themselves.
    if (disableDepthCulling) {
      await instance.setDepthCullingEnabled(false);
    }

    final content = billboard.content;
    final asset = await viewer.createGeometry(
      quad(content.widthPixels / content.heightPixels, billboard.alignment),
      materialInstances: [instance],
    );

    return BillboardAsset(asset: asset, texture: texture);
  }

  /// Writes [image] over the whole of [texture], whose size it shares.
  ///
  /// The quad and its material keep drawing the texture, so changing
  /// content redraws without rebuilding the billboard.
  static Future<void> writeImage(
    Texture<dynamic> texture,
    BillboardImage image,
  ) => texture.setImage(
    0,
    image.pixels,
    image.width,
    image.height,
    PixelDataFormat.RGBA,
    PixelDataType.UBYTE,
  );

  /// Returns a quad one unit tall and [aspectRatio] units wide in the XY
  /// plane, facing +Z, with [alignment] at its origin.
  ///
  /// [alignment] is a fraction of the quad's width and height from its
  /// bottom-left corner. Keeping the anchor at the origin keeps that edge
  /// fixed while the caller scales the quad.
  static Geometry quad(double aspectRatio, vm.Vector2 alignment) {
    final xMin = -alignment.x * aspectRatio;
    final xMax = (1.0 - alignment.x) * aspectRatio;
    final yMin = -alignment.y;
    final yMax = 1.0 - alignment.y;

    final vertices = Float32List.fromList([
      xMin, yMin, 0, // bottom-left
      xMax, yMin, 0, // bottom-right
      xMax, yMax, 0, // top-right
      xMin, yMax, 0, // top-left
    ]);
    final normals = Float32List.fromList([0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1]);
    // Image rows run from the top, so v grows downward.
    final uvs = Float32List.fromList([0, 1, 1, 1, 1, 0, 0, 0]);
    final indices = Uint16List.fromList([0, 1, 2, 0, 2, 3]);

    return Geometry(vertices, indices, normals: normals, uvs: uvs);
  }
}
