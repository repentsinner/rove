import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';

/// Use case for managing machine profiles
///
/// Orchestrates profile business logic while keeping the use case stateless.
/// All state management is handled by the ProfileRepository.
final _log = Logger('ProfileManagementUseCase');

class ProfileManagementUseCase {
  final ProfileRepository _profileRepository;

  ProfileManagementUseCase(this._profileRepository);

  /// Load all profiles and determine active profile
  Future<ProfileManagementResult> loadProfiles() async {
    try {
      final profiles = await _profileRepository.getAllProfiles();
      final activeProfile = await _profileRepository.getActiveProfile();

      if (profiles.isEmpty) {
        return const ProfileManagementEmptyResult();
      }

      return ProfileManagementSuccessResult(
        profiles: profiles,
        activeProfile: activeProfile,
      );
    } on Exception catch (e) {
      _log.severe('Failed to load profiles', e);

      return ProfileManagementErrorResult(
        'Failed to load machine profiles: $e',
      );
    }
  }

  /// Create a new profile
  Future<ProfileManagementResult> createProfile({
    required String name,
    required String controllerAddress,
  }) async {
    try {
      // Validate input
      final trimmedName = name.trim();
      final trimmedControllerAddress = controllerAddress.trim();

      if (trimmedName.isEmpty) {
        return const ProfileManagementErrorResult(
          'Profile name cannot be empty',
        );
      }
      if (trimmedControllerAddress.isEmpty) {
        return const ProfileManagementErrorResult(
          'Controller address cannot be empty',
        );
      }

      // Check for duplicate names
      final existingProfiles = await _profileRepository.getAllProfiles();
      if (existingProfiles.any((profile) => profile.name == trimmedName)) {
        return const ProfileManagementErrorResult(
          'Profile name already exists',
        );
      }

      final newProfile = await _profileRepository.createProfile(
        name: trimmedName,
        controllerAddress: trimmedControllerAddress,
      );

      final activeProfile = await _profileRepository.getActiveProfile();
      final allProfiles = [...existingProfiles, newProfile];

      return ProfileManagementSuccessResult(
        profiles: allProfiles,
        activeProfile: activeProfile,
        operationMessage: 'Profile "${newProfile.name}" created successfully',
      );
    } on Exception catch (e) {
      _log.severe('Failed to create profile', e);

      return ProfileManagementErrorResult('Failed to create profile: $e');
    }
  }

  /// Update the profile [profileId] with [change].
  ///
  /// The repository applies [change] and the checks below to the profile
  /// as it holds it when the write runs, so an edit keeps fields written
  /// since the caller read the profile (§spec:derived-state).
  Future<ProfileManagementResult> updateProfile(
    String profileId,
    MachineProfile Function(MachineProfile profile) change,
  ) async {
    try {
      final updatedProfile = await _profileRepository.updateProfile(
        profileId,
        (current) => _checked(change(current)),
      );

      return ProfileManagementSuccessResult(
        profiles: _profileRepository.profiles,
        activeProfile: _profileRepository.activeProfile,
        operationMessage:
            'Profile "${updatedProfile.name}" updated successfully',
      );
    } on _InvalidProfileEdit catch (e) {
      return ProfileManagementErrorResult(e.message);
    } on Exception catch (e) {
      _log.severe('Failed to update profile', e);

      return ProfileManagementErrorResult('Failed to update profile: $e');
    }
  }

  /// [profile] with its name and address trimmed, or an
  /// [_InvalidProfileEdit] when either is empty or the name is taken.
  MachineProfile _checked(MachineProfile profile) {
    final trimmedName = profile.name.trim();
    final trimmedControllerAddress = profile.controllerAddress.trim();

    if (trimmedName.isEmpty) {
      throw const _InvalidProfileEdit('Profile name cannot be empty');
    }
    if (trimmedControllerAddress.isEmpty) {
      throw const _InvalidProfileEdit('Controller address cannot be empty');
    }
    if (_profileRepository.profiles.any(
      (p) => p.name == trimmedName && p.id != profile.id,
    )) {
      throw const _InvalidProfileEdit('Profile name already exists');
    }

    return profile.copyWith(
      name: trimmedName,
      controllerAddress: trimmedControllerAddress,
    );
  }

  /// Switch to a different profile
  Future<ProfileManagementResult> switchProfile(String profileId) async {
    try {
      await _profileRepository.setActiveProfile(profileId);

      final profiles = await _profileRepository.getAllProfiles();
      final activeProfile = await _profileRepository.getActiveProfile();

      return ProfileManagementSuccessResult(
        profiles: profiles,
        activeProfile: activeProfile,
        operationMessage: 'Switched to profile "${activeProfile?.name}"',
      );
    } on Exception catch (e) {
      _log.severe('Failed to switch profile', e);

      return ProfileManagementErrorResult('Failed to switch profile: $e');
    }
  }

  /// Copy a profile with a new name
  Future<ProfileManagementResult> copyProfile({
    required String sourceProfileId,
    required String newName,
  }) async {
    try {
      // Validate input
      final trimmedNewName = newName.trim();
      if (trimmedNewName.isEmpty) {
        return const ProfileManagementErrorResult(
          'Profile name cannot be empty',
        );
      }

      // Check for duplicate names
      final existingProfiles = await _profileRepository.getAllProfiles();
      if (existingProfiles.any((profile) => profile.name == trimmedNewName)) {
        return const ProfileManagementErrorResult(
          'Profile name already exists',
        );
      }

      final copiedProfile = await _profileRepository.copyProfile(
        sourceProfileId: sourceProfileId,
        newName: trimmedNewName,
      );

      final activeProfile = await _profileRepository.getActiveProfile();
      final allProfiles = [...existingProfiles, copiedProfile];

      return ProfileManagementSuccessResult(
        profiles: allProfiles,
        activeProfile: activeProfile,
        operationMessage: 'Profile copied as "${copiedProfile.name}"',
      );
    } on Exception catch (e) {
      _log.severe('Failed to copy profile', e);

      return ProfileManagementErrorResult('Failed to copy profile: $e');
    }
  }

  /// Delete a profile
  Future<ProfileManagementResult> deleteProfile(String profileId) async {
    try {
      final allProfiles = await _profileRepository.getAllProfiles();
      final profileToDelete = allProfiles.firstWhere(
        (p) => p.id == profileId,
        orElse: () => throw Exception('Profile not found'),
      );

      // Don't allow deleting the last profile
      if (allProfiles.length == 1) {
        return const ProfileManagementErrorResult(
          'Cannot delete the last profile',
        );
      }

      await _profileRepository.deleteProfile(profileId);

      final activeProfile = await _profileRepository.getActiveProfile();
      final remainingProfiles = allProfiles
          .where((p) => p.id != profileId)
          .toList();

      if (remainingProfiles.isEmpty) {
        return const ProfileManagementEmptyResult();
      }

      return ProfileManagementSuccessResult(
        profiles: remainingProfiles,
        activeProfile: activeProfile,
        operationMessage:
            'Profile "${profileToDelete.name}" deleted successfully',
      );
    } on Exception catch (e) {
      _log.severe('Failed to delete profile', e);

      return ProfileManagementErrorResult('Failed to delete profile: $e');
    }
  }

  /// Export a profile to JSON format
  Future<ProfileExportResult> exportProfile(String profileId) async {
    try {
      final document = await _profileRepository.exportProfile(profileId);
      final profiles = await _profileRepository.getAllProfiles();
      final profile = profiles.firstWhere(
        (p) => p.id == profileId,
        orElse: () => throw Exception('Profile not found'),
      );

      return ProfileExportSuccess(
        document: document,
        filename:
            '${profile.name.replaceAll(RegExp(r'[^\w\s-]'), '_')}_profile.json',
      );
    } on Exception catch (e) {
      _log.severe('Failed to export profile', e);

      return ProfileExportError('Failed to export profile: $e');
    }
  }

  /// Import a profile from JSON format
  Future<ProfileManagementResult> importProfile(
    ProfileDocument document,
  ) async {
    try {
      final importedProfile = await _profileRepository.importProfile(document);

      final updatedProfiles = await _profileRepository.getAllProfiles();
      final activeProfile = await _profileRepository.getActiveProfile();

      return ProfileManagementSuccessResult(
        profiles: updatedProfiles,
        activeProfile: activeProfile,
        operationMessage:
            'Profile "${importedProfile.name}" imported successfully',
      );
    } on InvalidProfileDocument catch (e) {
      _log.warning('Imported profile file is not readable', e);

      return ProfileManagementErrorResult(e.message);
    } on Exception catch (e) {
      _log.severe('Failed to import profile', e);

      return ProfileManagementErrorResult('Failed to import profile: $e');
    }
  }

  /// The profiles as the repository holds them.
  List<MachineProfile> get profiles => _profileRepository.profiles;

  /// The active profile as the repository holds it.
  MachineProfile? get activeProfile => _profileRepository.activeProfile;

  /// Get reactive streams for profile updates
  Stream<List<MachineProfile>> get profilesStream =>
      _profileRepository.profilesStream;
  Stream<MachineProfile?> get activeProfileStream =>
      _profileRepository.activeProfileStream;
}

/// An edit the checks refuse, with the message the operator sees.
final class _InvalidProfileEdit implements Exception {
  final String message;

  const _InvalidProfileEdit(this.message);
}

/// Result of a profile management operation.
sealed class ProfileManagementResult {
  const ProfileManagementResult();
}

/// Operation succeeded with profile data.
final class ProfileManagementSuccessResult extends ProfileManagementResult {
  final List<MachineProfile> profiles;
  final MachineProfile? activeProfile;
  final String? operationMessage;

  const ProfileManagementSuccessResult({
    required this.profiles,
    this.activeProfile,
    this.operationMessage,
  });
}

/// No profiles exist.
final class ProfileManagementEmptyResult extends ProfileManagementResult {
  const ProfileManagementEmptyResult();
}

/// Operation failed.
final class ProfileManagementErrorResult extends ProfileManagementResult {
  final String message;

  const ProfileManagementErrorResult(this.message);
}

/// Result of a profile export operation.
sealed class ProfileExportResult {
  const ProfileExportResult();
}

/// Export succeeded with data ready for download.
final class ProfileExportSuccess extends ProfileExportResult {
  final ProfileDocument document;
  final String filename;

  const ProfileExportSuccess({required this.document, required this.filename});
}

/// Export failed.
final class ProfileExportError extends ProfileExportResult {
  final String message;

  const ProfileExportError(this.message);
}
