import 'dart:async';

import 'package:cnc_machine_domain/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/backends/session_message_plane.dart';
import 'package:rove_backend_grblhal/src/grbl_message_plane.dart';
import 'package:rove_backend_grblhal/src/grbl_origin_router.dart';
import 'package:rove_infrastructure/src/repositories/communication_repository_impl.dart';
import 'package:rove_infrastructure/src/services/communication_coordination_service.dart';

import 'test_backends.dart';

/// The address a scripted link connects to.
const String scriptedLinkUrl = 'ws://controller.test';

const String _terminator = '\r\n';

/// The wire: records what the app sends, and delivers what a test has the
/// controller say.
class ScriptedWire implements TransportService {
  final _inbound = StreamController<String>.broadcast(sync: true);
  final _connection = StreamController<bool>.broadcast();
  final _errors = StreamController<TransportFailure>.broadcast();

  /// Lines and real-time bytes the app sent, in order.
  final List<Object> sent = [];

  bool _connected = false;

  void controllerSays(String message) => _inbound.add(message);

  @override
  Stream<String> get messageStream => _inbound.stream;

  @override
  Stream<bool> get connectionStateStream => _connection.stream;

  @override
  Stream<TransportFailure> get errorStream => _errors.stream;

  @override
  bool get isConnected => _connected;

  @override
  String get currentUrl => scriptedLinkUrl;

  @override
  Future<void> connect(String url) async {
    _connected = true;
    _connection.add(true);
  }

  @override
  Future<void> disconnect() async => _connected = false;

  @override
  void sendMessage(String message) => sent.add(message.trimRight());

  @override
  void sendRawBytes(List<int> bytes) => sent.addAll(bytes);

  @override
  void dispose() {
    unawaited(_inbound.close());
    unawaited(_connection.close());
    unawaited(_errors.close());
  }
}

/// Frames lines as grblHAL's protocol does, and passes inbound messages on.
class ScriptedProtocol implements ProtocolService {
  ScriptedProtocol(this._wire);

  final ScriptedWire _wire;
  final _messages = StreamController<String>.broadcast(sync: true);
  StreamSubscription<String>? _subscription;

  @override
  Stream<String> get messageStream => _messages.stream;

  @override
  int get defaultPollingIntervalMs => 8;

  @override
  String? processRawMessage(String rawMessage) {
    _messages.add(rawMessage);

    return null;
  }

  @override
  String formatCommand(String command) => '$command$_terminator';

  @override
  List<int> formatRawBytesCommand(List<int> bytes) => bytes;

  @override
  void start() =>
      _subscription ??= _wire.messageStream.listen(processRawMessage);

  @override
  void stop() {
    unawaited(_subscription?.cancel());
    _subscription = null;
  }

  @override
  void reset() {}

  @override
  void dispose() {
    stop();
    unawaited(_messages.close());
  }
}

/// A link with the real communication repository and message plane over
/// a [ScriptedWire]: a grblHAL controller, or a LinuxCNC bridge.
class ScriptedLink {
  ScriptedLink._(this.wire, this.connection, this.communication, this.router);

  /// Opens the link, connected to an idle controller of [backend].
  static Future<ScriptedLink> open({
    ControllerBackend backend = ControllerBackend.grblHal,
  }) async {
    final wire = ScriptedWire();
    final connection = FakeConnectionStateProvider();
    final router = GrblOriginRouter(
      openLinkGeneration: () => connection.openLinkGeneration,
    );
    final coordination = CommunicationCoordinationService(
      transportService: wire,
      protocolService: ScriptedProtocol(wire),
    );
    final sessions = backendSessions(link: () => connection, router: router);
    final communication = CommunicationRepositoryImpl(
      coordinationService: coordination,
      connectionStateProvider: connection,
      messagePlane: SessionMessagePlane(sessions: sessions),
      sessions: sessions,
    );
    await coordination.connect(scriptedLinkUrl);
    connection.emit(
      CncConnected(
        url: scriptedLinkUrl,
        machineStatus: MachineStatus.idle,
        backend: backend,
      ),
    );

    return ScriptedLink._(wire, connection, communication, router);
  }

  final ScriptedWire wire;
  final FakeConnectionStateProvider connection;
  final CommunicationRepositoryImpl communication;

  /// The record of outbound lines the message plane reads.
  final GrblOriginRouter router;

  /// The lines the app sent, real-time bytes left out.
  Iterable<String> get lines => wire.sent.whereType<String>();

  Future<void> close() async {
    communication.dispose();
    await connection.close();
  }
}
