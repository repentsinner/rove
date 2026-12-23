/// Tells whether the peer of a new link is one backend's controller
/// (§spec:backend-detection).
///
/// A probe gives every frame it reads to the fingerprint of each driver.
/// A fingerprint frames what it is given by its own protocol, and holds
/// whatever that framing carries from one frame to the next, so one
/// fingerprint serves one probe.
abstract interface class BackendFingerprint {
  /// Reads [frame] as it came off the transport. Returns the
  /// identification once a message framed from what this fingerprint has
  /// read identifies its backend, and null until then.
  BackendIdentification? read(String frame);
}

/// A fingerprint's finding that the peer is its backend's controller.
final class BackendIdentification {
  const BackendIdentification({required this.carried});

  /// The identifying message and everything the fingerprint read after
  /// it, as text the backend's framer frames again. The session that
  /// takes the link receives it first, so it sees the identifying message
  /// and loses nothing that followed it.
  final String carried;
}
