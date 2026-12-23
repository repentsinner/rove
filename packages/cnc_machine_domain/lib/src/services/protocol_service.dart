/// Domain abstraction for protocol layer communication
///
/// Frames outbound commands and inbound messages for the connected
/// controller, and states the rate at which to poll it.
abstract class ProtocolService {
  /// Stream of parsed protocol messages
  Stream<String> get messageStream;

  /// Default polling interval in milliseconds
  int get defaultPollingIntervalMs;

  /// Process raw message from transport layer
  ///
  /// Returns parsed/formatted message or null if message is incomplete
  String? processRawMessage(String rawMessage);

  /// Format a command for transmission according to protocol rules
  ///
  /// Adds necessary prefixes, suffixes, checksums, etc.
  String formatCommand(String command);

  /// Format raw bytes command for transmission
  ///
  /// Used for special control sequences or binary commands
  List<int> formatRawBytesCommand(List<int> bytes);

  /// Start protocol message processing
  ///
  /// Begins listening to transport layer and processing messages
  void start();

  /// Stop protocol message processing
  ///
  /// Stops listening and clears internal state
  void stop();

  /// Reset protocol state
  ///
  /// Clears buffers, resets parsers, returns to initial state
  void reset();

  /// Clean up resources
  void dispose();
}

/// Exception thrown by protocol operations
class ProtocolException implements Exception {
  final String message;
  final Object? cause;

  const ProtocolException(this.message, [this.cause]);

  @override
  String toString() =>
      'ProtocolException: $message${cause != null ? ' (caused by: $cause)' : ''}';
}
