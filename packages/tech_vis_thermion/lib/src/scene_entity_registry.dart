/// Per-frame update behavior for a scene entity.
// ignore: prefer-match-file-name
enum EntityUpdateType {
  /// No per-frame update — static geometry.
  none,

  /// Per-frame camera-facing billboard transform.
  billboard,

  /// Per-frame leader line segment transform.
  leaderSegment,

  /// Per-frame border line segment transform (callout billboard border).
  borderSegment,

  /// Per-frame transform of a movable segment, from its stored endpoints.
  movableSegment,

  /// Per-frame marker transform that keeps a sphere at its pixel diameter.
  marker,

  /// Per-frame dimension line segment transform, from a pool per
  /// dimension.
  dimensionSegment,
}

/// A tracked scene entity with its asset, category, and per-frame update type.
class SceneEntityHandle<T> {
  final T asset;
  final String category;
  final EntityUpdateType updateType;

  /// Optional identifier for named lookups, such as a callout id.
  final String? objectId;

  /// Optional opaque metadata for per-frame update logic.
  final Object? metadata;

  const SceneEntityHandle({
    required this.asset,
    required this.category,
    required this.updateType,
    this.objectId,
    this.metadata,
  });
}

/// Centralized registry for scene entity handles: each drawn asset with
/// its category and the per-frame update it takes, in one queryable store.
///
/// Generic over the asset type [T] to support testing without Filament.
class SceneEntityRegistry<T> {
  final Map<String, List<SceneEntityHandle<T>>> _byCategory = {};
  final Map<String, int> _versions = {};

  /// Register an entity handle.
  void register(SceneEntityHandle<T> handle) {
    _byCategory.putIfAbsent(handle.category, () => []).add(handle);
  }

  /// All handles in a given category.
  List<SceneEntityHandle<T>> byCategory(String category) {
    return _byCategory[category] ?? const [];
  }

  /// All handles with a given update type.
  List<SceneEntityHandle<T>> byUpdateType(EntityUpdateType type) {
    return _byCategory.values
        .expand((handles) => handles)
        .where((h) => h.updateType == type)
        .toList();
  }

  /// Remove a handle by its [objectId]. Returns the removed handle, or null.
  SceneEntityHandle<T>? removeByObjectId(String id) {
    for (final handles in _byCategory.values) {
      for (int i = 0; i < handles.length; i++) {
        if (handles[i].objectId == id) {
          return handles.removeAt(i);
        }
      }
    }

    return null;
  }

  /// Remove the first handle matching [asset] in [category].
  ///
  /// Used to replace a generic-loop entry with a properly tagged one
  /// (e.g., promoting a callout billboard from EntityUpdateType.none to
  /// EntityUpdateType.billboard with an objectId).
  SceneEntityHandle<T>? removeByAsset(String category, T asset) {
    final handles = _byCategory[category];
    if (handles == null) return null;
    for (int i = 0; i < handles.length; i++) {
      if (identical(handles[i].asset, asset)) {
        return handles.removeAt(i);
      }
    }

    return null;
  }

  /// Remove all handles with a given update type across all categories.
  ///
  /// Returns the removed handles. Use when destroying assets that span
  /// categories (e.g., leader line assets owned by a different category).
  List<SceneEntityHandle<T>> removeByUpdateType(EntityUpdateType type) {
    final removed = <SceneEntityHandle<T>>[];
    for (final entry in _byCategory.entries) {
      entry.value.removeWhere((h) {
        if (h.updateType == type) {
          removed.add(h);

          return true;
        }

        return false;
      });
    }

    return removed;
  }

  /// Remove all handles in a category and return their assets for cleanup.
  List<T> clearCategory(String category) {
    final handles = _byCategory.remove(category);
    if (handles == null) return const [];

    return handles.map((h) => h.asset).toList();
  }

  /// Get the version for a category (-1 if never set).
  int getVersion(String category) => _versions[category] ?? -1;

  /// Set the version for a category.
  void setVersion(String category, int version) {
    _versions[category] = version;
  }

  /// Remove all handles and version data.
  void clear() {
    _byCategory.clear();
    _versions.clear();
  }
}
