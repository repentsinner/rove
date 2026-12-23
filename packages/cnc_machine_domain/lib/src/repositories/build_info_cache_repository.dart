import '../value_objects/cached_build_info.dart';

/// Persistence interface for cached build info ($I response).
///
/// Stores build info keyed by controller URL so controllers that
/// never reach Idle during a session can use data from a prior connection.
abstract class BuildInfoCacheRepository {
  /// Load cached build info for [controllerUrl].
  ///
  /// Returns null if no cache entry exists for this URL.
  Future<CachedBuildInfo?> load(String controllerUrl);

  /// Save build info for [controllerUrl].
  Future<void> save(CachedBuildInfo buildInfo);

  /// Remove cached build info for [controllerUrl].
  Future<void> remove(String controllerUrl);
}
