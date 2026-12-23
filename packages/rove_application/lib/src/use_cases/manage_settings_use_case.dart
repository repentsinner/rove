import 'package:rove_domain/rove_domain.dart';

/// Use case for managing controller settings metadata
class ManageSettingsUseCase {
  final SettingsRepository _settingsRepository;

  const ManageSettingsUseCase(this._settingsRepository);

  /// Request all settings metadata from the controller
  Future<Result<void, String>> requestAllMetadata() async {
    final metadataResult = await _settingsRepository.requestMetadata();
    if (metadataResult.isFailure) {
      return metadataResult;
    }

    final groupsResult = await _settingsRepository.requestGroups();

    return groupsResult;
  }

  /// Request only settings metadata
  Future<Result<void, String>> requestMetadata() {
    return _settingsRepository.requestMetadata();
  }

  /// Request only settings groups
  Future<Result<void, String>> requestGroups() {
    return _settingsRepository.requestGroups();
  }

  /// Get metadata for a specific setting
  SettingMetadata? getSettingMetadata(int settingId) {
    return _settingsRepository.metadata[settingId];
  }

  /// Get group information for a specific group
  SettingGroup? getSettingGroup(int groupId) {
    return _settingsRepository.groups[groupId];
  }

  /// Get all top-level groups (parent ID = 0)
  List<SettingGroup> getTopLevelGroups() {
    return _settingsRepository.groups.values
        .where((group) => group.parentId == 0)
        .toList()
      ..sort((a, b) => a.id.compareTo(b.id));
  }

  /// Get child groups for a specific parent group ID
  List<SettingGroup> getChildGroups(int parentId) {
    return _settingsRepository.groups.values
        .where((group) => group.parentId == parentId)
        .toList()
      ..sort((a, b) => a.id.compareTo(b.id));
  }

  /// Get all settings metadata for a specific group
  List<SettingMetadata> getMetadataForGroup(int groupId) {
    return _settingsRepository.metadata.values
        .where((meta) => meta.groupId == groupId)
        .toList()
      ..sort((a, b) => a.settingId.compareTo(b.settingId));
  }

  /// Check if both metadata and groups are loaded
  bool get isFullyLoaded =>
      _settingsRepository.isMetadataLoaded &&
      _settingsRepository.isGroupsLoaded;

  /// Check if metadata is loaded
  bool get isMetadataLoaded => _settingsRepository.isMetadataLoaded;

  /// Check if groups are loaded
  bool get isGroupsLoaded => _settingsRepository.isGroupsLoaded;

  /// Get total number of settings with metadata
  int get metadataCount => _settingsRepository.metadata.length;

  /// Get total number of groups
  int get groupsCount => _settingsRepository.groups.length;

  /// Get current error message
  String? get errorMessage => _settingsRepository.errorMessage;

  /// Get all metadata
  Map<int, SettingMetadata> get metadata => _settingsRepository.metadata;

  /// Get all groups
  Map<int, SettingGroup> get groups => _settingsRepository.groups;

  /// Stream of metadata changes
  Stream<Map<int, SettingMetadata>> get metadataStream =>
      _settingsRepository.metadataStream;

  /// Stream of groups changes
  Stream<Map<int, SettingGroup>> get groupsStream =>
      _settingsRepository.groupsStream;
}
