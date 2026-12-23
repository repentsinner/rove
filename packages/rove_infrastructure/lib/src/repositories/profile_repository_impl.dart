import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:uuid/uuid.dart';

import 'mappers/machine_profile_mapper.dart';

/// Implementation of ProfileRepository using JSON file persistence
final _log = Logger('ProfileRepositoryImpl');

/// Reads and writes the encoded profile settings.
abstract interface class ProfileSettingsStore {
  /// Returns the stored settings, or null when none are stored.
  Future<String?> read();

  /// Replaces the stored settings with [contents].
  Future<void> write(String contents);
}

/// Stores the profile settings in `settings.json` in the application
/// documents directory.
class DocumentsProfileSettingsStore implements ProfileSettingsStore {
  static const String _settingsFileName = 'settings.json';

  const DocumentsProfileSettingsStore();

  Future<File> _file() async {
    final directory = await getApplicationDocumentsDirectory();

    return File('${directory.path}/$_settingsFileName');
  }

  @override
  Future<String?> read() async {
    final file = await _file();
    if (!await file.exists()) return null;

    return file.readAsString();
  }

  @override
  Future<void> write(String contents) async {
    final file = await _file();
    await file.writeAsString(contents);
  }
}

class ProfileRepositoryImpl implements ProfileRepository {
  static const _uuid = Uuid();

  final ProfileSettingsStore _store;

  // In-memory cache for performance
  Map<String, MachineProfile> _profilesCache = {};
  String? _activeProfileId;
  bool _cacheInitialized = false;

  /// The tail of the write queue. Each write starts when the one before it
  /// has finished, whether it succeeded or not.
  Future<void> _writes = Future.value();

  // Streams for reactive updates
  final StreamController<List<MachineProfile>> _profilesController =
      StreamController<List<MachineProfile>>.broadcast();
  final StreamController<MachineProfile?> _activeProfileController =
      StreamController<MachineProfile?>.broadcast();

  ProfileRepositoryImpl({
    ProfileSettingsStore store = const DocumentsProfileSettingsStore(),
  }) : _store = store;

  @override
  Stream<List<MachineProfile>> get profilesStream => _profilesController.stream;

  @override
  Stream<MachineProfile?> get activeProfileStream =>
      _activeProfileController.stream;

  @override
  MachineProfile? get activeProfile => _profilesCache[_activeProfileId];

  @override
  List<MachineProfile> get profiles =>
      _profilesCache.values.toList()..sort((a, b) => a.name.compareTo(b.name));

  /// The one load of the cache from storage, shared by every caller.
  Future<void>? _cacheLoad;

  /// Initialize cache from storage if needed
  Future<void> _ensureCacheInitialized() => _cacheLoad ??= _loadCache();

  Future<void> _loadCache() async {
    if (_cacheInitialized) return;

    try {
      final settings = await _loadSettings();
      final profiles = settings['profiles'] as Map<String, dynamic>? ?? {};
      _profilesCache = {};

      // Load profiles into cache
      for (final entry in profiles.entries) {
        _profilesCache[entry.key] = MachineProfileMapper.fromJson(
          entry.value as Map<String, dynamic>,
        );
      }

      _activeProfileId = settings['activeProfileId'] as String?;
      _cacheInitialized = true;

      // Emit initial state
      _emitProfilesUpdate();
      _emitActiveProfileUpdate();
    } on Exception catch (e) {
      _log.severe('Failed to initialize ProfileRepository cache', e);
      _cacheInitialized = true; // Don't retry initialization
    }
  }

  @override
  Future<List<MachineProfile>> getAllProfiles() async {
    await _ensureCacheInitialized();
    final profiles = _profilesCache.values.toList();
    profiles.sort((a, b) => a.name.compareTo(b.name));

    return profiles;
  }

  @override
  Future<MachineProfile?> getActiveProfile() async {
    await _ensureCacheInitialized();

    return activeProfile;
  }

  /// Runs [write] after every write queued before it.
  ///
  /// A write reads the cache only once it runs, so it builds on the writes
  /// before it and none is lost to an overlapping one.
  Future<T> _serialised<T>(Future<T> Function() write) {
    final result = _writes.then((_) async {
      await _ensureCacheInitialized();

      return write();
    });
    _writes = result.then<void>((_) {}, onError: (Object _) {});

    return result;
  }

  @override
  Future<void> setActiveProfile(String profileId) => _serialised(() async {
    if (!_profilesCache.containsKey(profileId)) {
      throw Exception('Profile not found: $profileId');
    }

    await _commit(_profilesCache, profileId);
    _emitActiveProfileUpdate();
  });

  @override
  Future<MachineProfile> createProfile({
    required String name,
    required String controllerAddress,
  }) => _serialised(() async {
    final profileId = _uuid.v4();
    final profile = MachineProfile(
      id: profileId,
      name: name,
      controllerAddress: controllerAddress,
    );

    final next = {..._profilesCache, profileId: profile};

    // The first profile becomes active.
    await _commit(next, next.length == 1 ? profileId : _activeProfileId);
    _emitProfilesUpdate();
    if (_activeProfileId == profileId) {
      _emitActiveProfileUpdate();
    }

    return profile;
  });

  @override
  Future<MachineProfile> updateProfile(
    String profileId,
    MachineProfile Function(MachineProfile profile) change,
  ) => _serialised(() async {
    final current = _profilesCache[profileId];
    if (current == null) {
      throw Exception('Profile not found: $profileId');
    }
    final profile = change(current);

    await _commit({..._profilesCache, profileId: profile}, _activeProfileId);
    _emitProfilesUpdate();

    // Emit active profile update if this is the active profile
    if (_activeProfileId == profileId) {
      _emitActiveProfileUpdate();
    }

    return profile;
  });

  @override
  Future<MachineProfile> copyProfile({
    required String sourceProfileId,
    required String newName,
  }) => _serialised(() async {
    final sourceProfile = _profilesCache[sourceProfileId];
    if (sourceProfile == null) {
      throw Exception('Source profile not found: $sourceProfileId');
    }

    final newProfileId = _uuid.v4();
    final copiedProfile = sourceProfile.copyWith(
      id: newProfileId,
      name: newName,
    );

    await _commit({
      ..._profilesCache,
      newProfileId: copiedProfile,
    }, _activeProfileId);
    _emitProfilesUpdate();

    return copiedProfile;
  });

  @override
  Future<void> deleteProfile(String profileId) => _serialised(() async {
    final profile = _profilesCache[profileId];
    if (profile == null) {
      throw Exception('Profile not found: $profileId');
    }

    final next = {..._profilesCache}..remove(profileId);

    // Deleting the active profile activates the first remaining one.
    await _commit(
      next,
      _activeProfileId == profileId ? next.keys.firstOrNull : _activeProfileId,
    );
    _emitProfilesUpdate();
    _emitActiveProfileUpdate();
  });

  @override
  Future<bool> hasProfiles() async {
    await _ensureCacheInitialized();

    return _profilesCache.isNotEmpty;
  }

  @override
  Future<ProfileDocument> exportProfile(String profileId) async {
    await _ensureCacheInitialized();

    final profile = _profilesCache[profileId];
    if (profile == null) {
      throw Exception('Profile not found: $profileId');
    }

    return MachineProfileMapper.toDocument(profile);
  }

  @override
  Future<MachineProfile> importProfile(ProfileDocument document) =>
      _serialised(() async {
        // Generate new ID to avoid conflicts
        final newProfileId = _uuid.v4();
        final importedProfile = MachineProfileMapper.fromDocument(
          document,
        ).copyWith(id: newProfileId);

        await _commit({
          ..._profilesCache,
          newProfileId: importedProfile,
        }, _activeProfileId);
        _emitProfilesUpdate();

        return importedProfile;
      });

  /// Emit profiles list update to stream
  void _emitProfilesUpdate() {
    final profiles = _profilesCache.values.toList();
    profiles.sort((a, b) => a.name.compareTo(b.name));
    _profilesController.add(profiles);
  }

  /// Emit active profile update to stream
  void _emitActiveProfileUpdate() {
    _activeProfileController.add(activeProfile);
  }

  /// Load settings from JSON file
  Future<Map<String, dynamic>> _loadSettings() async {
    try {
      final contents = await _store.read();
      if (contents == null) return {};

      return json.decode(contents) as Map<String, dynamic>;
    } on Exception catch (e) {
      _log.severe('Failed to load settings', e);

      return {};
    }
  }

  /// Writes [profiles] and [activeProfileId] to storage, then holds them.
  ///
  /// The cache changes only after the write succeeds, so a refused write
  /// leaves the profiles as they were (§spec:derived-state).
  Future<void> _commit(
    Map<String, MachineProfile> profiles,
    String? activeProfileId,
  ) async {
    await _persistSettings(profiles, activeProfileId);
    _profilesCache = profiles;
    _activeProfileId = activeProfileId;
  }

  /// Persist [profiles] and [activeProfileId] to storage
  Future<void> _persistSettings(
    Map<String, MachineProfile> profiles,
    String? activeProfileId,
  ) async {
    try {
      final profilesJson = <String, dynamic>{};

      for (final entry in profiles.entries) {
        profilesJson[entry.key] = MachineProfileMapper.toJson(entry.value);
      }

      final settings = {
        'activeProfileId': activeProfileId ?? '',
        'profiles': profilesJson,
      };

      await _store.write(json.encode(settings));
    } on Exception catch (e, stackTrace) {
      _log.severe('Failed to persist settings', e);
      Error.throwWithStackTrace(
        Exception('Failed to save settings: $e'),
        stackTrace,
      );
    }
  }

  /// Clean up resources
  Future<void> dispose() async {
    await _profilesController.close();
    await _activeProfileController.close();
  }
}
