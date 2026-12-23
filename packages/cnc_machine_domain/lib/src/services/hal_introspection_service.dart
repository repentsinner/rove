import '../entities/introspection_node.dart';

/// Domain service: fetch the controller's live signal layer — the whole
/// pin/signal/param graph in one bulk enumeration (§spec:live-introspection).
///
/// Implemented for the LinuxCNC backend over the bridge's `hal_introspect`
/// control-plane request/reply. grblHAL fills the same model from its own
/// sources (§road:grblhal-pin-fill). The Pins & Signals section calls
/// this at a slow rate and only while visible — off the display-rate
/// status stream — so the per-walk HAL-mutex cost is bounded to when the
/// operator is looking.
abstract class HalIntrospectionService {
  /// Whether a live source is available for the current connection
  /// (§road:grblhal-pin-fill). The Pins & Signals section polls only while
  /// this is true, so adding a backend means registering a source here —
  /// not editing a backend enum in the cubit. False while disconnected or
  /// connected to a backend with no introspection source.
  bool get canEnumerate;

  /// Fetch one full enumeration of the live signal layer.
  ///
  /// Returns the nodes in backend order. Throws
  /// [HalIntrospectionException] when the enumeration cannot be performed
  /// (transport failure, no reply within the timeout).
  Future<List<IntrospectionNode>> enumerate();
}

/// Introspection could not be performed (transport failure, timeout).
class HalIntrospectionException implements Exception {
  final String message;

  const HalIntrospectionException(this.message);

  @override
  String toString() => 'HalIntrospectionException: $message';
}
