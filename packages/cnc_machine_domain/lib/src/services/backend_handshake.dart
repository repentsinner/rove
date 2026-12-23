import '../entities/connection_state.dart';
import '../entities/machine_status.dart';

/// Outcome of the handshake a backend's session completes on a link its
/// fingerprint identified (§spec:backend-detection).
sealed class BackendHandshakeResult {
  const BackendHandshakeResult();
}

final class BackendHandshakeConnected extends BackendHandshakeResult {
  const BackendHandshakeConnected(
    this.machineStatus, {
    required this.commandAccessVerified,
    this.deviceInfo,
  });

  final MachineStatus machineStatus;

  /// True when the handshake verified buffered-command access
  /// (grblHAL `$I` round-trip). False when the machine was in a
  /// command-blocked state and verification was skipped (§spec:connection-lifecycle).
  final bool commandAccessVerified;

  /// Device identity learned during the handshake, when the
  /// identifying message carries it (the LinuxCNC hello). Null for
  /// backends that report identity post-connect (grblHAL `[VER:]`).
  final String? deviceInfo;
}

final class BackendHandshakeFailed extends BackendHandshakeResult {
  const BackendHandshakeFailed(this.reason);

  final ConnectionErrorReason reason;
}
