import '../value_objects/app_preferences.dart';

/// Persistence interface for application preferences.
abstract class AppPreferencesRepository {
  /// Load saved preferences, returning defaults if none persisted.
  Future<AppPreferences> load();

  /// Persist preferences.
  Future<void> save(AppPreferences preferences);
}
