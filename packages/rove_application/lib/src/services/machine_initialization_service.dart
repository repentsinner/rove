import 'dart:async';

import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';

/// Application service that manages machine initialization lifecycle
///
/// This service watches connection state changes and starts the connected
/// backend's [ControllerInitializer] when a connection is established. It
/// owns the lifecycle around the initialization (start, completion, status
/// polling, teardown) and nothing about the sequence itself, which belongs
/// to the backend (§spec:backend-seam).
///
/// Status polling starts with the initialization, not after it
/// (§spec:system-lifecycle): a controller that refuses the queries while
/// it moves still reports where it is.
final _log = Logger('MachineInitializationService');

class MachineInitializationService {
  final Stream<CncConnectionState> _connectionStateStream;
  final Map<ControllerBackend, ControllerInitializer> _initializers;
  final StatusPoller _machineStatusService;

  /// Called when the active initialization starts, completes, or starts
  /// or stops waiting on a controller that refuses its queries. The
  /// listener reads [isInitializationComplete] and [isCommandGated].
  void Function()? onProgress;

  // Active initialization (if any)
  ControllerInitialization? _activeInitialization;

  // Connection state subscription
  StreamSubscription<CncConnectionState>? _connectionSubscription;

  MachineInitializationService(
    this._connectionStateStream,
    List<ControllerInitializer> initializers,
    this._machineStatusService,
  ) : _initializers = {
        for (final initializer in initializers)
          initializer.backend: initializer,
      };

  /// Start watching for connection state changes
  ///
  /// Should be called during app initialization to begin monitoring
  /// connection events and automatically trigger initialization.
  void startWatching() {
    _connectionSubscription?.cancel();
    _connectionSubscription = _connectionStateStream.listen(
      _handleConnectionStateChange,
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              'Connection state transport failure: '
              '${error.message}',
              error.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'Connection state protocol failure: '
              '${error.message}',
              error.cause,
            );
          case CommandRejection():
            _log.severe('Connection state command rejected: ${error.message}');
          default:
            _log.severe('Connection state stream error: $error');
        }
      },
    );
  }

  /// Stop watching connection state changes
  void stopWatching() {
    _connectionSubscription?.cancel();
    _connectionSubscription = null;
    _disposeActiveInitialization();
  }

  /// Handle connection state changes
  void _handleConnectionStateChange(CncConnectionState connectionState) {
    switch (connectionState) {
      // The bloc emits the connected state again on the same link when
      // the controller's banner names the device, after every restart.
      // The link's initialization carries on and handles the restart.
      case CncConnected() when _activeInitialization != null:
        break;
      case CncConnected():
        _startInitialization(connectionState);
      case CncDisconnected():
      case CncConnectionError():
        _stopInitialization();
      // A handshake begins a new link, so an initialization of an earlier
      // one ends, and the new link starts its own when it connects.
      case CncTcpConnecting():
      case CncProbing():
      case CncVerifyingAccess():
        if (_activeInitialization != null) _stopInitialization();
    }
  }

  /// Start initialization process for new connection
  void _startInitialization(CncConnected connectedState) {
    final initializer = _initializers[connectedState.backend];
    if (initializer == null) {
      _log.severe('No initializer for backend ${connectedState.backend}');
      return;
    }
    _log.info(
      'Starting machine initialization for connection: $connectedState',
    );
    _disposeActiveInitialization();

    try {
      _activeInitialization = initializer.start(
        // The backend defers its queries while this status refuses them.
        initialStatus: connectedState.machineStatus,
        onProgress: () => onProgress?.call(),
      );

      unawaited(_startStatusPolling());
      onProgress?.call();
    } on Exception catch (error) {
      _log.severe(
        'MachineInitializationService: Failed to start initialization: $error',
      );
      _disposeActiveInitialization();
    }
  }

  /// Stop initialization process (connection lost or error)
  void _stopInitialization() {
    _stopStatusPolling();
    _disposeActiveInitialization();
  }

  /// Start status polling on the open link.
  Future<void> _startStatusPolling() async {
    try {
      final started = await _machineStatusService.startStatusUpdates();
      if (started) {
        _log.info('MachineInitializationService: Status polling started');
      } else {
        _log.warning(
          'MachineInitializationService: Failed to start status polling',
        );
      }
    } on Exception catch (error) {
      _log.severe(
        'MachineInitializationService: Error starting status polling: $error',
      );
    }
  }

  /// Stop status polling
  void _stopStatusPolling() {
    try {
      final stopped = _machineStatusService.stopStatusUpdates();
      if (stopped) {
        _log.info('MachineInitializationService: Status polling stopped');
      }
    } on Exception catch (error) {
      _log.warning(
        'MachineInitializationService: Error stopping status polling: $error',
      );
    }
  }

  /// Dispose the active initialization and clean up resources
  void _disposeActiveInitialization() {
    final initialization = _activeInitialization;
    if (initialization == null) return;
    _activeInitialization = null;
    try {
      initialization.dispose();
    } on Exception catch (error) {
      _log.warning(
        'MachineInitializationService: Error disposing initialization: $error',
      );
    }
  }

  /// Get initialization status for diagnostics
  bool get isInitializationActive => _activeInitialization != null;

  /// Get initialization completion status (if active)
  bool get isInitializationComplete =>
      _activeInitialization?.isComplete ?? false;

  /// Whether init commands are gated on a command-blocked state.
  bool get isCommandGated => _activeInitialization?.isCommandGated ?? false;

  /// Dispose service and clean up all resources
  void dispose() {
    stopWatching();
    _stopStatusPolling();
    _disposeActiveInitialization();
  }
}
