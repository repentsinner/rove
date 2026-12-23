import 'dart:async';
import 'dart:convert';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:fake_async/fake_async.dart';
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart' as lcnc;
import 'package:linuxcnc_protocol/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_backend_linuxcnc/src/linuxcnc_fingerprint.dart';
import 'package:rove_backend_linuxcnc/src/linuxcnc_handshake.dart';
import 'package:test/test.dart';

class MockTransportService extends Mock implements TransportService {}

String _wire(Object message) => jsonEncode((message as dynamic).toProto3Json());

String _hello({List<int> versions = const [1]}) => _wire(
  lcnc.BridgeHello(
    type: 'hello',
    server: 'linuxcnc-ws',
    serverVersion: '0.1.0',
    linuxcncVersion: '2.9.8',
    protocolVersions: versions,
  ),
);

/// @spec §spec:backend-detection — LinuxCNC's fingerprint identifies the
/// bridge from its hello (a JSON `{` text frame). Its session's handshake
/// selects a protocol version (§spec:wire-protocol, a mismatch fails
/// loudly), and connects on a first live snapshot.
void main() {
  late MockTransportService mockTransport;
  late LinuxCncHandshake handshake;
  late StreamController<String> messages;
  late List<String> sent;

  const shortTimeout = Duration(milliseconds: 100);

  setUp(() {
    mockTransport = MockTransportService();
    messages = StreamController<String>();
    sent = [];
    when(() => mockTransport.sendMessage(any())).thenAnswer((invocation) {
      sent.add(invocation.positionalArguments.single as String);
    });
    handshake = LinuxCncHandshake(transportService: mockTransport);
  });

  tearDown(() {
    messages.close();
  });

  group('the fingerprint (§spec:backend-detection)', () {
    const fingerprint = LinuxCncFingerprint();

    test('identifies the bridge hello, and carries it as it came', () {
      final identification = fingerprint.read(_hello());

      expect(identification?.carried, _hello());
    });

    test('identifies a hello with white space around it', () {
      expect(fingerprint.read(' ${_hello()}\n'), isNotNull);
    });

    test('ignores grblHAL traffic and the bridge\'s other frames', () {
      for (final frame in [
        '<Idle|MPos:0.000,0.000,0.000>',
        "GrblHAL 1.1f ['\$' for help]",
        _wire(LinuxCncScenarios.idle()),
        'not json',
        '',
        '{',
      ]) {
        expect(fingerprint.read(frame), isNull, reason: frame);
      }
    });

    test('carries nothing from one frame to the next', () {
      final hello = _hello();
      final cut = hello.length ~/ 2;

      expect(fingerprint.read(hello.substring(0, cut)), isNull);
      expect(fingerprint.read(hello.substring(cut)), isNull);
    });
  });

  group('perform', () {
    // Stepped on fake time, so the handshake times out only when the test
    // lets the timeout pass, not when the machine runs the steps slowly.
    test('hello → select v1 → status request → connected', () {
      final result = fakeAsync((async) {
        // The cancel future is created here, under fake time: the default
        // one belongs to the root zone, which fake time does not drive.
        final inbound = StreamController<String>(
          onCancel: () => Future<void>.value(),
        );
        BackendHandshakeResult? settled;
        unawaited(
          handshake
              .perform(inbound.stream, timeout: shortTimeout)
              .then((value) => settled = value),
        );

        inbound.add(_hello());
        async.flushMicrotasks();
        expect(sent, [lcnc.BridgeRequests.selectVersion(1)]);

        inbound.add(
          _wire(
            lcnc.VersionSelected(type: 'version_selected', protocolVersion: 1),
          ),
        );
        async.flushMicrotasks();
        expect(sent, hasLength(2));
        expect(sent[1], lcnc.BridgeRequests.status());

        inbound.add(_wire(LinuxCncScenarios.idle()));
        async.flushMicrotasks();
        unawaited(inbound.close());

        return settled;
      });

      expect(result, isA<BackendHandshakeConnected>());
      final connected = result! as BackendHandshakeConnected;
      expect(connected.machineStatus, MachineStatus.idle);
      expect(connected.commandAccessVerified, isTrue);
      expect(connected.deviceInfo, 'LinuxCNC 2.9.8');
    });

    test('estop machine connects with alarm status', () async {
      final resultFuture = handshake.perform(
        messages.stream,
        timeout: shortTimeout,
      );

      messages.add(_hello());
      messages.add(
        _wire(
          lcnc.VersionSelected(type: 'version_selected', protocolVersion: 1),
        ),
      );
      messages.add(_wire(LinuxCncScenarios.estop()));

      final result = await resultFuture;
      expect(
        (result as BackendHandshakeConnected).machineStatus,
        MachineStatus.alarm,
      );
    });

    test('a machine at a tool change connects with tool status', () async {
      final resultFuture = handshake.perform(
        messages.stream,
        timeout: shortTimeout,
      );

      messages.add(_hello());
      messages.add(
        _wire(
          lcnc.VersionSelected(type: 'version_selected', protocolVersion: 1),
        ),
      );
      messages.add(_wire(LinuxCncScenarios.toolChange()));

      final result = await resultFuture;
      expect(
        (result as BackendHandshakeConnected).machineStatus,
        MachineStatus.tool,
      );
    });

    test(
      'no common protocol version fails loudly (§spec:wire-protocol)',
      () async {
        final resultFuture = handshake.perform(
          messages.stream,
          timeout: shortTimeout,
        );

        messages.add(_hello(versions: [99]));

        final result = await resultFuture;
        expect(
          (result as BackendHandshakeFailed).reason,
          ConnectionErrorReason.protocolMismatch,
        );
        expect(sent, isEmpty, reason: 'no version selected, nothing sent');
      },
    );

    test('bridge error reply fails the handshake', () async {
      final resultFuture = handshake.perform(
        messages.stream,
        timeout: shortTimeout,
      );

      messages.add(_hello());
      messages.add(
        _wire(
          lcnc.BridgeError(
            type: 'error',
            error: 'unsupported_protocol_version',
            protocolVersions: [99],
          ),
        ),
      );

      final result = await resultFuture;
      expect(
        (result as BackendHandshakeFailed).reason,
        ConnectionErrorReason.protocolMismatch,
      );
    });

    test('stalled handshake times out as noResponse', () async {
      final resultFuture = handshake.perform(
        messages.stream,
        timeout: shortTimeout,
      );

      messages.add(_hello());
      // No version_selected reply.

      final result = await resultFuture;
      expect(
        (result as BackendHandshakeFailed).reason,
        ConnectionErrorReason.noResponse,
      );
    });
  });

  /// @spec §spec:backend-detection — a session that is disposed ends its
  /// handshake.
  test('fails at once as a transport failure when its messages end', () async {
    final result = handshake.perform(
      messages.stream,
      timeout: const Duration(seconds: 30),
    );

    messages.add(_hello());
    await messages.close();

    expect(
      await result,
      isA<BackendHandshakeFailed>().having(
        (r) => r.reason,
        'reason',
        ConnectionErrorReason.transportFailed,
      ),
    );
  });

  group('deviceInfoFrom', () {
    test('hello carries the LinuxCNC version', () {
      expect(LinuxCncHandshake.deviceInfoFrom(_hello()), 'LinuxCNC 2.9.8');
    });

    test('other frames carry none', () {
      expect(
        LinuxCncHandshake.deviceInfoFrom(_wire(LinuxCncScenarios.idle())),
        isNull,
      );
      expect(LinuxCncHandshake.deviceInfoFrom('<Idle>'), isNull);
    });
  });
}
