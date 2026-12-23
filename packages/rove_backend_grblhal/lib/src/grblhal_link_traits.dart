import 'package:cnc_machine_domain/backend_seam.dart';
import 'grbl_message_plane.dart';

/// grblHAL's link: one text channel that it scans for real-time
/// characters, with `$J=` lines for jogs.
final class GrblLinkTraits implements BackendLinkTraits {
  const GrblLinkTraits();

  /// A line holding a real-time character would act on that character
  /// instead of carrying it, so the line is refused before it is sent.
  @override
  bool canCarryText(String text) =>
      !GrblMessagePlane.carriesRealtimeCharacter(text);

  @override
  bool commandsJog(String line) => GrblMessagePlane.isJogLine(line);

  /// grblHAL answers `$H` when the cycle ends, and writes the homed flag
  /// only in a later report.
  @override
  bool get homedTrailsHomeAnswer => true;
}
