import 'package:logging/logging.dart';
import 'package:thermion_dart/thermion_dart.dart' show MaterialInstance;

final _log = Logger('MaterialInstanceTracker');

/// The material instances one material service created, by scene
/// category, until each is destroyed.
///
/// Filament refuses to destroy an instance a renderable still uses, and a
/// material while an instance of it lives. So a category's instances are
/// destroyed after its geometry, and every instance before its material.
class MaterialInstanceTracker {
  MaterialInstanceTracker(this._owner);

  /// The owning service, named in log messages.
  final String _owner;

  final Map<String, List<MaterialInstance<dynamic>>> _byCategory = {};
  final Set<MaterialInstance<dynamic>> _live = {};

  // Instances whose geometry may still exist, kept for destroyAll.
  final List<MaterialInstance<dynamic>> _detached = [];

  void add(String category, MaterialInstance<dynamic> instance) {
    _byCategory.putIfAbsent(category, () => []).add(instance);
    _live.add(instance);
  }

  /// Whether [instance] is tracked and not yet being destroyed. A caller
  /// that sets parameters across awaits checks this before each call, so it
  /// never touches an instance queued for destruction.
  bool isLive(MaterialInstance<dynamic> instance) => _live.contains(instance);

  /// The live instances of [category].
  List<MaterialInstance<dynamic>> inCategory(String category) =>
      List.of(_byCategory[category] ?? const []);

  /// Every live instance.
  List<MaterialInstance<dynamic>> get all => List.of(_live);

  /// Destroy the instances of [category] and return them. Call once the
  /// category's geometry is destroyed.
  Future<List<MaterialInstance<dynamic>>> destroyCategory(
    String category,
  ) async {
    final instances = _untrack(category);
    await _destroy(instances);

    return instances;
  }

  /// Stop tracking the instances of [category] without destroying them,
  /// for when its geometry may still exist. [destroyAll] destroys them.
  List<MaterialInstance<dynamic>> detachCategory(String category) {
    final instances = _untrack(category);
    _detached.addAll(instances);

    return instances;
  }

  /// Destroy every instance, live or detached. Call once all geometry is
  /// destroyed, before the materials.
  Future<void> destroyAll() async {
    final instances = [..._live, ..._detached];
    _byCategory.clear();
    _live.clear();
    _detached.clear();
    await _destroy(instances);
  }

  List<MaterialInstance<dynamic>> _untrack(String category) {
    final instances = _byCategory.remove(category) ?? [];
    _live.removeAll(instances);

    return instances;
  }

  Future<void> _destroy(List<MaterialInstance<dynamic>> instances) async {
    for (final instance in instances) {
      try {
        await instance.destroy();
      } on Exception catch (e) {
        _log.severe('$_owner: failed to destroy a material instance', e);
      }
    }
  }
}
