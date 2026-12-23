import 'package:cnc_machine_domain/backend_seam.dart';

/// LinuxCNC's link: JSON frames to the bridge, which run console lines
/// through the interpreter as MDI.
final class LinuxCncLinkTraits implements BackendLinkTraits {
  const LinuxCncLinkTraits();

  /// A line travels inside a JSON frame, which carries any text.
  @override
  bool canCarryText(String text) => true;

  /// MDI has no jog line.
  @override
  bool commandsJog(String line) => false;

  /// The bridge answers a home command after the snapshot that shows the
  /// outcome, so an unhomed report after its answer is the outcome.
  @override
  bool get homedTrailsHomeAnswer => false;
}
