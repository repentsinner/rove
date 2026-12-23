import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Cached build info ($I response) for a controller, keyed by URL.
///
/// Stores the plugin list and system info map so that controllers which
/// never reach Idle during a session (e.g. paused job) can still surface
/// build info from a prior connection.
@immutable
class CachedBuildInfo extends Equatable {
  /// Controller URL this cache entry belongs to.
  final String controllerUrl;

  /// Plugin name-to-version map (e.g. {"Bootloader Entry": "v0.01"}).
  final Map<String, String> plugins;

  /// System info key-value pairs from bracket messages (Board, etc.).
  final Map<String, String> systemInfo;

  /// ISO 8601 timestamp of when this entry was cached.
  final String cachedAt;

  const CachedBuildInfo({
    required this.controllerUrl,
    required this.plugins,
    required this.systemInfo,
    required this.cachedAt,
  });

  /// Whether this cache entry contains any useful data.
  bool get hasData => plugins.isNotEmpty || systemInfo.isNotEmpty;

  /// Serialize to a JSON-compatible map.
  Map<String, dynamic> toJson() => {
    'controllerUrl': controllerUrl,
    'plugins': plugins,
    'systemInfo': systemInfo,
    'cachedAt': cachedAt,
  };

  /// Deserialize from a JSON-compatible map.
  ///
  /// Returns null if the map is malformed.
  static CachedBuildInfo? fromJson(Map<String, dynamic> json) {
    final url = json['controllerUrl'];
    final plugins = json['plugins'];
    final systemInfo = json['systemInfo'];
    final cachedAt = json['cachedAt'];

    if (url is! String || cachedAt is! String) return null;

    return CachedBuildInfo(
      controllerUrl: url,
      plugins: _castStringMap(plugins),
      systemInfo: _castStringMap(systemInfo),
      cachedAt: cachedAt,
    );
  }

  static Map<String, String> _castStringMap(dynamic value) {
    if (value is Map) {
      return value.map((key, val) => MapEntry(key.toString(), val.toString()));
    }
    return const {};
  }

  @override
  List<Object?> get props => [controllerUrl, plugins, systemInfo, cachedAt];
}
