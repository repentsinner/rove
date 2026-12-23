import '../entities/connection_state.dart';
import '../entities/machine_status.dart';

/// Opens and closes the two stages of a link (§spec:backend-detection).
///
/// A probe owns a link from the moment its transport opens until a
/// backend identifies the peer, and that backend's session owns it from
/// then until it closes. The owner of the connection drives both stages
/// through this port and names no backend: a link that opens says which
/// backend holds it.
abstract interface class LinkSessions {
  /// Opens the link over the transport that has just connected.
  ///
  /// Prompts the peer to identify itself, reads until a backend
  /// identifies it, and has that backend's session complete its
  /// handshake. Each of the two steps has [timeout] to finish. A link
  /// that fails to open holds no session when this completes.
  Future<LinkOpening> open({required Duration timeout});

  /// Ends the open link's probe or session. The next link gets a session
  /// of its own, which reads nothing this one held. A call with no link
  /// open does nothing.
  void close();

  /// The identity the open link's controller reports of itself after its
  /// handshake, each time it reports one.
  Stream<String> get deviceInfo;
}

/// How an attempt to open a link ended.
sealed class LinkOpening {
  const LinkOpening();
}

/// A backend identified the peer and its session completed the
/// handshake.
final class LinkOpened extends LinkOpening {
  const LinkOpened({
    required this.backend,
    required this.machineStatus,
    required this.commandAccessVerified,
    this.deviceInfo,
  });

  /// The backend whose session holds the link.
  final ControllerBackend backend;

  /// The machine status the handshake observed.
  final MachineStatus machineStatus;

  /// Whether the handshake verified that the controller takes buffered
  /// commands. False when the machine stood in a state that refuses
  /// them, and the verification was skipped
  /// (§spec:connection-lifecycle).
  final bool commandAccessVerified;

  /// Device identity learned during the handshake, or null for a backend
  /// that reports it afterwards ([LinkSessions.deviceInfo]).
  final String? deviceInfo;
}

/// No session holds the link: no backend identified the peer, more than
/// one did, or the identified backend's handshake failed.
final class LinkOpenFailed extends LinkOpening {
  const LinkOpenFailed(this.reason);

  final ConnectionErrorReason reason;
}
