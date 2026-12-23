import 'dart:async';

import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';

final _log = Logger('CommunicationCoordinationService');

/// Infrastructure service that coordinates transport and protocol layers.
///
/// Handles message routing, error routing, device info extraction,
/// and transport/protocol lifecycle (start/stop). Does **not** own
/// connection-state semantics — [ConnectionBloc] is the sole emitter
/// of [CncConnectionState].
class CommunicationCoordinationService {
  final TransportService _transportService;
  final ProtocolService _protocolService;

  // Stream controllers for coordinated events
  final StreamController<String> _messageStreamController =
      StreamController<String>.broadcast();
  final StreamController<CommunicationFailure> _errorStreamController =
      StreamController<CommunicationFailure>.broadcast();

  // Stream subscriptions for service coordination
  StreamSubscription<bool>? _transportConnectionSubscription;
  StreamSubscription<TransportFailure>? _transportErrorSubscription;
  StreamSubscription<String>? _protocolMessageSubscription;

  CommunicationCoordinationService({
    required TransportService transportService,
    required ProtocolService protocolService,
  }) : _transportService = transportService,
       _protocolService = protocolService {
    _setupServiceCoordination();
  }

  /// Set up coordination between transport and protocol services
  void _setupServiceCoordination() {
    // Listen to transport connection state changes
    _transportConnectionSubscription = _transportService.connectionStateStream
        .listen(
          (isConnected) {
            if (isConnected) {
              // Start protocol processing when transport connects
              _protocolService.start();
              _log.info('Transport connected, started protocol processing');
            } else {
              // Stop protocol processing when transport disconnects
              _protocolService.stop();
              _log.info('Transport disconnected, stopped protocol processing');
            }
          },
          onError: (Object error) {
            _log.severe('Transport connection stream error', error);
            _errorStreamController.add(
              TransportFailure('Connection stream error', error),
            );
          },
        );

    // Listen to transport errors
    _transportErrorSubscription = _transportService.errorStream.listen((
      failure,
    ) {
      _log.severe('Transport error: ${failure.message}', failure.cause);
      _errorStreamController.add(failure);
    });

    // Listen to protocol messages
    _protocolMessageSubscription = _protocolService.messageStream.listen(
      _messageStreamController.add,
      onError: (Object error) {
        _log.severe('Protocol message stream error', error);
        _errorStreamController.add(
          ProtocolFailure('Message stream error', error),
        );
      },
    );
  }

  /// Connect to the specified URL.
  ///
  /// Performs transport-level connect and waits for the connection event
  /// to propagate so protocol processing starts. Does not perform a
  /// handshake — [ConnectionBloc] owns all handshake phases.
  Future<void> connect(String url) async {
    try {
      await _transportService.connect(url);

      // Allow the transport connection event to propagate so
      // _setupServiceCoordination starts the protocol service.
      await Future<void>.delayed(Duration.zero);
    } on Exception catch (error) {
      _log.severe('Coordination service connect failed', error);
      rethrow;
    }
  }

  /// Disconnect from current connection
  Future<void> disconnect() async {
    try {
      // Reset protocol service state
      // owns: the link this service disconnects, and its framer with it
      _protocolService.reset();

      // Disconnect transport
      await _transportService.disconnect();

      // Connection state will be handled by stream subscription
    } on Exception catch (error) {
      _log.severe('Coordination service disconnect failed', error);
      rethrow;
    }
  }

  /// Send a formatted command via transport
  void sendCommand(String command) {
    if (!_transportService.isConnected) {
      throw Exception('Cannot send command - not connected');
    }

    try {
      // Format command using protocol service
      final formattedCommand = _protocolService.formatCommand(command);

      // Send via transport service
      _transportService.sendMessage(formattedCommand);
    } on Exception catch (error) {
      _log.severe('Failed to send command', error);
      rethrow;
    }
  }

  /// Send raw bytes via transport (for real-time commands)
  void sendRawBytes(List<int> bytes) {
    if (!_transportService.isConnected) {
      throw Exception('Cannot send raw bytes - not connected');
    }

    try {
      // Format bytes using protocol service
      final formattedBytes = _protocolService.formatRawBytesCommand(bytes);

      // Send via transport service
      _transportService.sendRawBytes(formattedBytes);
    } on Exception catch (error) {
      _log.severe('Failed to send raw bytes', error);
      rethrow;
    }
  }

  /// Get current connection URL
  String get currentUrl => _transportService.currentUrl;

  /// Stream of processed messages
  Stream<String> get messageStream => _messageStreamController.stream;

  /// Stream of typed communication failures.
  Stream<CommunicationFailure> get errorStream => _errorStreamController.stream;

  /// Clean up resources and close connections
  void dispose() {
    // Cancel all stream subscriptions
    _transportConnectionSubscription?.cancel();
    _transportErrorSubscription?.cancel();
    _protocolMessageSubscription?.cancel();

    // Close stream controllers
    _messageStreamController.close();
    _errorStreamController.close();

    // Dispose services
    _transportService.dispose();
    _protocolService.dispose();
  }
}
