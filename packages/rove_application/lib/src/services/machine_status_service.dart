import 'dart:async';

import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';

import '../blocs/performance_monitoring/performance_monitoring_bloc.dart';

final _log = Logger('MachineStatusService');

/// Application service that polls the connected controller for status.
///
/// Owns the timer: it starts and stops high-frequency status requests
/// and stops itself when the connection drops. The polling interval
/// comes from the protocol service, and each request is a typed
/// [StatusRequestCommand] the connected backend renders.
class MachineStatusService implements StatusPoller {
  final CommunicationRepository _communicationRepository;
  final PinnedHalNamesProvider _pinnedHalNames;
  final PerformanceMonitoringBloc _performance;

  // Polling state management
  Timer? _statusPollingTimer;
  bool _isPolling = false;

  // Polling configuration — sourced from the protocol service at construction
  final int _pollingIntervalMs;

  MachineStatusService({
    required CommunicationRepository communicationRepository,
    required ProtocolService protocolService,
    required PinnedHalNamesProvider pinnedHalNamesProvider,
    required PerformanceMonitoringBloc performance,
  }) : _communicationRepository = communicationRepository,
       _pinnedHalNames = pinnedHalNamesProvider,
       _performance = performance,
       _pollingIntervalMs = protocolService.defaultPollingIntervalMs {
    _log.info(
      'MachineStatusService initialized with ${_pollingIntervalMs}ms interval',
    );
  }

  /// Start continuous machine status polling using status request commands.
  @override
  Future<bool> startStatusUpdates() async {
    if (_isPolling) {
      _log.warning(
        'Status polling already active, stopping existing timer first',
      );
      stopStatusUpdates();
    }

    // Check if communication is available
    if (!await _communicationRepository.isConnected()) {
      _log.warning('Cannot start status polling - communication not connected');

      return false;
    }

    // Start periodic timer for high-frequency status requests
    _statusPollingTimer = Timer.periodic(
      Duration(milliseconds: _pollingIntervalMs),
      (_) => _sendStatusRequest(),
    );

    _isPolling = true;
    _log.info(
      'Machine status polling started at ${_pollingIntervalMs}ms intervals',
    );

    return true;
  }

  /// Stop continuous machine status polling
  @override
  bool stopStatusUpdates() {
    if (_statusPollingTimer != null) {
      _statusPollingTimer?.cancel();
      _statusPollingTimer = null;
      _isPolling = false;

      _log.info('Machine status polling stopped');

      return true;
    }

    return false;
  }

  /// Send status request command to machine
  Future<void> _sendStatusRequest() async {
    try {
      // Check connection state before each request
      if (!await _communicationRepository.isConnected()) {
        _log.warning('Status request failed - communication disconnected');
        stopStatusUpdates(); // Auto-stop if connection lost

        return;
      }

      // Send status request, carrying the operator's pinned HAL node names
      // so the bridge samples them by value at display rate
      // (§spec:live-introspection, Full-rate value sampling).
      final sent = await _communicationRepository.sendCommand(
        StatusRequestCommand(pinnedHalNames: _pinnedHalNames.names),
      );
      if (!sent) {
        _log.severe('Status request was not sent');
        return;
      }
      _performance.recordStatusRequest();
    } on Exception catch (error) {
      _log.severe('Error sending status request', error);
      // Don't stop polling on individual send errors - connection might recover
    }
  }

  /// Check if currently polling for status updates
  bool get isPolling => _isPolling;

  /// Get current polling interval in milliseconds
  int get pollingIntervalMs => _pollingIntervalMs;

  /// Dispose of service resources
  void dispose() {
    stopStatusUpdates();
  }
}
