import '../entities/machine_profile.dart';
import '../value_objects/profile_document.dart';

/// Repository interface for machine profile persistence and management
abstract class ProfileRepository {
  /// Load all profiles from storage
  Future<List<MachineProfile>> getAllProfiles();

  /// Get the currently active profile
  Future<MachineProfile?> getActiveProfile();

  /// The active profile as the repository holds it, or null when no
  /// profile is active or the profiles are not loaded yet.
  ///
  /// A component that derives values from the profile reads it here when
  /// it recomputes, and uses [activeProfileStream] only to learn when to
  /// recompute (§spec:derived-state).
  MachineProfile? get activeProfile;

  /// The profiles as the repository holds them, empty when none exist or
  /// they are not loaded yet.
  ///
  /// A component reads them here when it recomputes, and uses
  /// [profilesStream] only to learn when to recompute (§spec:derived-state).
  List<MachineProfile> get profiles;

  /// Set the active profile by ID
  Future<void> setActiveProfile(String profileId);

  /// Create a new profile
  Future<MachineProfile> createProfile({
    required String name,
    required String controllerAddress,
  });

  /// Applies [change] to the profile [profileId] and stores the result,
  /// which it returns.
  ///
  /// Writes run one at a time, and [change] receives the profile as the
  /// repository holds it when this write runs, so overlapping edits each
  /// keep the other's fields (§spec:derived-state). A [change] that throws
  /// leaves the profiles unchanged and the error reaches the caller.
  Future<MachineProfile> updateProfile(
    String profileId,
    MachineProfile Function(MachineProfile profile) change,
  );

  /// Copy a profile with a new name
  Future<MachineProfile> copyProfile({
    required String sourceProfileId,
    required String newName,
  });

  /// Delete a profile by ID
  Future<void> deleteProfile(String profileId);

  /// Check if profiles exist
  Future<bool> hasProfiles();

  /// Export profile to JSON
  Future<ProfileDocument> exportProfile(String profileId);

  /// Import profile from JSON
  /// Throws [InvalidProfileDocument] when [document] is not a readable
  /// profile.
  Future<MachineProfile> importProfile(ProfileDocument document);

  /// Stream of profile changes
  Stream<List<MachineProfile>> get profilesStream;

  /// Stream of active profile changes
  Stream<MachineProfile?> get activeProfileStream;
}
