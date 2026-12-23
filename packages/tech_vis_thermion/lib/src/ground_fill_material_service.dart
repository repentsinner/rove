import 'package:logging/logging.dart';
import 'package:meta/meta.dart' show visibleForTesting;
import 'package:tech_lines/tech_lines.dart' show AssetLoader;
import 'package:tech_vis_renderer/tech_vis_renderer.dart' show SceneColor;
import 'package:thermion_dart/thermion_dart.dart';

import 'ground_fade.dart';
import 'material_instance_tracker.dart';
import 'primitive_drawing.dart' show linearRgbOf;
import 'thermion_scene_setup.dart' show CategoryMaterials;

final _log = Logger('GroundFillMaterialService');

/// Loads and manages the ground fill material, the faint surface under a
/// ground grid that fades out where the grid does.
///
/// The material is the caller's: it loads from [materialAsset], takes the
/// fill color as [paramFillColor], and takes [GroundFadeParameters.values]
/// by name. Instances are tracked per scene category so that redrawing one
/// ground plane releases only its own.
class GroundFillMaterialService implements CategoryMaterials {
  /// A service that loads its material from the asset [materialAsset].
  GroundFillMaterialService(String this.materialAsset);

  /// A service over an already-loaded [material], so tests can create and
  /// dispose instances without the Filament runtime.
  @visibleForTesting
  GroundFillMaterialService.withMaterial(Material<dynamic> material)
    : _material = material,
      materialAsset = null;

  /// Asset key of the compiled ground fill material, or null for a service
  /// over a material already loaded.
  final String? materialAsset;

  /// The fill's color, linear RGB at its alpha.
  static const paramFillColor = 'fillColor';

  Material<dynamic>? _material;
  final _instances = MaterialInstanceTracker('GroundFillMaterialService');

  /// Whether the material has been loaded successfully.
  bool get isInitialized => _material != null;

  /// Loads the ground fill material through [loadAsset], which rejects a
  /// package Filament cannot parse.
  ///
  /// Must be called after the Filament viewer is created. Safe to call
  /// multiple times; later calls do nothing.
  @override
  Future<void> initialize(AssetLoader loadAsset) async {
    final asset = materialAsset;
    if (_material != null || asset == null) return;

    final filament = FilamentApp.instance;
    if (filament == null) {
      _log.severe('FilamentApp not initialized');
      return;
    }

    try {
      _material = await filament.createMaterial(await loadAsset(asset));
    } on Exception catch (e, stackTrace) {
      _log.severe('failed to load the ground fill material', e, stackTrace);
    }
  }

  /// Create an instance that tints toward [color] at its alpha and fades
  /// out as [fade] sets, tracked under [category].
  ///
  /// Returns null when the material has not loaded.
  Future<MaterialInstance<dynamic>?> createInstance(
    SceneColor color, {
    required String category,
    required GroundFadeParameters fade,
  }) async {
    final material = _material;
    if (material == null) return null;

    try {
      final instance = await material.createInstance();
      _instances.add(category, instance);

      // Scene colors are sRGB; Filament expects linear RGB.
      final (r, g, b) = linearRgbOf(color);
      await instance.setParameterFloat4(paramFillColor, r, g, b, color.a);
      for (final MapEntry(:key, :value) in fade.values.entries) {
        await switch (value) {
          [final x] => instance.setParameterFloat(key, x),
          [final x, final y] => instance.setParameterFloat2(key, x, y),
          [final x, final y, final z] => instance.setParameterFloat3(
            key,
            x,
            y,
            z,
          ),
          _ => throw StateError('fade parameter $key holds ${value.length}'),
        };
      }

      return instance;
    } on Exception catch (e, stackTrace) {
      _log.severe('failed to create a ground fill instance', e, stackTrace);

      return null;
    }
  }

  /// Destroy the instances of [category]. Call once the category's old
  /// geometry is destroyed.
  @override
  Future<void> destroyCategoryInstances(String category) =>
      _instances.destroyCategory(category);

  /// Stop tracking the instances of [category] without destroying them,
  /// for a rebuild whose old geometry may not all be destroyed. [dispose]
  /// destroys them.
  @override
  void clearCategoryInstances(String category) {
    _instances.detachCategory(category);
  }

  /// Destroy every instance this service created, then the material.
  ///
  /// Call after the geometry that uses the instances is destroyed: Filament
  /// refuses to destroy an instance a renderable still uses.
  @override
  Future<void> dispose() async {
    await _instances.destroyAll();
    final material = _material;
    _material = null;
    if (material == null) return;
    try {
      await material.destroy();
    } on Exception catch (e) {
      _log.severe('failed to destroy the ground fill material', e);
    }
  }
}
