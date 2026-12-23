import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart' as lcnc;

/// Recognizes a LinuxCNC bridge on a new link (§spec:backend-detection).
///
/// The bridge speaks first: it sends its hello unprompted, one complete
/// ProtoJSON object in one frame (§spec:wire-protocol). A frame is a
/// message, so the fingerprint carries nothing from one frame to the
/// next.
final class LinuxCncFingerprint implements BackendFingerprint {
  const LinuxCncFingerprint();

  @override
  BackendIdentification? read(String frame) =>
      identifies(frame) ? BackendIdentification(carried: frame) : null;

  /// Whether [frame] is the bridge's hello.
  static bool identifies(String frame) =>
      lcnc.LinuxCncMessageParser.parse(frame.trim()) is lcnc.BridgeHello;
}
