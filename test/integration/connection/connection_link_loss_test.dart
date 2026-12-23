import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linuxcnc_protocol/testing.dart';
import 'package:mocktail/mocktail.dart';

import 'package:rove_application/src/blocs/connection/connection_bloc.dart';

import '../../utils/test_mocks.dart';

/// What a controller does with a client that has just connected.
typedef _ControllerScript = void Function(WebSocket client);

/// A loopback WebSocket peer that plays a controller's side of the
/// handshake, and can close the link from its end.
class _LoopbackController {
  _LoopbackController._(this._server);

  final HttpServer _server;
  final List<WebSocket> _clients = [];

  static Future<_LoopbackController> start(_ControllerScript script) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final controller = _LoopbackController._(server);
    server.listen((request) async {
      final client = await WebSocketTransformer.upgrade(request);
      controller._clients.add(client);
      script(client);
    });
    return controller;
  }

  String get url => 'ws://${_server.address.host}:${_server.port}';

  /// Close every open link from the controller's end.
  Future<void> closeLinks() async {
    for (final client in _clients) {
      await client.close();
    }
    _clients.clear();
  }

  Future<void> stop() async {
    await closeLinks();
    await _server.close(force: true);
  }
}

/// Answers the first request with an idle status report and build info,
/// which is the whole grblHAL handshake.
void _grblHalScript(WebSocket client) {
  var answered = false;
  client.listen((_) {
    if (answered) return;
    answered = true;
    client
      ..add('<Idle|MPos:0.000,0.000,0.000>\r\n')
      ..add('[VER:1.1f.20240101:]\r\nok\r\n');
  });
}

/// Greets with a bridge hello, then answers the version choice with an
/// idle snapshot, which is the whole LinuxCNC handshake.
void _linuxCncScript(WebSocket client) {
  client.add(
    '{"type":"hello","server":"linuxcnc-ws",'
    '"server_version":"0.1.0","linuxcnc_version":"2.9.8",'
    '"protocol_versions":[1]}',
  );
  var answered = false;
  client.listen((_) {
    if (answered) return;
    answered = true;
    client
      ..add('{"type":"version_selected","protocol_version":1}')
      ..add(jsonEncode(LinuxCncScenarios.idle().toProto3Json()));
  });
}

/// Opens the grblHAL handshake with a status report, then says nothing:
/// the build-info reply that would finish it never comes.
void _grblHalStalledScript(WebSocket client) {
  var answered = false;
  client.listen((_) {
    if (answered) return;
    answered = true;
    client.add('<Idle|MPos:0.000,0.000,0.000>\r\n');
  });
}

/// Opens the LinuxCNC handshake with a bridge hello, then says nothing:
/// the snapshot that would finish it never comes.
void _linuxCncStalledScript(WebSocket client) {
  client
    ..add(
      '{"type":"hello","server":"linuxcnc-ws",'
      '"server_version":"0.1.0","linuxcnc_version":"2.9.8",'
      '"protocol_versions":[1]}',
    )
    ..listen((_) {});
}

/// Accepts the socket and never identifies itself.
void _silentScript(WebSocket client) => client.listen((_) {});

const Duration _stepTimeout = Duration(seconds: 5);
const Duration _settle = Duration(milliseconds: 100);

/// Long enough that an attempt ending inside [_promptly] was ended by the
/// link, not by a handshake timeout.
const Duration _handshakeTimeout = Duration(seconds: 3);
const Duration _promptly = Duration(seconds: 1);

Matcher _taskWithId(String id) =>
    isA<UserTask>().having((task) => task.id, 'id', id);

/// @spec §spec:derived-state — the transport owns whether the link is
/// open, and the connection state follows it. The bloc, the transport,
/// and the framer are real: a mocked transport cannot close a socket.
void main() {
  setUpAll(RealConnectionStack.registerFallbacks);

  late _LoopbackController controller;
  late RealConnectionStack stack;
  late ConnectionBloc bloc;
  late List<CncConnectionState> states;
  late StreamSubscription<CncConnectionState> statesSub;

  Future<void> start(_ControllerScript script) async {
    controller = await _LoopbackController.start(script);
    stack = RealConnectionStack(handshakeTimeout: _handshakeTimeout);
    bloc = stack.bloc;
    states = [];
    statesSub = bloc.stream.listen(states.add);
  }

  tearDown(() async {
    await statesSub.cancel();
    await stack.dispose();
    stack.transport.dispose();
    await controller.stop();
  });

  for (final (name, backend, script)
      in <(String, ControllerBackend, _ControllerScript)>[
        ('grblHAL', ControllerBackend.grblHal, _grblHalScript),
        ('LinuxCNC', ControllerBackend.linuxCnc, _linuxCncScript),
      ]) {
    group('a $name connection', () {
      setUp(() => start(script));

      Future<void> connect() async {
        final connected = bloc.stream
            .firstWhere((s) => s is CncConnected)
            .timeout(_stepTimeout);
        bloc.add(ConnectRequested(controller.url));
        final state = await connected as CncConnected;
        expect(state.backend, backend);
      }

      test('leaves connected when the controller closes the link', () async {
        await connect();

        final left = bloc.stream
            .firstWhere((s) => s is! CncConnected)
            .timeout(_stepTimeout);
        await controller.closeLinks();

        expect(
          await left,
          const CncDisconnected(reason: ConnectionBloc.linkLostReason),
        );
        expect(stack.transport.isConnected, isFalse);
      });

      test('tells the operator when the controller closes the link', () async {
        await connect();
        final left = bloc.stream
            .firstWhere((s) => s is CncDisconnected)
            .timeout(_stepTimeout);
        await controller.closeLinks();
        await left;

        expect(stack.reportedTasks, [
          _taskWithId(UserTaskIds.communicationDisconnected),
        ]);
      });

      test('connects again after the controller closed the link', () async {
        await connect();
        final left = bloc.stream
            .firstWhere((s) => s is CncDisconnected)
            .timeout(_stepTimeout);
        await controller.closeLinks();
        await left;

        await connect();

        expect(bloc.state, isA<CncConnected>());
      });

      test('a requested disconnect emits disconnected once, with no '
          'task', () async {
        await connect();
        states.clear();

        bloc.add(const DisconnectRequested());
        await bloc.stream
            .firstWhere((s) => s is CncDisconnected)
            .timeout(_stepTimeout);
        // Leave time for a second emission, should the close of the
        // socket be taken for a link loss.
        await Future<void>.delayed(_settle);

        expect(states, [const CncDisconnected()]);
        expect(
          stack.reportedTasks,
          isNot(contains(_taskWithId(UserTaskIds.communicationDisconnected))),
        );
      });
    });
  }

  group('a link that closes during the handshake', () {
    for (final (name, script) in <(String, _ControllerScript)>[
      ('before the controller identifies itself', _silentScript),
      ('part way through the grblHAL handshake', _grblHalStalledScript),
      ('part way through the LinuxCNC handshake', _linuxCncStalledScript),
    ]) {
      test('$name ends the attempt as a transport failure', () async {
        await start(script);
        final probing = bloc.stream
            .firstWhere((s) => s is CncProbing)
            .timeout(_stepTimeout);
        bloc.add(ConnectRequested(controller.url));
        await probing;
        // Let the script's opening messages reach the handshake.
        await Future<void>.delayed(_settle);

        final ended = bloc.stream
            .firstWhere((s) => s is CncConnectionError)
            .timeout(_promptly);
        await controller.closeLinks();

        expect(
          await ended,
          isA<CncConnectionError>().having(
            (s) => s.reason,
            'reason',
            ConnectionErrorReason.transportFailed,
          ),
        );
        expect(states.whereType<CncConnected>(), isEmpty);
      });
    }
  });
}
