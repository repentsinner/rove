import '../entities/connection_state.dart';
import 'backend_command_translator.dart';
import 'backend_fingerprint.dart';
import 'backend_session.dart';

/// What the app knows of one controller backend before a link exists
/// (§spec:backend-seam).
///
/// Each backend package exports one driver, and the composition root
/// registers the drivers once. A driver holds no object whose state
/// belongs to a link: it says how its controller is prompted and
/// recognized, and builds a [BackendSession] for a link its backend
/// identified. Shared code reaches the backend through that session.
abstract interface class ControllerBackendDriver {
  /// The backend this driver serves.
  ControllerBackend get backend;

  /// What makes this backend's controller identify itself, or null for a
  /// controller that speaks first (§spec:backend-detection).
  ///
  /// The probe sends it as soon as the transport opens, to whichever
  /// controller is connected, so it shall be something the other
  /// backends ignore.
  BackendWireCommand? get identificationPrompt;

  /// Builds the fingerprint that reads one probe's frames for this
  /// backend's identifying message.
  BackendFingerprint fingerprint();

  /// How often, in milliseconds, this backend's status is asked for. The
  /// poller is built before any link opens, so the interval is known
  /// without one.
  int get statusPollingIntervalMs;

  /// Builds this backend's session for a link. Each call returns a
  /// session of its own, which holds nothing of an earlier one.
  BackendSession openSession();
}
