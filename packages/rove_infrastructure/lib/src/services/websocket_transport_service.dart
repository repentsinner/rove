import 'dart:async';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';

final _log = Logger('WebSocketTransportService');

/// Pure WebSocket transport service - handles only transport layer concerns
///
/// This service is responsible for:
/// - WebSocket connection lifecycle management
/// - Raw data transmission (string and binary)
/// - Connection state tracking
/// - Transport-level error handling and recovery
/// - Stream management
///
/// Implements [TransportService] domain interface directly. Error mapping
/// translates infrastructure exceptions into [TransportException].
///
/// Uses `dart:io` WebSocket directly. `WebSocket.connect()` awaits the full
/// HTTP upgrade handshake before returning, which eliminates the race
/// conditions that `web_socket_channel` exhibited in `flutter test`.
///
/// This service is protocol-agnostic and should not contain any grblHAL-specific logic.
class WebSocketTransportService implements TransportService {
  // WebSocket connection
  WebSocket? _webSocket;
  StreamSubscription<dynamic>? _webSocketSubscription;

  // Connection state
  bool _isConnected = false;
  String _currentUrl = '';

  // Stream controllers for external communication
  final StreamController<String> _messageStreamController =
      StreamController<String>.broadcast();
  final StreamController<bool> _connectionStateController =
      StreamController<bool>.broadcast();
  final StreamController<TransportFailure> _errorStreamController =
      StreamController<TransportFailure>.broadcast();

  /// Stream of raw messages received from WebSocket
  @override
  Stream<String> get messageStream => _messageStreamController.stream;

  /// Stream of connection state changes
  @override
  Stream<bool> get connectionStateStream => _connectionStateController.stream;

  /// Stream of transport-level errors
  @override
  Stream<TransportFailure> get errorStream => _errorStreamController.stream;

  /// Current connection status
  @override
  bool get isConnected => _isConnected;

  /// Current connection URL
  @override
  String get currentUrl => _currentUrl;

  /// Connect to WebSocket URL
  @override
  Future<void> connect(String url) async {
    // Ensure clean state before attempting connection
    if (_webSocket != null || _isConnected) {
      _log.warning(
        'Previous connection detected, performing cleanup before reconnect',
      );
      await disconnect();
    }

    try {
      _webSocket = await WebSocket.connect(url);

      _currentUrl = url;

      // Set up WebSocket stream listener for message processing
      _webSocketSubscription = _webSocket!.listen(
        (data) {
          _onMessage(data.toString());
        },
        onError: (Object error) {
          _log.severe(
            'WebSocket stream error: $error (type: ${error.runtimeType})',
            error,
          );
          // owns: whether this transport's socket is open
          _isConnected = false;
          _connectionStateController.add(false);
          _errorStreamController.add(
            TransportFailure('WebSocket connection lost', error),
          );
        },
        onDone: () {
          // owns: whether this transport's socket is open
          _isConnected = false;
          _connectionStateController.add(false);
        },
      );

      // WebSocket connection established successfully
      _isConnected = true;
      _connectionStateController.add(true);
    } on Exception catch (error, stackTrace) {
      _log.severe('Failed to connect WebSocket transport', error, stackTrace);
      _errorStreamController.add(TransportFailure('Failed to connect', error));
      Error.throwWithStackTrace(
        TransportException('WebSocket connection failed', error),
        stackTrace,
      );
    }
  }

  /// Disconnect from WebSocket
  @override
  Future<void> disconnect() async {
    try {
      // Shut senders out before the close handshake is awaited. A poller
      // that sends during the wait would otherwise write to a closing
      // socket, which throws.
      final webSocket = _webSocket;
      final subscription = _webSocketSubscription;
      _webSocket = null;
      _webSocketSubscription = null;
      // owns: whether this transport's socket is open
      _isConnected = false;
      _currentUrl = '';

      if (webSocket != null) {
        // Cancel subscription first to prevent stream events during close
        await subscription?.cancel();

        // Close the WebSocket with normal closure status code
        try {
          await webSocket.close(WebSocketStatus.normalClosure);
        } on Exception catch (e) {
          _log.warning('WebSocket close failed, forcing cleanup: $e');
        }
      }

      _connectionStateController.add(false);
    } on Exception catch (error, stackTrace) {
      _log.severe(
        'Error during WebSocket transport disconnection',
        error,
        stackTrace,
      );

      // Even if disconnection fails, force cleanup to allow reconnection
      _cleanup();
      _errorStreamController.add(
        TransportFailure('Disconnection error', error),
      );
    }
  }

  /// Send string message
  @override
  void sendMessage(String message) {
    if (!_isConnected || _webSocket == null) {
      _log.warning(
        'Cannot send message - WebSocket transport not connected (isConnected: $_isConnected, socket: ${_webSocket != null})',
      );

      return;
    }

    try {
      _webSocket!.add(message);
    } on Exception catch (e, stackTrace) {
      _log.severe('Error sending WebSocket message "$message"', e, stackTrace);

      // If message sending fails, this indicates the connection is broken
      if (_isConnected) {
        _log.severe(
          'WebSocket connection appears broken, marking as disconnected',
        );
        // owns: whether this transport's socket is open
        _isConnected = false;
        _connectionStateController.add(false);
      }
    }
  }

  /// Send raw bytes
  @override
  void sendRawBytes(List<int> bytes) {
    if (!_isConnected || _webSocket == null) {
      _log.warning('Cannot send raw bytes - WebSocket transport not connected');

      return;
    }

    try {
      // Send raw bytes directly
      _webSocket!.add(bytes);
    } on Exception catch (e, stackTrace) {
      final bytesHex = bytes
          .map((b) => '0x${b.toRadixString(16).padLeft(2, '0')}')
          .join(' ');
      _log.severe(
        'Error sending WebSocket raw bytes [$bytesHex]',
        e,
        stackTrace,
      );

      // If raw byte sending fails, this indicates the connection is broken
      if (_isConnected) {
        _log.severe(
          'WebSocket connection appears broken, marking as disconnected',
        );
        // owns: whether this transport's socket is open
        _isConnected = false;
        _connectionStateController.add(false);
      }
    }
  }

  /// Process incoming message from WebSocket
  void _onMessage(String rawMessage) {
    if (rawMessage.isEmpty) return;

    // Forward raw message to protocol service via stream
    // No protocol-specific processing here - this is transport layer only
    _messageStreamController.add(rawMessage);
  }

  /// Clean up transport resources
  void _cleanup() {
    // Cancel and clear all subscriptions
    _webSocketSubscription?.cancel();
    _webSocketSubscription = null;

    // Reset connection state variables
    // owns: whether this transport's socket is open
    _isConnected = false;
    _currentUrl = '';
  }

  /// Dispose of all resources
  @override
  void dispose() {
    // Close WebSocket if still connected
    if (_webSocket != null) {
      try {
        _webSocket!.close(WebSocketStatus.normalClosure);
      } on Exception catch (_) {
        // Expected during cleanup - ignore WebSocket close errors
      }
      _webSocket = null;
    }

    // Cleanup transport state
    _cleanup();

    // Close stream controllers — fire and forget
    _messageStreamController.close();
    _connectionStateController.close();
    _errorStreamController.close();
  }
}
