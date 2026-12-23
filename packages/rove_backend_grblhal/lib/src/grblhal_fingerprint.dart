import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart'
    show GrblStringMessage, GrblStringMessageType;

import 'grbl_line_framer.dart';

/// Recognizes a grblHAL controller on a new link
/// (§spec:backend-detection).
///
/// grblHAL identifies itself with its welcome banner, which it prints
/// only after a reset, or with a status report, which a controller that
/// is already running sends when asked. Both are lines, so the
/// fingerprint reassembles lines as grblHAL's framer does.
final class GrblHalFingerprint implements BackendFingerprint {
  final GrblLineFramer _framer = GrblLineFramer();

  /// grblHAL ends a line it sends with this, among others its framer
  /// reads.
  static const String _lineEnd = '\n';

  @override
  BackendIdentification? read(String frame) {
    final lines = _framer.take(frame);
    final identifying = lines.indexWhere(identifies);
    if (identifying == -1) return null;

    // The session's framer reads the identifying line and each line after
    // it again, and takes up the fragment this one holds.
    final carried = StringBuffer();
    for (final line in lines.skip(identifying)) {
      carried
        ..write(line)
        ..write(_lineEnd);
    }
    carried.write(_framer.pendingFragment);

    return BackendIdentification(carried: carried.toString());
  }

  /// Whether [line] is one only a grblHAL controller writes on a new
  /// link.
  static bool identifies(String line) =>
      switch (GrblStringMessage.classify(line)) {
        GrblStringMessageType.status || GrblStringMessageType.welcome => true,
        _ => false,
      };
}
