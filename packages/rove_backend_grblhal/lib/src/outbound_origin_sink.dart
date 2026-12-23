import 'package:cnc_machine_domain/cnc_machine_domain.dart' show MessageOrigin;

/// Tags an outbound grblHAL line with its [MessageOrigin] at the send site,
/// for message-plane attribution (§spec:grblhal-message-routing).
///
/// Most outbound lines cross the command seam (CommunicationRepository), which
/// tags them as it sends. The connect-time handshake (§spec:connection-lifecycle)
/// sends its `$I` build-info probe outside that seam — directly over the
/// transport, before the connection is established — so it tags the line here.
/// Without the tag, the `[VER:]`/`[OPT:]`/`[NEWOPT:]` reply has no in-flight
/// command to attribute it to and falls through to the operator console.
///
/// The grblHAL origin router implements this; the handshake depends on
/// the abstraction, not the concrete router.
abstract interface class OutboundOriginSink {
  /// Record a queued line-command (one grblHAL acknowledges with `ok`/`error`)
  /// with its [origin] and the [bytes] it takes in the controller's receive
  /// buffer, in send order. [text] is the line, which the reply to it
  /// names as its answered line.
  void recordLine(MessageOrigin origin, {required int bytes, String? text});
}
