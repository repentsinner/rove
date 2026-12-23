import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:equatable/equatable.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import '../services/machine_message_distributor.dart';
import 'link_keyed.dart';

final _log = Logger('MachineSystemInfoCubit');

/// Cubit for managing machine system information (static data received during connection)
/// Focused single-responsibility component for system/build info
///
/// The build info is a fact of the link it was received on
/// ([LinkKeyed]). The cubit reads the controller's address from the
/// link's owner when it loads or saves the cache, and holds no copy of it
/// (§spec:derived-state).
class MachineSystemInfoCubit extends Cubit<MachineSystemInfoState>
    with LinkKeyed<MachineSystemInfoState> {
  final MachineMessageDistributor _messageDistributor;

  @override
  final ConnectionStateProvider link;

  final BuildInfoCacheRepository? _buildInfoCache;
  StreamSubscription<SystemInfoUpdate>? _systemInfoSubscription;
  StreamSubscription<FirmwareWelcomeUpdate>? _firmwareWelcomeSubscription;
  StreamSubscription<PluginsDetectedUpdate>? _pluginsDetectedSubscription;

  /// Marks the open link's state as what the cache had for its address,
  /// with no live answer yet. The cache is keyed by address, and another
  /// controller can answer at the same address, so the first live answer
  /// replaces the cached map instead of merging into it.
  final LinkFact<bool> _showsCachedInfo = LinkFact<bool>();

  MachineSystemInfoCubit(
    this._messageDistributor, {
    required this.link,
    BuildInfoCacheRepository? buildInfoCache,
  }) : _buildInfoCache = buildInfoCache,
       super(const MachineSystemInfoInitial()) {
    followLink();
    _initializeSystemInfoStreams();
  }

  /// The cache stands in until the controller answers, so it is read when
  /// the link connects.
  @override
  void onLinkChanged(CncConnectionState connectionState) {
    if (connectionState is CncConnected) {
      unawaited(_loadFromCache(connectionState.url));
    }
  }

  /// The address of the controller on the open link, read from the
  /// link's owner. Null while the link is closed.
  String? get _controllerUrl {
    final connection = link.connectionState;
    return connection.linkOpen ? connection.url : null;
  }

  bool get _holdsCachedInfo =>
      _showsCachedInfo.read(openLinkGeneration) ?? false;

  /// Update system information from machine controller state
  void updateSystemInfo({
    Map<String, String>? systemInfo,
    Map<String, String>? plugins,
    String? firmwareVersion,
    String? hardwareVersion,
  }) {
    final currentState = state;

    // Preserve existing values if new ones aren't provided
    emit(
      MachineSystemInfoUpdated(
        systemInfo:
            systemInfo ??
            (currentState is MachineSystemInfoUpdated
                ? currentState.systemInfo
                : const {}),
        plugins:
            plugins ??
            (currentState is MachineSystemInfoUpdated
                ? currentState.plugins
                : const {}),
        firmwareVersion:
            firmwareVersion ??
            (currentState is MachineSystemInfoUpdated
                ? currentState.firmwareVersion
                : null),
        hardwareVersion:
            hardwareVersion ??
            (currentState is MachineSystemInfoUpdated
                ? currentState.hardwareVersion
                : null),
      ),
    );

    // Persist to cache when live data arrives
    _saveToCache();
  }

  /// Update only system info from bracket messages
  void updateSystemInfoData(Map<String, String> systemInfo) {
    final currentState = _holdsCachedInfo
        ? const MachineSystemInfoInitial()
        : state;
    _showsCachedInfo.forget();

    // Extract plugins from systemInfo and accumulate them
    final existingPlugins = currentState is MachineSystemInfoUpdated
        ? Map<String, String>.from(currentState.plugins)
        : <String, String>{};

    // Extract and parse new plugins from systemInfo
    final newPlugins = <String, String>{};
    final nonPluginSystemInfo = <String, String>{};
    String? extractedHardwareVersion;

    for (final entry in systemInfo.entries) {
      if (entry.key.startsWith('Plugin: ')) {
        // Parse plugin name and version from value like "Bootloader Entry v0.01"
        final pluginParts = _parsePluginInfo(entry.value);
        if (pluginParts != null) {
          newPlugins[pluginParts.name] = pluginParts.version;
        } else {
          // Fallback for unparseable plugin format
          newPlugins['Unknown Plugin'] = entry.value;
        }
      } else if (entry.key == 'Board') {
        // Extract hardware version from board information
        extractedHardwareVersion = entry.value;
        nonPluginSystemInfo[entry.key] = entry.value;
      } else {
        nonPluginSystemInfo[entry.key] = entry.value;
      }
    }

    // Merge existing plugins with new plugins
    existingPlugins.addAll(newPlugins);

    // Merge with existing systemInfo
    final existingSystemInfo = currentState is MachineSystemInfoUpdated
        ? Map<String, String>.from(currentState.systemInfo)
        : <String, String>{};
    existingSystemInfo.addAll(nonPluginSystemInfo);

    // Update with accumulated data, including hardware version if found
    updateSystemInfo(
      systemInfo: existingSystemInfo,
      plugins: existingPlugins,
      hardwareVersion: extractedHardwareVersion,
    );
  }

  /// Update only plugins map
  void updatePlugins(Map<String, String> plugins) {
    updateSystemInfo(plugins: plugins);
  }

  /// Update firmware information
  void updateFirmwareInfo({String? firmwareVersion, String? hardwareVersion}) {
    updateSystemInfo(
      firmwareVersion: firmwareVersion,
      hardwareVersion: hardwareVersion,
    );
  }

  /// Load cached build info for a controller URL.
  ///
  /// Only emits if the current state has no data yet (i.e. the live
  /// $I response hasn't arrived). This ensures fresh data always wins. The
  /// load carries the generation of the link it started on, and a load
  /// that finishes on another link, or with the link closed, is discarded
  /// (§spec:memoized-derivations, long-running derivations).
  Future<void> _loadFromCache(String url) async {
    final cache = _buildInfoCache;
    final generation = openLinkGeneration;
    if (cache == null || generation == null) return;

    try {
      final cached = await cache.load(url);
      if (cached == null || !cached.hasData) return;
      if (isClosed || openLinkGeneration != generation) return;

      // Only apply cache if we haven't received live data yet
      if (state is MachineSystemInfoInitial) {
        _log.fine('Loaded cached build info for $url');
        _showsCachedInfo.hold(true, generation);
        emit(
          MachineSystemInfoUpdated(
            systemInfo: cached.systemInfo,
            plugins: cached.plugins,
          ),
        );
      }
    } on Object catch (e) {
      _log.warning('Failed to load build info cache for $url', e);
    }
  }

  /// Save current state to cache if we have a URL and data.
  Future<void> _saveToCache() async {
    final cache = _buildInfoCache;
    final url = _controllerUrl;
    if (cache == null || url == null) return;

    final currentState = state;
    if (currentState is! MachineSystemInfoUpdated) return;
    if (!currentState.hasSystemInfo) return;

    try {
      await cache.save(
        CachedBuildInfo(
          controllerUrl: url,
          plugins: currentState.plugins,
          systemInfo: currentState.systemInfo,
          cachedAt: DateTime.now().toUtc().toIso8601String(),
        ),
      );
    } on Object catch (e) {
      _log.warning('Failed to save build info cache', e);
    }
  }

  /// Initialize subscriptions to system info streams from message distributor
  void _initializeSystemInfoStreams() {
    // Subscribe to system info updates
    _systemInfoSubscription = _messageDistributor.systemInfoUpdates.listen(
      (systemInfoUpdate) {
        updateSystemInfoData(systemInfoUpdate.systemInfo);
      },
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              'System info transport failure: '
              '${error.message}',
              error.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'System info protocol failure: '
              '${error.message}',
              error.cause,
            );
          case CommandRejection():
            _log.severe('System info command rejected: ${error.message}');
          default:
            _log.severe('System info stream error: $error');
        }
      },
    );

    // Subscribe to firmware welcome messages
    _firmwareWelcomeSubscription = _messageDistributor.firmwareWelcomeUpdates
        .listen(
          (firmwareUpdate) {
            updateFirmwareInfo(firmwareVersion: firmwareUpdate.firmwareVersion);
          },
          onError: (Object error) {
            switch (error) {
              case TransportFailure():
                _log.severe(
                  'Firmware stream transport failure: '
                  '${error.message}',
                  error.cause,
                );
              case ProtocolFailure():
                _log.severe(
                  'Firmware stream protocol failure: '
                  '${error.message}',
                  error.cause,
                );
              case CommandRejection():
                _log.severe(
                  'Firmware stream command rejected: ${error.message}',
                );
              default:
                _log.severe('Firmware stream error: $error');
            }
          },
        );

    // Subscribe to plugin detection
    _pluginsDetectedSubscription = _messageDistributor.pluginsDetectedUpdates
        .listen(
          (pluginsUpdate) {
            // Convert plugin list to plugin map (name -> version)
            final pluginsMap = <String, String>{};
            for (final plugin in pluginsUpdate.plugins) {
              final parsed = _parsePluginInfo(plugin);
              if (parsed != null) {
                pluginsMap[parsed.name] = parsed.version;
              }
            }
            updatePlugins(pluginsMap);
          },
          onError: (Object error) {
            switch (error) {
              case TransportFailure():
                _log.severe(
                  'Plugins stream transport failure: '
                  '${error.message}',
                  error.cause,
                );
              case ProtocolFailure():
                _log.severe(
                  'Plugins stream protocol failure: '
                  '${error.message}',
                  error.cause,
                );
              case CommandRejection():
                _log.severe(
                  'Plugins stream command rejected: ${error.message}',
                );
              default:
                _log.severe('Plugins stream error: $error');
            }
          },
        );
  }

  /// Parse plugin information from format like "Bootloader Entry v0.01" or "FS macro plugin v0.05"
  /// Returns null if format cannot be parsed
  ({String name, String version})? _parsePluginInfo(String pluginValue) {
    // Look for version pattern at the end (v followed by numbers and dots)
    final versionRegex = RegExp(r'\s+v(\d+(?:\.\d+)*)\s*$');
    final match = versionRegex.firstMatch(pluginValue);

    if (match != null) {
      final version = 'v${match.group(1)}';
      final name = pluginValue.substring(0, match.start).trim();

      if (name.isNotEmpty) {
        return (name: name, version: version);
      }
    }

    // Fallback: if no version pattern found, treat entire string as name
    return (name: pluginValue.trim(), version: 'unknown');
  }

  @override
  Future<void> close() {
    _systemInfoSubscription?.cancel();
    _firmwareWelcomeSubscription?.cancel();
    _pluginsDetectedSubscription?.cancel();

    return super.close();
  }
}

/// States for machine system information (static data received once during connection)
@immutable
abstract class MachineSystemInfoState extends Equatable {
  const MachineSystemInfoState();

  @override
  List<Object?> get props => [];
}

class MachineSystemInfoInitial extends MachineSystemInfoState {
  const MachineSystemInfoInitial();
}

class MachineSystemInfoUpdated extends MachineSystemInfoState {
  final Map<String, String> systemInfo;
  final Map<String, String> plugins; // plugin name -> version
  final String? firmwareVersion;
  final String? hardwareVersion;

  const MachineSystemInfoUpdated({
    this.systemInfo = const {},
    this.plugins = const {},
    this.firmwareVersion,
    this.hardwareVersion,
  });

  @override
  List<Object?> get props => [
    systemInfo,
    plugins,
    firmwareVersion,
    hardwareVersion,
  ];

  /// Check if we have any system information available
  bool get hasSystemInfo => systemInfo.isNotEmpty || plugins.isNotEmpty;

  /// Check if we have firmware version information
  bool get hasFirmwareInfo =>
      firmwareVersion != null || hardwareVersion != null;

  /// Get formatted system information for display
  Map<String, String> get formattedSystemInfo {
    final formatted = <String, String>{};

    // Add basic firmware info
    if (firmwareVersion case final fwVersion?) {
      formatted['Firmware Version'] = fwVersion;
    }
    if (hardwareVersion case final hwVersion?) {
      formatted['Hardware Version'] = hwVersion;
    }

    // Add plugins
    if (plugins.isNotEmpty) {
      final pluginList = plugins.entries
          .map((entry) => '${entry.key} ${entry.value}')
          .join(', ');
      formatted['Plugins'] = '${plugins.length} detected: $pluginList';
    }

    // Add system info from bracket messages
    formatted.addAll(systemInfo);

    return formatted;
  }
}
