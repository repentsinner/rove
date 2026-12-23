import 'dart:async';
import 'dart:convert';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:grblhal_protocol/testing.dart' show grblSampleLines;
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart' as lcnc;
import 'package:linuxcnc_protocol/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_infrastructure/testing.dart';
import 'package:test/test.dart';

class _MockTransportService extends Mock implements TransportService {}

/// One backend's side of a new link, as the contract needs to script it.
class LinkOpeningPeer {
  const LinkOpeningPeer({
    required this.backend,
    required this.identifyingMessage,
    required this.handshakeReplies,
    required this.foreignIdentifyingMessage,
    required this.frame,
  });

  final ControllerBackend backend;

  /// The first message an idle controller of this backend identifies
  /// itself with.
  final String identifyingMessage;

  /// What the controller sends after [identifyingMessage] to complete the
  /// handshake.
  final List<String> handshakeReplies;

  /// Another backend's identifying message, as a frame.
  final String foreignIdentifyingMessage;

  /// The frame the transport carries a message of this backend in.
  final String Function(String message) frame;
}

/// Kept short, because a test that awaits a handshake's timeout waits it
/// out in real time.
const Duration _handshakeTimeout = Duration(milliseconds: 100);

/// Frames no controller identifies itself with.
const List<String> _nonIdentifyingFrames = [
  '',
  'ok\r\n',
  'error:9\r\n',
  '<',
  '<\r\n',
  '{',
  '{"type":"status"',
  'not a controller\r\n',
];

/// What the probe and the holder of the link's session may rely on from
/// any backend's driver, whichever backend it serves.
void linkOpeningContract(
  String backendName,
  ControllerBackendDriver Function(TransportService transport) create,
  LinkOpeningPeer peer,
) {
  /// @spec §spec:seam-correctness-testing — one link-opening contract,
  /// run by every backend's driver, its fingerprint and its session.
  group('link opening contract: $backendName', () {
    late ControllerBackendDriver driver;
    late BackendSession session;

    setUp(() {
      final transport = _MockTransportService();
      when(() => transport.sendMessage(any())).thenReturn(null);
      when(() => transport.sendRawBytes(any())).thenReturn(null);
      driver = create(transport);
      session = driver.openSession();
    });

    tearDown(() => session.dispose());

    /// Starts the handshake, then gives the session's framer [messages]
    /// as the transport would carry them.
    Future<BackendHandshakeResult> handshake(List<String> messages) {
      final result = session.performHandshake(timeout: _handshakeTimeout);
      for (final message in messages) {
        session.protocolService.processRawMessage(peer.frame(message));
      }

      return result;
    }

    test('builds sessions of the backend it serves', () {
      expect(driver.backend, peer.backend);
      expect(session.backend, peer.backend);
    });

    test('identifies its own identifying message', () {
      expect(
        driver.fingerprint().read(peer.frame(peer.identifyingMessage)),
        isNotNull,
      );
    });

    test('leaves another backend\'s identifying message unidentified', () {
      expect(driver.fingerprint().read(peer.foreignIdentifyingMessage), isNull);
    });

    test('identifies no frame that identifies no controller', () {
      for (final frame in _nonIdentifyingFrames) {
        expect(driver.fingerprint().read(frame), isNull, reason: frame);
      }
    });

    test('carries the identifying message to the session, whose framer '
        'frames it as that message', () async {
      final identification = driver.fingerprint().read(
        peer.frame(peer.identifyingMessage),
      )!;
      final framed = <String>[];
      final sub = session.protocolService.messageStream.listen(framed.add);

      session.protocolService.processRawMessage(identification.carried);
      await pumpEventQueue();

      expect(framed, [peer.identifyingMessage]);
      await sub.cancel();
    });

    test('reads no device identity from a foreign or empty message', () {
      expect(
        session.deviceInfoFrom(peer.foreignIdentifyingMessage.trim()),
        isNull,
      );
      expect(session.deviceInfoFrom(''), isNull);
    });

    test('a complete handshake connects with the reported status', () async {
      final result = await handshake([
        peer.identifyingMessage,
        ...peer.handshakeReplies,
      ]);

      expect(
        result,
        isA<BackendHandshakeConnected>().having(
          (connected) => connected.machineStatus,
          'machineStatus',
          MachineStatus.idle,
        ),
      );
    });

    // The timeout is long against the turns the test takes to look, so
    // the handshake is still pending when it looks, however slowly the
    // machine runs it.
    test('a stalled handshake stays pending, then fails', () async {
      const stallTimeout = Duration(seconds: 2);
      BackendHandshakeResult? settled;
      final result = session
          .performHandshake(timeout: stallTimeout)
          .then((value) => settled = value);
      session.protocolService.processRawMessage(
        peer.frame(peer.identifyingMessage),
      );
      await pumpEventQueue();

      expect(settled, isNull);

      expect(await result, isA<BackendHandshakeFailed>());
    });

    test('a handshake over unrecognized frames fails', () async {
      final result = session.performHandshake(timeout: _handshakeTimeout);
      _nonIdentifyingFrames.forEach(session.protocolService.processRawMessage);

      expect(await result, isA<BackendHandshakeFailed>());
    });

    /// @spec §spec:backend-detection — a disposed session ends its
    /// handshake, so no attempt waits out a timeout on a closed link.
    test('a session disposed under its handshake ends it at once', () async {
      final ending = driver.openSession();
      final result = ending.performHandshake(
        timeout: const Duration(seconds: 30),
      );
      ending.protocolService.processRawMessage(
        peer.frame(peer.identifyingMessage),
      );

      ending.dispose();

      expect(await result, isA<BackendHandshakeFailed>());
    });
  });
}

String _wire(Object message) => jsonEncode((message as dynamic).toProto3Json());

const int _protocolVersion = 1;

final String _bridgeHello = _wire(
  lcnc.BridgeHello(
    type: 'hello',
    server: 'linuxcnc-ws',
    serverVersion: '0.1.0',
    linuxcncVersion: '2.9.8',
    protocolVersions: [_protocolVersion],
  ),
);

const String _grblIdleStatus = '<Idle|MPos:0.000,0.000,0.000|FS:0,0>';

/// grblHAL ends each line it sends.
String _grblFrame(String line) => '$line\r\n';

/// A bridge message is one frame.
String _bridgeFrame(String message) => message;

void main() {
  setUpAll(() => registerFallbackValue(MessageOrigin.system));

  TestBackends backendsOver(TransportService transport) => TestBackends(
    link: FakeConnectionStateProvider.opened,
    transport: transport,
  );

  linkOpeningContract(
    'grblHAL',
    (transport) => backendsOver(transport).grblHal,
    LinkOpeningPeer(
      backend: ControllerBackend.grblHal,
      identifyingMessage: _grblIdleStatus,
      handshakeReplies: const ['[VER:1.1f.20250131:]', 'ok'],
      foreignIdentifyingMessage: _bridgeFrame(_bridgeHello),
      frame: _grblFrame,
    ),
  );

  linkOpeningContract(
    'LinuxCNC',
    (transport) => backendsOver(transport).linuxCnc,
    LinkOpeningPeer(
      backend: ControllerBackend.linuxCnc,
      identifyingMessage: _bridgeHello,
      handshakeReplies: [
        _wire(
          lcnc.VersionSelected(
            type: 'version_selected',
            protocolVersion: _protocolVersion,
          ),
        ),
        _wire(LinuxCncScenarios.idle()),
      ],
      foreignIdentifyingMessage: _grblFrame(_grblIdleStatus),
      frame: _bridgeFrame,
    ),
  );

  /// @spec §spec:backend-detection — two fingerprints that identify the
  /// same message end a connection in error, so no traffic either
  /// controller sends may be identified by both.
  group('the registered drivers', () {
    final drivers = backendsOver(_MockTransportService()).drivers;

    int identifying(String frame) => drivers.all
        .where((driver) => driver.fingerprint().read(frame) != null)
        .length;

    test('never both identify a line grblHAL sends', () {
      for (final line in grblSampleLines) {
        expect(identifying(_grblFrame(line)), lessThan(2), reason: line);
      }
    });

    test('never both identify a frame the bridge sends', () {
      for (final frame in LinuxCncScenarios.wireFrames()) {
        expect(identifying(frame), lessThan(2), reason: frame);
      }
      expect(identifying(_bridgeHello), 1);
    });
  });
}
