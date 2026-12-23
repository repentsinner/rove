import 'dart:convert';

import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _log = Logger('SharedPreferencesJobSessionRepository');

/// SharedPreferences-backed implementation of [JobSessionRepository].
///
/// Stores a single active session as a JSON string under a fixed key.
class SharedPreferencesJobSessionRepository implements JobSessionRepository {
  static const _key = 'rove.activeJobSession';

  @override
  Future<JobSession?> load() async {
    final prefs = await SharedPreferences.getInstance();
    final json = prefs.getString(_key);
    if (json == null) return null;

    try {
      final map = jsonDecode(json) as Map<String, dynamic>;
      return JobSession.fromJson(map);
    } on Object catch (e, s) {
      _log.warning('Failed to deserialize persisted job session', e, s);
      // Corrupt data — clear it so it doesn't block future saves.
      await prefs.remove(_key);
      return null;
    }
  }

  @override
  Future<void> save(JobSession session) async {
    final prefs = await SharedPreferences.getInstance();
    final json = jsonEncode(session.toJson());
    await prefs.setString(_key, json);
  }

  @override
  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }
}
