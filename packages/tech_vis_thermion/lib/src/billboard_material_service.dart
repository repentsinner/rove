import 'package:logging/logging.dart';
import 'package:meta/meta.dart' show visibleForTesting;
import 'package:tech_lines/tech_lines.dart' show AssetLoader;
import 'package:thermion_dart/thermion_dart.dart';

import 'billboard_drawing.dart' show ThermionBillboards;

final _log = Logger('BillboardMaterialService');

/// Loads this package's billboard material, which every text
/// billboard draws an instance of.
///
/// Each billboard's instance goes with its asset, as the ubershader
/// instances it replaces did, so the service holds only the material.
class BillboardMaterialService {
  BillboardMaterialService();

  /// A service over an already-loaded [material], so tests can draw
  /// billboards without the Filament runtime.
  @visibleForTesting
  BillboardMaterialService.withMaterial(Material<dynamic> material)
    : _material = material;

  /// The loaded material, or null before [initialize] succeeds.
  Material<dynamic>? get material => _material;
  Material<dynamic>? _material;

  /// Loads the material through [loadAsset], which rejects a package
  /// Filament cannot parse.
  ///
  /// Must be called after the Filament viewer is created. Later calls do
  /// nothing once it has loaded.
  Future<void> initialize(AssetLoader loadAsset) async {
    if (_material != null) return;

    if (FilamentApp.instance == null) {
      _log.severe('FilamentApp not initialized');
      return;
    }

    try {
      _material = await ThermionBillboards.loadMaterial(loadAsset);
    } on Exception catch (e, stackTrace) {
      _log.severe('failed to load the billboard material', e, stackTrace);
    }
  }
}
