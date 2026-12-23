import 'dart:async';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';

import '../backends/link_session_holder.dart';
import '../services/communication_coordination_service.dart';

final _log = Logger('CommunicationRepositoryImpl');

/// DDD Clean Architecture compliant implementation of CommunicationRepository.
///
/// The link owns the connection state (§spec:derived-state). Each member
/// reads it from the injected [ConnectionStateProvider], implemented by
/// [ConnectionBloc], at the call, so a command guard sees the state the
/// link holds and not the last one a listener was told of. The
/// coordination service handles transport/protocol plumbing only.
class CommunicationRepositoryImpl implements CommunicationRepository {
  final CommunicationCoordinationService _coordinationService;
  final ConnectionStateProvider _connectionStateProvider;

  /// Per-backend handling of messages crossing the seam: types each
  /// inbound message and decides its console echo, and tracks what was
  /// sent where a backend needs that to attribute replies.
  final MessagePlane _messagePlane;

  /// The holder of the open link's session, for the translator and the
  /// link traits of the connected backend.
  final LinkSessionHolder _sessions;

  /// Single-subscription rebroadcast of routed inbound messages. The plane
  /// may track state per message, so routing must run exactly once — not
  /// once per [messageStream] listener.
  final StreamController<ControllerMessage> _messageController =
      StreamController<ControllerMessage>.broadcast();

  // Stream subscriptions
  StreamSubscription<CncConnectionState>? _connectionStateSubscription;
  StreamSubscription<CommunicationFailure>? _coordinationErrorSubscription;
  StreamSubscription<String>? _inboundSubscription;

  CommunicationRepositoryImpl({
    required CommunicationCoordinationService coordinationService,
    required ConnectionStateProvider connectionStateProvider,
    required MessagePlane messagePlane,
    required LinkSessionHolder sessions,
  }) : _coordinationService = coordinationService,
       _messagePlane = messagePlane,
       _sessions = sessions,
       _connectionStateProvider = connectionStateProvider {
    _messagePlane.attachLink(_coordinationService.sendCommand);
    _setupListeners();
  }

  CncConnectionState get _connectionState =>
      _connectionStateProvider.connectionState;

  /// Set up listeners to connection state and coordination service events
  void _setupListeners() {
    // Subscribe to the authoritative connection state (from ConnectionBloc)
    _connectionStateSubscription = _connectionStateProvider
        .connectionStateStream
        .listen(
          (state) {
            // A link ended or failed: discard what the plane holds in
            // flight. A stale entry, such as an unanswered connect-time
            // probe (§spec:connection-lifecycle), would otherwise
            // mis-attribute the next link's replies
            // (§spec:grblhal-message-routing).
            if (state is CncDisconnected || state is CncConnectionError) {
              _messagePlane.reset();
            }
          },
          onError: (Object error) {
            _log.severe('Connection state stream error', error);
          },
        );

    // Listen to coordination errors
    _coordinationErrorSubscription = _coordinationService.errorStream.listen((
      error,
    ) {
      _log.severe('Coordination service error', error);
    });

    // Single inbound subscription: route each message through the plane
    // once and rebroadcast the routed domain message to all
    // [messageStream] consumers.
    _inboundSubscription = _coordinationService.messageStream.listen(
      (rawMessage) => _messageController.add(_messagePlane.inbound(rawMessage)),
      onError: (Object error) =>
          _log.severe('Inbound message stream error', error),
    );
  }

  @override
  Future<bool> sendCommand(
    MachineCommand command, {
    MessageOrigin origin = MessageOrigin.system,
  }) async {
    try {
      // No session is connected on a closed link, and none while a link
      // is being torn down.
      final session = _sessions.connected;
      if (session == null) {
        return false;
      }

      final wire = session.commandTranslator.translate(
        command,
        TranslationContext(
          millimetresPerMachineUnit: _messagePlane.millimetresPerMachineUnit,
        ),
      );
      if (wire == null) {
        // No backend translation, or none until the controller has reported
        // its units. Capability gating keeps untranslatable commands out of
        // the UI (§spec:deferred-scope); refuse politely here.
        _log.fine(
          'No ${session.backend.name} translation for '
          '${command.runtimeType} in this state',
        );
        return false;
      }

      // The plane decides when the send happens: a line waits there until
      // the controller's receive buffer has room for it
      // (§spec:grblhal-message-routing). It records the line only after
      // the send returns without throwing, because a failed send draws no
      // reply and its entry would mis-attribute later ones. With room, all
      // of that happens before the first suspension of this call.
      return await _messagePlane.outbound(
        wire,
        origin,
        command: command,
        send: () {
          switch (wire) {
            case BinaryWireCommand(:final bytes):
              _coordinationService.sendRawBytes(bytes);
            case TextWireCommand(:final text):
              _coordinationService.sendCommand(text);
          }
        },
      );
    } on Exception catch (error) {
      _log.severe('Failed to send command', error);

      return false;
    }
  }

  @override
  int get controllerStartCount => _messagePlane.controllerStartCount;

  @override
  bool? get machineUnitsReported => _messagePlane.machineUnitsReported;

  /// The connected backend's link traits, or null while none is connected.
  BackendLinkTraits? get _linkTraits => _sessions.connected?.linkTraits;

  @override
  bool canCarryText(String text) => _linkTraits?.canCarryText(text) ?? true;

  @override
  bool translates(MachineCommand command) {
    final session = _sessions.connected;
    if (session == null) return false;

    return !session.commandTranslator.unsupportedCommands.contains(
      command.runtimeType,
    );
  }

  @override
  bool commandsJog(String line) => _linkTraits?.commandsJog(line) ?? false;

  @override
  bool get homedTrailsHomeAnswer => _linkTraits?.homedTrailsHomeAnswer ?? false;

  @override
  Future<bool> isConnected() async => _connectionState is CncConnected;

  @override
  Future<bool> isConnecting() async =>
      _connectionState is CncTcpConnecting ||
      _connectionState is CncProbing ||
      _connectionState is CncVerifyingAccess;

  @override
  Future<String?> getConnectionUrl() async => _connectionState.url;

  @override
  Future<ControllerBackend?> getConnectionBackend() async =>
      switch (_connectionState) {
        CncConnected(:final backend) => backend,
        _ => null,
      };

  @override
  Future<String?> getDeviceInfo() async => switch (_connectionState) {
    CncConnected(:final deviceInfo) => deviceInfo,
    _ => null,
  };

  @override
  Future<String?> getConnectionError() async => switch (_connectionState) {
    CncConnectionError(:final reason) => reason.name,
    _ => null,
  };

  @override
  Future<String?> getConnectionStatus() async => switch (_connectionState) {
    CncTcpConnecting() ||
    CncProbing() ||
    CncVerifyingAccess() => 'Connecting...',
    CncConnected() => 'Connected',
    CncConnectionError(:final reason) => 'Error: ${reason.name}',
    CncDisconnected() => 'Disconnected',
  };

  @override
  Stream<CncConnectionState> getConnectionStateStream() =>
      _connectionStateProvider.connectionStateStream;

  /// Device identity as the connection state carries it: the connected
  /// backend's strategy reads it off the wire, and it is null whenever
  /// no controller is connected.
  @override
  Stream<String?> getDeviceInfoStream() {
    String? deviceInfoOf(CncConnectionState state) =>
        state is CncConnected ? state.deviceInfo : null;

    late final StreamController<String?> controller;
    StreamSubscription<CncConnectionState>? subscription;
    controller = StreamController<String?>(
      onListen: () {
        // Replay the current value, then emit only on change.
        var last = deviceInfoOf(_connectionState);
        controller.add(last);
        subscription = _connectionStateProvider.connectionStateStream.listen((
          state,
        ) {
          final deviceInfo = deviceInfoOf(state);
          if (deviceInfo != last) {
            last = deviceInfo;
            controller.add(deviceInfo);
          }
        });
      },
      onCancel: () async {
        await subscription?.cancel();
        await controller.close();
      },
    );
    return controller.stream;
  }

  @override
  Future<bool> connect(String url) async {
    try {
      final connectionState = _connectionState;
      if (connectionState.linkOpen || connectionState is CncTcpConnecting) {
        return false;
      }

      await _coordinationService.connect(url);

      return true;
    } on Exception catch (error) {
      _log.severe('Connection failed', error);

      return false;
    }
  }

  @override
  Future<bool> disconnect() async {
    try {
      // Discard what the plane holds in flight: its replies will never
      // arrive.
      _messagePlane.reset();
      await _coordinationService.disconnect();

      return true;
    } on Exception catch (error) {
      _log.severe('Disconnection failed', error);

      return false;
    }
  }

  @override
  Stream<ControllerMessage> get messageStream => _messageController.stream;

  /// Clean up resources
  void dispose() {
    _connectionStateSubscription?.cancel();
    _coordinationErrorSubscription?.cancel();
    _inboundSubscription?.cancel();
    _messageController.close();
    _coordinationService.dispose();
  }
}
