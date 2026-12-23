import 'dart:convert';

import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _log = Logger('SharedPreferencesBuildInfoCacheRepository');

/// SharedPreferences-backed implementation of [BuildInfoCacheRepository].
///
/// Stores each controller's build info as a JSON string keyed by
/// `rove.buildInfoCache.<url>`. The URL is used directly as the key
/// suffix — SharedPreferences handles arbitrary string keys.
class SharedPreferencesBuildInfoCacheRepository
    implements BuildInfoCacheRepository {
  static const _keyPrefix = 'rove.buildInfoCache.';

  @override
  Future<CachedBuildInfo?> load(String controllerUrl) async {
    final prefs = await SharedPreferences.getInstance();
    final json = prefs.getString('$_keyPrefix$controllerUrl');
    if (json == null) return null;

    try {
      final map = jsonDecode(json) as Map<String, dynamic>;
      return CachedBuildInfo.fromJson(map);
    } on Object catch (e) {
      _log.warning('Failed to decode cached build info for $controllerUrl', e);
      return null;
    }
  }

  @override
  Future<void> save(CachedBuildInfo buildInfo) async {
    final prefs = await SharedPreferences.getInstance();
    final json = jsonEncode(buildInfo.toJson());
    await prefs.setString('$_keyPrefix${buildInfo.controllerUrl}', json);
  }

  @override
  Future<void> remove(String controllerUrl) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('$_keyPrefix$controllerUrl');
  }
}
