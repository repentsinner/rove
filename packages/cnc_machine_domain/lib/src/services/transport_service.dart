import '../entities/communication_failure.dart';

/// Domain abstraction for transport layer communication
///
/// Provides a clean interface for connection management and data transmission
/// without exposing implementation details like WebSockets, TCP, or Serial protocols.
abstract class TransportService {
  /// Stream of incoming messages from the connected device
  Stream<String> get messageStream;

  /// Stream of connection state changes (true = connected, false = disconnected)
  Stream<bool> get connectionStateStream;

  /// Stream of transport-level errors
  Stream<TransportFailure> get errorStream;

  /// Current connection status
  bool get isConnected;

  /// Current connection URL/address
  String get currentUrl;

  /// Establish connection to the specified URL/address
  ///
  /// Throws [TransportException] if connection fails
  Future<void> connect(String url);

  /// Disconnect from the current connection
  ///
  /// Safe to call even if not connected
  Future<void> disconnect();

  /// Send a text message to the connected device
  ///
  /// Throws [TransportException] if not connected or send fails
  void sendMessage(String message);

  /// Send raw bytes to the connected device
  ///
  /// Used for binary protocols or specific control sequences
  /// Throws [TransportException] if not connected or send fails
  void sendRawBytes(List<int> bytes);

  /// Clean up resources and close connections
  void dispose();
}

/// Exception thrown by transport operations
class TransportException implements Exception {
  final String message;
  final Object? cause;

  const TransportException(this.message, [this.cause]);

  @override
  String toString() =>
      'TransportException: $message${cause != null ? ' (caused by: $cause)' : ''}';
}
