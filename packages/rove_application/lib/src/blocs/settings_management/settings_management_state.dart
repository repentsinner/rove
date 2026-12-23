import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';
import 'package:rove_domain/rove_domain.dart'
    show SettingMetadata, SettingGroup;

/// States for the SettingsManagementBloc
@immutable
sealed class SettingsManagementState extends Equatable {
  const SettingsManagementState();

  @override
  List<Object?> get props => [];
}

/// Initial state - nothing loaded yet
final class SettingsManagementInitial extends SettingsManagementState {
  const SettingsManagementInitial();
}

/// Settings system is initialized and ready
final class SettingsManagementLoaded extends SettingsManagementState {
  final Map<int, SettingMetadata> _metadata;
  final Map<int, SettingGroup> _groups;
  final bool metadataLoaded;
  final bool groupsLoaded;

  SettingsManagementLoaded({
    required Map<int, SettingMetadata> metadata,
    required Map<int, SettingGroup> groups,
    required this.metadataLoaded,
    required this.groupsLoaded,
  }) : _metadata = Map.unmodifiable(metadata),
       _groups = Map.unmodifiable(groups);

  @override
  List<Object?> get props => [_metadata, _groups, metadataLoaded, groupsLoaded];

  SettingsManagementLoaded copyWith({
    Map<int, SettingMetadata>? metadata,
    Map<int, SettingGroup>? groups,
    bool? metadataLoaded,
    bool? groupsLoaded,
  }) {
    return SettingsManagementLoaded(
      metadata: metadata ?? _metadata,
      groups: groups ?? _groups,
      metadataLoaded: metadataLoaded ?? this.metadataLoaded,
      groupsLoaded: groupsLoaded ?? this.groupsLoaded,
    );
  }

  /// Get metadata for a specific setting
  SettingMetadata? getMetadata(int settingId) => _metadata[settingId];

  /// Get group information for a specific group ID
  SettingGroup? getGroup(int groupId) => _groups[groupId];

  /// Get all top-level groups (parent ID = 0)
  List<SettingGroup> getTopLevelGroups() {
    return _groups.values.where((group) => group.parentId == 0).toList()
      ..sort((a, b) => a.id.compareTo(b.id));
  }

  /// Get child groups for a specific parent group ID
  List<SettingGroup> getChildGroups(int parentId) {
    return _groups.values.where((group) => group.parentId == parentId).toList()
      ..sort((a, b) => a.id.compareTo(b.id));
  }

  /// Every group, id-ordered. Flat — the `$EG` parent/child links are not
  /// a strict tree (grblHAL's root group is its own parent, id 0,
  /// parentId 0), so consumers that need full coverage iterate this
  /// rather than recursing [getChildGroups].
  List<SettingGroup> allGroups() {
    return _groups.values.toList()..sort((a, b) => a.id.compareTo(b.id));
  }

  /// Metadata of every setting in [groupId], id-ordered.
  List<SettingMetadata> metadataForGroup(int groupId) {
    return _metadata.values.where((meta) => meta.groupId == groupId).toList()
      ..sort((a, b) => a.settingId.compareTo(b.settingId));
  }

  /// Check if both metadata and groups are loaded
  bool get isFullyLoaded => metadataLoaded && groupsLoaded;

  /// Get total number of settings with metadata
  int get metadataCount => _metadata.length;

  /// Get total number of groups
  int get groupsCount => _groups.length;

  @override
  String toString() {
    return 'SettingsManagementLoaded(metadata: ${_metadata.length}, groups: ${_groups.length}, metadataLoaded: $metadataLoaded, groupsLoaded: $groupsLoaded)';
  }
}

/// Error state when settings management fails
final class SettingsManagementError extends SettingsManagementState {
  /// The settings are unavailable: none have loaded, and the last attempt
  /// failed. Why is an event the journal holds (§spec:derived-state).
  const SettingsManagementError();
}
