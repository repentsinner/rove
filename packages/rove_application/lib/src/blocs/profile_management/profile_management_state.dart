import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';
import 'package:rove_domain/rove_domain.dart';

/// States for ProfileManagementBloc
@immutable
sealed class ProfileManagementState extends Equatable {
  const ProfileManagementState();

  /// The active profile, or null in a state that carries no profiles.
  MachineProfile? get activeProfile => null;

  /// The profiles, empty in a state that carries none.
  List<MachineProfile> get profiles => const [];

  @override
  List<Object?> get props => [];
}

/// Initial state - loading profiles
final class ProfileManagementInitial extends ProfileManagementState {
  const ProfileManagementInitial();
}

/// Profiles are being loaded
final class ProfileManagementLoading extends ProfileManagementState {
  const ProfileManagementLoading();
}

/// No profiles exist - user needs to create one
final class ProfileManagementEmpty extends ProfileManagementState {
  const ProfileManagementEmpty();
}

/// Profiles loaded and ready
final class ProfileManagementLoaded extends ProfileManagementState {
  @override
  final List<MachineProfile> profiles;
  @override
  final MachineProfile? activeProfile;

  const ProfileManagementLoaded({
    required this.profiles,
    required this.activeProfile,
  });

  @override
  List<Object?> get props => [profiles, activeProfile];

  /// Copy with new data
  ProfileManagementLoaded copyWith({
    List<MachineProfile>? profiles,
    MachineProfile? activeProfile,
  }) {
    return ProfileManagementLoaded(
      profiles: profiles ?? this.profiles,
      activeProfile: activeProfile ?? this.activeProfile,
    );
  }
}

/// Profile operation in progress
final class ProfileManagementOperationInProgress
    extends ProfileManagementState {
  final String operation;
  @override
  final List<MachineProfile> profiles;
  @override
  final MachineProfile? activeProfile;

  const ProfileManagementOperationInProgress({
    required this.operation,
    required this.profiles,
    required this.activeProfile,
  });

  @override
  List<Object?> get props => [operation, profiles, activeProfile];
}
