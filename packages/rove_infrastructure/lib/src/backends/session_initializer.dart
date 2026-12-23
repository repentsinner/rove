import 'package:cnc_machine_domain/cnc_machine_domain.dart';

import 'link_session_holder.dart';

/// Starts the initialization of the connected link's session for
/// [backend] (§spec:backend-seam).
///
/// The application holds one initializer per backend for the life of the
/// app and selects by the backend of the connection. The sequence itself
/// belongs to the link, so this asks the session for it at each start.
class SessionInitializer implements ControllerInitializer {
  const SessionInitializer(this.backend, this._sessions);

  @override
  final ControllerBackend backend;

  final LinkSessionHolder _sessions;

  /// With no session of [backend] connected there is no controller to
  /// initialize, and the initialization stays incomplete.
  @override
  ControllerInitialization start({
    required MachineStatus initialStatus,
    required void Function() onProgress,
  }) {
    final session = _sessions.connected;
    if (session == null || session.backend != backend) {
      return const _NoLinkInitialization();
    }

    return session.initializer.start(
      initialStatus: initialStatus,
      onProgress: onProgress,
    );
  }
}

class _NoLinkInitialization implements ControllerInitialization {
  const _NoLinkInitialization();

  @override
  bool get isComplete => false;

  @override
  bool get isCommandGated => false;

  @override
  void dispose() {}
}
