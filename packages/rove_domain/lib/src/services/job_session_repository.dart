import '../value_objects/job_session.dart';

/// Persistence interface for a single active job session.
///
/// Stores the most recent session snapshot — not a history table.
/// Used by the reconnect-validation service to detect interrupted jobs
/// and offer resume on reconnect.
abstract class JobSessionRepository {
  /// Load the persisted session, or null if none exists.
  Future<JobSession?> load();

  /// Persist a session snapshot (overwrites any existing session).
  Future<void> save(JobSession session);

  /// Clear the persisted session (on completion, explicit stop, or discard).
  Future<void> clear();
}
