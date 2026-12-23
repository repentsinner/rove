import 'dart:math' as math;
import 'dart:ui' show Color;

import 'package:cnc_scene_description/cnc_scene_description.dart'
    show SpinningToolShading;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:logging/logging.dart';
import 'package:tech_lines/tech_lines.dart' show AssetLoader;
import 'package:tech_vis_thermion/tech_vis_thermion.dart'
    show CategoryMaterials, MaterialInstanceTracker;
import 'package:thermion_flutter/thermion_flutter.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../color_space.dart';
import 'spinning_tool_mask.dart';

final _log = Logger('ToolIndicatorMaterialService');

typedef _S = SpinningToolMaterialConstants;

/// A data texture and the sampler that reads it texel by texel.
typedef DataTexture = ({Texture<dynamic> texture, TextureSampler sampler});

/// The texel formats the spinning tool's data textures take.
enum DataTextureFormat { r32f, rg32f, rgba8 }

/// Uploads [data] as a [width] by [height] texture of [format], or returns
/// null when it cannot.
typedef DataTextureUpload =
    Future<DataTexture?> Function(
      TypedData data, {
      required int width,
      required int height,
      required DataTextureFormat format,
    });

/// Destroys a texture [DataTextureUpload] made, and its sampler.
typedef DataTextureRelease =
    Future<void> Function(Texture<dynamic> texture, TextureSampler sampler);

/// Toward each of the scene's lights, in tool coordinates, scaled by its
/// intensity relative to the key light's.
typedef ToolLights = ({vm.Vector3 key, vm.Vector3 fill, vm.Vector3 rim});

/// Loads and manages the materials of the machine position tool indicator:
/// the lit PBR material of the still tool, and the ray-cast material of
/// the spinning tool (§spec:tool-activity-glyphs "Spinning tool").
///
/// Produces [MaterialInstance] objects with runtime-settable PBR parameters
/// (metallic, roughness, reflectance, baseColorFactor) for a lit shading model.
/// Instances, and the spinning tool's textures, are tracked per scene
/// category so that rebuilding one category clears only its stale entries.
class ToolIndicatorMaterialService implements CategoryMaterials {
  Material<dynamic>? _material;
  Material<dynamic>? _spinning;
  final _instances = MaterialInstanceTracker('ToolIndicatorMaterialService');
  final DataTextureUpload _upload;
  final DataTextureRelease _release;

  // The spinning tool's textures by category, destroyed after the
  // instances that sample them; and those of detached categories.
  final Map<String, List<DataTexture>> _textures = {};
  final List<DataTexture> _detachedTextures = [];

  ToolIndicatorMaterialService()
    : _upload = _uploadDataTexture,
      _release = _releaseDataTexture;

  /// A service over already-loaded materials, so tests can create and
  /// dispose instances without the Filament runtime.
  @visibleForTesting
  ToolIndicatorMaterialService.withMaterial(
    Material<dynamic> material, {
    Material<dynamic>? spinning,
    DataTextureUpload uploadTexture = _uploadDataTexture,
    DataTextureRelease destroyTexture = _releaseDataTexture,
  }) : _material = material,
       _spinning = spinning,
       _upload = uploadTexture,
       _release = destroyTexture;

  /// Whether the material has been loaded successfully.
  bool get isInitialized => _material != null;

  /// Loads the tool indicator PBR material through [loadAsset], which
  /// rejects a package Filament cannot parse.
  ///
  /// Must be called after the Filament viewer is created. Safe to call
  /// multiple times; subsequent calls are no-ops.
  @override
  Future<void> initialize(AssetLoader loadAsset) async {
    if (_material != null) return;

    final filament = FilamentApp.instance;
    if (filament == null) {
      _log.severe('FilamentApp not initialized');
      return;
    }

    try {
      _material = await filament.createMaterial(
        await loadAsset(ToolIndicatorMaterialConstants.materialAssetPath),
      );
      _log.info('ToolIndicatorMaterialService: PBR material loaded');
      _spinning = await filament.createMaterial(
        await loadAsset(SpinningToolMaterialConstants.materialAssetPath),
      );
      _log.info('ToolIndicatorMaterialService: spinning tool material loaded');
    } on Exception catch (e, stackTrace) {
      _log.severe(
        'ToolIndicatorMaterialService: failed to load PBR material',
        e,
        stackTrace,
      );
    }
  }

  /// Create a [MaterialInstance] with PBR parameters for the given [color].
  ///
  /// [category] is the scene category name used for per-category tracking.
  /// Defaults match carbide steel: high metallic, moderate roughness.
  /// Returns `null` if the material has not been loaded.
  Future<MaterialInstance<dynamic>?> createInstance(
    Color color, {
    required String category,
    double metallic = 0.9,
    double roughness = 0.4,
    double reflectance = 0.5,
  }) async {
    if (_material == null) return null;

    try {
      final instance = await _material!.createInstance();
      _instances.add(category, instance);

      // Flutter Colors are sRGB; Filament expects linear RGB.
      final (linearR, linearG, linearB) = colorToLinearRgb(color);
      await instance.setParameterFloat4(
        ToolIndicatorMaterialConstants.paramBaseColorFactor,
        linearR,
        linearG,
        linearB,
        color.a,
      );

      await instance.setParameterFloat(
        ToolIndicatorMaterialConstants.paramMetallic,
        metallic,
      );
      await instance.setParameterFloat(
        ToolIndicatorMaterialConstants.paramRoughness,
        roughness,
      );
      await instance.setParameterFloat(
        ToolIndicatorMaterialConstants.paramReflectance,
        reflectance,
      );

      return instance;
    } on Exception catch (e, stackTrace) {
      _log.severe(
        'ToolIndicatorMaterialService: failed to create instance',
        e,
        stackTrace,
      );

      return null;
    }
  }

  /// A lit, translucent [MaterialInstance] in [color] at [opacity], from
  /// Filament's ubershader with alpha blending, tracked under [category].
  ///
  /// It writes no depth, so it hides nothing behind it, and keeps back-face
  /// culling, so only the near wall of a closed mesh blends over the scene.
  /// Returns `null` when no [FilamentApp] is running or the instance
  /// cannot be made.
  Future<MaterialInstance<dynamic>?> createTranslucentInstance(
    Color color, {
    required String category,
    required double opacity,
    double metallic = 0.9,
    double roughness = 0.4,
  }) async {
    final filament = FilamentApp.instance;
    if (filament == null) return null;

    try {
      final instance = await filament.createUbershaderMaterialInstance(
        alphaMode: AlphaMode.BLEND,
      );
      _instances.add(category, instance);

      final (linearR, linearG, linearB) = colorToLinearRgb(color);
      await instance.setParameterFloat4(
        ToolIndicatorMaterialConstants.paramBaseColorFactor,
        linearR,
        linearG,
        linearB,
        color.a * opacity,
      );
      await instance.setParameterFloat(
        ToolIndicatorMaterialConstants.paramUbershaderMetallic,
        metallic,
      );
      await instance.setParameterFloat(
        ToolIndicatorMaterialConstants.paramUbershaderRoughness,
        roughness,
      );
      await instance.setDepthWriteEnabled(false);

      return instance;
    } on Exception catch (e, stackTrace) {
      _log.severe(
        'ToolIndicatorMaterialService: failed to create translucent instance',
        e,
        stackTrace,
      );

      return null;
    }
  }

  /// The spinning tool's ray-cast [MaterialInstance] for [shading], its
  /// tables uploaded as float textures, in [color] under [lights], tracked
  /// under [category]. Returns null when the material has not loaded or a
  /// table cannot upload.
  Future<MaterialInstance<dynamic>?> createSpinningInstance(
    SpinningToolShading shading, {
    required String category,
    required Color color,
    required ToolLights lights,
    double metallic = 0.9,
    double roughness = 0.4,
    double lightScale = 1,
    double environmentScale = 0,
  }) async {
    final material = _spinning;
    if (material == null) return null;

    final textures = _textures.putIfAbsent(category, () => []);
    try {
      final section = await _upload(
        _interleaved(shading.section, shading.sectionSlope),
        width: shading.section.length,
        height: 1,
        format: DataTextureFormat.rg32f,
      );
      if (section == null) return null;
      textures.add(section);
      final envelope = await _upload(
        shading.envelope,
        width: shading.envelope.length,
        height: 1,
        format: DataTextureFormat.r32f,
      );
      if (envelope == null) return null;
      textures.add(envelope);
      final inside = insideMask(shading.section);
      final mask = await _upload(
        inside.texels,
        width: inside.width,
        height: inside.height,
        format: DataTextureFormat.rgba8,
      );
      if (mask == null) return null;
      textures.add(mask);

      final instance = await material.createInstance();
      _instances.add(category, instance);
      await instance.setParameterTexture(
        _S.paramSection,
        section.texture,
        section.sampler,
      );
      await instance.setParameterTexture(
        _S.paramEnvelope,
        envelope.texture,
        envelope.sampler,
      );
      await instance.setParameterTexture(
        _S.paramInsideMask,
        mask.texture,
        mask.sampler,
      );
      final floats = {
        _S.paramSectionTexels: shading.section.length.toDouble(),
        _S.paramEnvelopeTexels: shading.envelope.length.toDouble(),
        _S.paramPitch: 2 * math.pi / shading.fluteCount,
        _S.paramTwistPerMm: shading.twistPerMm,
        _S.paramTwistTop: shading.twistTop,
        _S.paramCastHeight: shading.castHeight,
        _S.paramRunoutStart: shading.runoutStart,
        _S.paramRunoutEnd: shading.runoutEnd,
        _S.paramBoundRadius: shading.boundRadius,
        _S.paramMaskLevels: inside.height.toDouble(),
        _S.paramSectionMin: inside.sectionMin,
        _S.paramShadeStride: SpinningToolMaterialConstants.shadeStride
            .toDouble(),
        _S.paramMetallic: metallic,
        _S.paramRoughness: roughness,
        _S.paramLightScale: lightScale,
        _S.paramEnvironmentScale: environmentScale,
      };
      for (final MapEntry(:key, :value) in floats.entries) {
        await instance.setParameterFloat(key, value);
      }
      for (final (name, v) in [
        (_S.paramKeyLight, lights.key),
        (_S.paramFillLight, lights.fill),
        (_S.paramRimLight, lights.rim),
      ]) {
        await instance.setParameterFloat3(name, v.x, v.y, v.z);
      }
      final (r, g, b) = colorToLinearRgb(color);
      await instance.setParameterFloat3(_S.paramBaseColor, r, g, b);

      return instance;
    } on Exception catch (e, stackTrace) {
      _log.severe(
        'ToolIndicatorMaterialService: failed to create spinning instance',
        e,
        stackTrace,
      );

      return null;
    }
  }

  /// [a] and [b] interleaved, two floats a texel.
  static Float32List _interleaved(Float32List a, Float32List b) {
    final out = Float32List(a.length * 2);
    for (var i = 0; i < a.length; i++) {
      out[i * 2] = a[i];
      out[i * 2 + 1] = b[i];
    }
    return out;
  }

  /// Destroy the instances of [category], then the textures they sampled.
  /// Call once the category's old geometry is destroyed.
  @override
  Future<void> destroyCategoryInstances(String category) async {
    await _instances.destroyCategory(category);
    await _releaseAll(_textures.remove(category) ?? const []);
  }

  /// Stop tracking the instances of [category] without destroying them,
  /// for a rebuild whose old geometry may not all be destroyed. [dispose]
  /// destroys them.
  @override
  void clearCategoryInstances(String category) {
    _instances.detachCategory(category);
    _detachedTextures.addAll(_textures.remove(category) ?? const []);
  }

  Future<void> _releaseAll(List<DataTexture> textures) async {
    for (final t in textures) {
      try {
        await _release(t.texture, t.sampler);
      } on Exception catch (e) {
        _log.severe(
          'ToolIndicatorMaterialService: failed to destroy texture',
          e,
        );
      }
    }
  }

  /// Destroy every instance this service created, then the material.
  ///
  /// Call after the geometry that uses the instances is destroyed: Filament
  /// refuses to destroy an instance a renderable still uses.
  @override
  Future<void> dispose() async {
    await _instances.destroyAll();
    await _releaseAll([
      for (final list in _textures.values) ...list,
      ..._detachedTextures,
    ]);
    _textures.clear();
    _detachedTextures.clear();
    final spinning = _spinning;
    _spinning = null;
    if (spinning != null) {
      try {
        await spinning.destroy();
      } on Exception catch (e) {
        _log.severe(
          'ToolIndicatorMaterialService: failed to destroy spinning material',
          e,
        );
      }
    }

    if (_material != null) {
      try {
        await _material!.destroy();
      } on Exception catch (e) {
        _log.severe(
          'ToolIndicatorMaterialService: failed to destroy material',
          e,
        );
      }
      _material = null;
    }
  }
}

/// Uploads [data] as a [width] by [height] texture of [format], read texel
/// by texel.
Future<DataTexture?> _uploadDataTexture(
  TypedData data, {
  required int width,
  required int height,
  required DataTextureFormat format,
}) async {
  final filament = FilamentApp.instance;
  if (filament == null) return null;
  final (textureFormat, pixelFormat, pixelType) = switch (format) {
    DataTextureFormat.r32f => (
      TextureFormat.R32F,
      PixelDataFormat.R,
      PixelDataType.FLOAT,
    ),
    DataTextureFormat.rg32f => (
      TextureFormat.RG32F,
      PixelDataFormat.RG,
      PixelDataType.FLOAT,
    ),
    DataTextureFormat.rgba8 => (
      TextureFormat.RGBA8,
      PixelDataFormat.RGBA,
      PixelDataType.UBYTE,
    ),
  };
  final texture = await filament.createTexture(
    width,
    height,
    textureFormat: textureFormat,
    flags: const {
      TextureUsage.TEXTURE_USAGE_SAMPLEABLE,
      TextureUsage.TEXTURE_USAGE_UPLOADABLE,
    },
  );
  await texture.setImage(
    0,
    data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    width,
    height,
    pixelFormat,
    pixelType,
  );
  final sampler = await filament.createTextureSampler(
    minFilter: TextureMinFilter.NEAREST,
    magFilter: TextureMagFilter.NEAREST,
  );
  return (texture: texture, sampler: sampler);
}

Future<void> _releaseDataTexture(
  Texture<dynamic> texture,
  TextureSampler sampler,
) async {
  await texture.destroy();
  await sampler.dispose();
}

/// Named constants for the spinning tool's ray-cast material.
class SpinningToolMaterialConstants {
  SpinningToolMaterialConstants._();

  /// Asset path for the compiled material.
  static const materialAssetPath = 'assets/materials/spinning_tool.filamat';

  /// Every how many of a pixel's hits one is refined and shaded: coverage
  /// counts every hit, and the shading averages 32 / [shadeStride] of them.
  static const shadeStride = 2;

  /// Parameter names (must match spinning_tool.mat definitions).
  static const paramSection = 'section';
  static const paramEnvelope = 'envelope';
  static const paramSectionTexels = 'sectionTexels';
  static const paramEnvelopeTexels = 'envelopeTexels';
  static const paramPitch = 'pitch';
  static const paramTwistPerMm = 'twistPerMm';
  static const paramTwistTop = 'twistTop';
  static const paramCastHeight = 'castHeight';
  static const paramRunoutStart = 'runoutStart';
  static const paramRunoutEnd = 'runoutEnd';
  static const paramBoundRadius = 'boundRadius';
  static const paramInsideMask = 'insideMask';
  static const paramMaskLevels = 'maskLevels';
  static const paramSectionMin = 'sectionMin';
  static const paramShadeStride = 'shadeStride';
  static const paramKeyLight = 'keyLight';
  static const paramFillLight = 'fillLight';
  static const paramRimLight = 'rimLight';
  static const paramBaseColor = 'baseColor';
  static const paramMetallic = 'metallic';
  static const paramRoughness = 'roughness';
  static const paramLightScale = 'lightScale';
  static const paramEnvironmentScale = 'environmentScale';
}

/// Named constants for the tool indicator PBR material.
class ToolIndicatorMaterialConstants {
  ToolIndicatorMaterialConstants._();

  /// Asset path for the compiled PBR material.
  static const materialAssetPath = 'assets/materials/tool_indicator.filamat';

  /// Material parameter names (must match tool_indicator.mat definitions).
  static const paramBaseColorFactor = 'baseColorFactor';
  static const paramMetallic = 'metallic';
  static const paramRoughness = 'roughness';
  static const paramReflectance = 'reflectance';

  /// Metallic and roughness parameter names of Filament's ubershader, which
  /// the translucent instance draws in.
  static const paramUbershaderMetallic = 'metallicFactor';
  static const paramUbershaderRoughness = 'roughnessFactor';
}
