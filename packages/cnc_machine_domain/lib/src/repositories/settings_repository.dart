import '../common/result.dart';
import '../entities/setting_metadata.dart';

/// Repository interface for managing machine settings metadata.
///
/// The tables are the controller's on one link: they read as empty and
/// not loaded on the next link and while the link is closed
/// (§spec:derived-state). The answer to a table's query delimits it: the
/// lines reported up to that answer replace the table whole, and its
/// stream delivers it then. A listener that holds what a stream delivered
/// keys it by the link itself.
abstract class SettingsRepository {
  /// Request settings metadata from the controller.
  Future<Result<void, String>> requestMetadata();

  /// Request settings groups from the controller.
  Future<Result<void, String>> requestGroups();

  /// Get current settings metadata.
  Map<int, SettingMetadata> get metadata;

  /// Get current settings groups.
  Map<int, SettingGroup> get groups;

  /// Stream of metadata updates.
  Stream<Map<int, SettingMetadata>> get metadataStream;

  /// Stream of groups updates.
  Stream<Map<int, SettingGroup>> get groupsStream;

  /// Check if metadata is loaded.
  bool get isMetadataLoaded;

  /// Check if groups are loaded.
  bool get isGroupsLoaded;

  /// Get any error message.
  String? get errorMessage;
}
