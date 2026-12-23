import 'package:rove_domain/rove_domain.dart';

/// Application service for communication operations using domain repositories
///
/// Single facade over [CommunicationRepository] and the backend-routing
/// parser. Provides connection management, command sending, and the
/// backend-neutral console-message stream for application-layer consumers
/// and UI components.
class CommunicationService {
  final CommunicationRepository _communicationRepository;
  final BackendMessageParser _backendParser;

  const CommunicationService(
    this._communicationRepository,
    this._backendParser,
  );

  // ── Connection queries ──────────────────────────────────────────

  /// Check if currently connected to CNC controller
  Future<bool> isConnected() => _communicationRepository.isConnected();

  /// Check if currently connecting to CNC controller
  Future<bool> isConnecting() => _communicationRepository.isConnecting();

  /// Get current connection URL if connected
  Future<String?> getConnectionUrl() =>
      _communicationRepository.getConnectionUrl();

  /// Get current device information if connected
  Future<String?> getDeviceInfo() => _communicationRepository.getDeviceInfo();

  /// Get current connection error if any
  Future<String?> getConnectionError() =>
      _communicationRepository.getConnectionError();

  /// Get overall connection status as human-readable string
  Future<String?> getConnectionStatus() =>
      _communicationRepository.getConnectionStatus();

  /// Get connection display information
  Future<String> getConnectionDisplayText() async {
    final error = await _communicationRepository.getConnectionError();
    if (error != null) return 'Error: $error';

    final connecting = await _communicationRepository.isConnecting();
    if (connecting) return 'Connecting...';

    final connected = await _communicationRepository.isConnected();
    if (connected) {
      final device =
          await _communicationRepository.getDeviceInfo() ?? 'CNC Controller';
      return 'Connected to $device';
    }

    return 'Not Connected';
  }

  /// Check if ready to send commands
  Future<bool> isReadyForCommands() async {
    final connected = await _communicationRepository.isConnected();
    final error = await _communicationRepository.getConnectionError();
    return connected && error == null;
  }

  // ── Connection streams ──────────────────────────────────────────

  /// Stream of sealed connection state changes
  Stream<CncConnectionState> get connectionStateStream =>
      _communicationRepository.getConnectionStateStream();

  /// Stream of device info changes
  Stream<String?> get deviceInfoStream =>
      _communicationRepository.getDeviceInfoStream();

  /// Stream of connection status changes as [ConnectionStatusInfo]
  Stream<ConnectionStatusInfo> getConnectionStatusStream() {
    return _communicationRepository.getConnectionStateStream().map((state) {
      return switch (state) {
        CncDisconnected() => const ConnectionStatusInfo(
          isConnected: false,
          isConnecting: false,
        ),
        CncTcpConnecting(:final url) => ConnectionStatusInfo(
          isConnected: false,
          isConnecting: true,
          url: url,
        ),
        CncProbing(:final url) => ConnectionStatusInfo(
          isConnected: false,
          isConnecting: true,
          url: url,
        ),
        CncVerifyingAccess(:final url) => ConnectionStatusInfo(
          isConnected: false,
          isConnecting: true,
          url: url,
        ),
        CncConnected(:final url, :final deviceInfo) => ConnectionStatusInfo(
          isConnected: true,
          isConnecting: false,
          url: url,
          deviceInfo: deviceInfo,
        ),
        CncConnectionError(:final reason, :final url) => ConnectionStatusInfo(
          isConnected: false,
          isConnecting: false,
          url: url,
          error: reason.name,
        ),
      };
    });
  }

  // ── Message streams ─────────────────────────────────────────────

  /// Backend-neutral console messages from the active controller backend
  /// (§spec:mdi-console). Each backend contributes its own console lines;
  /// the console renders them without depending on backend message types.
  Stream<ConsoleMessage> get consoleMessages => _backendParser.consoleMessages;

  /// Stream of raw string messages from CNC controller
  Stream<String> get rawMessageStream =>
      _communicationRepository.messageStream.map((message) => message.content);

  // ── Commands ────────────────────────────────────────────────────

  /// Send a G-code or system command string typed in the operator console.
  ///
  /// Tagged [MessageOrigin.operator] so its reply echoes to the console
  /// (§spec:grblhal-message-routing, §spec:mdi-console).
  Future<bool> sendCommand(String command) => _communicationRepository
      .sendCommand(SystemCommand(command), origin: MessageOrigin.operator);

  /// Whether [command], typed in the console, commands a jog on the
  /// connected backend (§spec:jogging).
  bool commandsJog(String command) =>
      _communicationRepository.commandsJog(command);

  /// Whether the connected backend has a translation for [command]
  /// ([CommunicationRepository.translates]).
  bool translates(MachineCommand command) =>
      _communicationRepository.translates(command);

  /// Send a typed command message to the CNC controller.
  Future<bool> sendTypedCommand(MachineCommand command) =>
      _communicationRepository.sendCommand(command);
}

/// Connection status information for UI display
class ConnectionStatusInfo {
  final bool isConnected;
  final bool isConnecting;
  final String? url;
  final String? deviceInfo;
  final String? error;

  const ConnectionStatusInfo({
    required this.isConnected,
    required this.isConnecting,
    this.url,
    this.deviceInfo,
    this.error,
  });
}
