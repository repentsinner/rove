import 'dart:async';

import 'package:rove_domain/rove_domain.dart';

/// A profile repository that holds its profiles in memory, with the
/// persistent repository's rules: the first profile created becomes
/// active, and deleting the active profile activates the first remaining
/// one, or none.
class InMemoryProfileRepository implements ProfileRepository {
  final Map<String, MachineProfile> _profiles = {};
  String? _activeProfileId;
  int _nextId = 0;

  final StreamController<List<MachineProfile>> _profilesController =
      StreamController<List<MachineProfile>>.broadcast();
  final StreamController<MachineProfile?> _activeProfileController =
      StreamController<MachineProfile?>.broadcast();

  /// Whether every write throws before it changes anything, as a write
  /// the store refuses does.
  bool failWrites = false;

  /// How many profile updates were asked for, refused ones included.
  int updates = 0;

  @override
  MachineProfile? get activeProfile => _profiles[_activeProfileId];

  @override
  List<MachineProfile> get profiles => _profiles.values.toList();

  void _refuseWhenFailing() {
    if (failWrites) throw Exception('Profile store refused the write');
  }

  @override
  Stream<List<MachineProfile>> get profilesStream => _profilesController.stream;

  @override
  Stream<MachineProfile?> get activeProfileStream =>
      _activeProfileController.stream;

  /// Stores [profile] as given, so a test chooses its destinations.
  ///
  /// The first profile stored becomes active, as with [createProfile].
  Future<MachineProfile> addProfile(MachineProfile profile) async {
    _refuseWhenFailing();
    _profiles[profile.id] = profile;
    _activeProfileId ??= profile.id;
    _emit();

    return profile;
  }

  @override
  Future<List<MachineProfile>> getAllProfiles() async =>
      _profiles.values.toList();

  @override
  Future<MachineProfile?> getActiveProfile() async => activeProfile;

  @override
  Future<void> setActiveProfile(String profileId) async {
    _refuseWhenFailing();
    if (!_profiles.containsKey(profileId)) {
      throw Exception('Profile not found: $profileId');
    }
    _activeProfileId = profileId;
    _emit();
  }

  @override
  Future<MachineProfile> createProfile({
    required String name,
    required String controllerAddress,
  }) => addProfile(
    MachineProfile(
      id: 'profile-${_nextId++}',
      name: name,
      controllerAddress: controllerAddress,
    ),
  );

  @override
  Future<MachineProfile> updateProfile(
    String profileId,
    MachineProfile Function(MachineProfile profile) change,
  ) async {
    updates++;
    _refuseWhenFailing();
    final current = _profiles[profileId];
    if (current == null) throw Exception('Profile not found: $profileId');
    final profile = change(current);
    _profiles[profileId] = profile;
    _emit();

    return profile;
  }

  @override
  Future<MachineProfile> copyProfile({
    required String sourceProfileId,
    required String newName,
  }) async {
    _refuseWhenFailing();
    final source = _profiles[sourceProfileId];
    if (source == null) {
      throw Exception('Profile not found: $sourceProfileId');
    }
    final copy = source.copyWith(id: 'profile-${_nextId++}', name: newName);
    _profiles[copy.id] = copy;
    _emit();

    return copy;
  }

  @override
  Future<void> deleteProfile(String profileId) async {
    _refuseWhenFailing();
    if (_profiles.remove(profileId) == null) {
      throw Exception('Profile not found: $profileId');
    }
    if (_activeProfileId == profileId) {
      _activeProfileId = _profiles.keys.firstOrNull;
    }
    _emit();
  }

  @override
  Future<bool> hasProfiles() async => _profiles.isNotEmpty;

  @override
  Future<ProfileDocument> exportProfile(String profileId) async =>
      const ProfileDocument('{}');

  @override
  Future<MachineProfile> importProfile(ProfileDocument document) =>
      throw UnimplementedError('Not used by these tests');

  void _emit() {
    _profilesController.add(_profiles.values.toList());
    _activeProfileController.add(activeProfile);
  }

  Future<void> dispose() async {
    await _profilesController.close();
    await _activeProfileController.close();
  }
}
