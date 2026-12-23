/// A transport fault applied to one inbound message
/// (§spec:seam-correctness-testing).
enum MessageFault {
  /// The message never arrives.
  drop,

  /// The message arrives twice.
  duplicate,

  /// The message arrives after the one that followed it.
  reorder,

  /// The message arrives cut short.
  truncate,
}

/// Damages the messages a controller sends, on their way to the message
/// plane.
///
/// The plane maps each inbound message to exactly one domain message, so
/// it can neither lose a message nor add one. Faults are injected on the
/// stream that feeds it instead: every message still crosses the plane,
/// in the damaged order and form.
class FaultyInbound {
  /// [deliver] receives each message that survives its fault. [faults]
  /// maps the 0-based position of a message, in the order the controller
  /// sent it, to the fault it suffers.
  FaultyInbound(this._deliver, {Map<int, MessageFault> faults = const {}})
    : _faults = faults;

  /// A truncated message keeps this fraction of its length.
  static const int _truncationDivisor = 2;

  final void Function(String message) _deliver;
  final Map<int, MessageFault> _faults;

  /// A reordered message, held until the next one has gone past it.
  String? _overtaken;
  int _position = 0;

  /// What a truncated [message] arrives as.
  static String truncated(String message) =>
      message.substring(0, message.length ~/ _truncationDivisor);

  /// The controller sends [message].
  void send(String message) {
    final fault = _faults[_position++];
    switch (fault) {
      case MessageFault.drop:
        break;
      case MessageFault.duplicate:
        _arrive(message);
        _arrive(message);
      case MessageFault.reorder:
        flush();
        _overtaken = message;
      case MessageFault.truncate:
        _arrive(truncated(message));
      case null:
        _arrive(message);
    }
  }

  /// Deliver a reordered message that nothing has overtaken: the
  /// controller has gone quiet, so it arrives late instead of never.
  void flush() {
    final overtaken = _overtaken;
    _overtaken = null;
    if (overtaken != null) _deliver(overtaken);
  }

  void _arrive(String message) {
    _deliver(message);
    flush();
  }
}
