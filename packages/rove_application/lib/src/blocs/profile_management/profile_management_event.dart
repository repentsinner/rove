import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:meta/meta.dart';
import 'package:rove_domain/rove_domain.dart';

/// Events for ProfileManagementBloc
@immutable
sealed class ProfileManagementEvent extends Equatable {
  const ProfileManagementEvent();

  @override
  List<Object?> get props => [];
}

/// An operation that writes profiles or reports an operation's status.
///
/// The bloc handles mutations one at a time, in the order they arrive, so
/// no two operations interleave their status and each builds on the one
/// before.
sealed class ProfileManagementMutation extends ProfileManagementEvent {
  const ProfileManagementMutation();
}

/// Load profiles from repository
final class ProfileManagementLoadRequested extends ProfileManagementEvent {
  const ProfileManagementLoadRequested();
}

/// The profile repository emitted. The bloc adds this itself, and the
/// state takes what the repository holds (§spec:derived-state).
final class ProfileManagementRepositoryChanged extends ProfileManagementEvent {
  const ProfileManagementRepositoryChanged();
}

/// Create a new profile
final class ProfileManagementCreateRequested extends ProfileManagementMutation {
  final String name;
  final String controllerAddress;

  const ProfileManagementCreateRequested({
    required this.name,
    required this.controllerAddress,
  });

  @override
  List<Object> get props => [name, controllerAddress];
}

/// Update an existing profile with [change].
///
/// The bloc applies [change] to the profile as the repository holds it
/// when the event is handled, so an edit keeps every field it does not
/// touch, including one written since the caller last read the profile
/// (§spec:derived-state).
final class ProfileManagementUpdateRequested extends ProfileManagementMutation {
  final String profileId;
  final MachineProfile Function(MachineProfile profile) change;

  const ProfileManagementUpdateRequested({
    required this.profileId,
    required this.change,
  });

  /// [change] is a closure, which has no useful equality, so the event
  /// compares by the profile it edits.
  @override
  List<Object> get props => [profileId];
}

/// Switch to a different profile
final class ProfileManagementSwitchRequested extends ProfileManagementMutation {
  final String profileId;

  const ProfileManagementSwitchRequested(this.profileId);

  @override
  List<Object> get props => [profileId];
}

/// Copy a profile with a new name
final class ProfileManagementCopyRequested extends ProfileManagementMutation {
  final String sourceProfileId;
  final String newName;

  const ProfileManagementCopyRequested({
    required this.sourceProfileId,
    required this.newName,
  });

  @override
  List<Object> get props => [sourceProfileId, newName];
}

/// Delete a profile
final class ProfileManagementDeleteRequested extends ProfileManagementMutation {
  final String profileId;

  const ProfileManagementDeleteRequested(this.profileId);

  @override
  List<Object> get props => [profileId];
}

/// Export a profile to file
final class ProfileManagementExportRequested extends ProfileManagementMutation {
  final String profileId;

  const ProfileManagementExportRequested(this.profileId);

  @override
  List<Object> get props => [profileId];
}

/// Import a profile from file data
final class ProfileManagementImportRequested extends ProfileManagementMutation {
  final ProfileDocument document;

  const ProfileManagementImportRequested(this.document);

  @override
  List<Object> get props => [document];
}

// Destination Management Events

/// Create a new destination in a profile
final class DestinationCreateRequested extends ProfileManagementMutation {
  final String profileId;
  final String name;
  final Point position;

  const DestinationCreateRequested({
    required this.profileId,
    required this.name,
    required this.position,
  });

  @override
  List<Object> get props => [profileId, name, position];
}

/// Update an existing destination
final class DestinationUpdateRequested extends ProfileManagementMutation {
  final String profileId;
  final String destinationId;
  final String? name;
  final Point? position;
  final bool? enabled;

  // ignore: unnecessary-nullable
  const DestinationUpdateRequested({
    required this.profileId,
    required this.destinationId,
    this.name,
    this.position,
    this.enabled,
  });

  @override
  List<Object?> get props => [
    profileId,
    destinationId,
    name,
    position,
    enabled,
  ];
}

/// Delete a destination from a profile
final class DestinationDeleteRequested extends ProfileManagementMutation {
  final String profileId;
  final String destinationId;

  const DestinationDeleteRequested({
    required this.profileId,
    required this.destinationId,
  });

  @override
  List<Object> get props => [profileId, destinationId];
}

/// Reorder destinations in a profile
final class DestinationReorderRequested extends ProfileManagementMutation {
  final String profileId;
  final int oldIndex;
  final int newIndex;

  const DestinationReorderRequested({
    required this.profileId,
    required this.oldIndex,
    required this.newIndex,
  });

  @override
  List<Object> get props => [profileId, oldIndex, newIndex];
}

/// Enable or disable a well-known destination.
final class WellKnownDestinationToggleRequested
    extends ProfileManagementMutation {
  final String profileId;
  final WellKnownDestinationKind kind;
  final bool enabled;

  const WellKnownDestinationToggleRequested({
    required this.profileId,
    required this.kind,
    required this.enabled,
  });

  @override
  List<Object> get props => [profileId, kind, enabled];
}

/// Update a well-known destination's coordinates.
final class WellKnownDestinationCoordinatesUpdated
    extends ProfileManagementMutation {
  final String profileId;
  final WellKnownDestinationKind kind;
  final Point? coordinates;

  const WellKnownDestinationCoordinatesUpdated({
    required this.profileId,
    required this.kind,
    this.coordinates,
  });

  @override
  List<Object?> get props => [profileId, kind, coordinates];
}

/// Update a well-known destination's label.
final class WellKnownDestinationLabelUpdated extends ProfileManagementMutation {
  final String profileId;
  final WellKnownDestinationKind kind;
  final String label;

  const WellKnownDestinationLabelUpdated({
    required this.profileId,
    required this.kind,
    required this.label,
  });

  @override
  List<Object> get props => [profileId, kind, label];
}
