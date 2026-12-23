import 'dart:async';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:fake_async/fake_async.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_backend_grblhal/src/grblhal_handshake.dart';
import 'package:rove_backend_grblhal/src/outbound_origin_sink.dart';
import 'package:test/test.dart';

class MockTransportService extends Mock implements TransportService {}

class MockProtocolService extends Mock implements ProtocolService {}

class MockOutboundOriginSink extends Mock implements OutboundOriginSink {}

/// @spec §spec:backend-detection — grblHAL's session completes the
/// handshake on a link its fingerprint identified: it validates serial
/// stream ownership (§spec:connection-lifecycle).
void main() {
  late MockTransportService mockTransport;
  late MockProtocolService mockProtocol;
  late MockOutboundOriginSink mockOriginSink;
  late GrblHalHandshake handshake;
  late StreamController<String> messages;

  const shortTimeout = Duration(milliseconds: 100);

  setUpAll(() => registerFallbackValue(MessageOrigin.system));

  setUp(() {
    mockTransport = MockTransportService();
    mockProtocol = MockProtocolService();
    mockOriginSink = MockOutboundOriginSink();
    messages = StreamController<String>();

    when(() => mockProtocol.formatCommand(any())).thenReturn('\$I\n');
    when(() => mockTransport.sendMessage(any())).thenReturn(null);
    when(
      () => mockOriginSink.recordLine(
        any(),
        bytes: any(named: 'bytes'),
        text: any(named: 'text'),
      ),
    ).thenReturn(null);

    handshake = GrblHalHandshake(
      transportService: mockTransport,
      protocolService: mockProtocol,
      originSink: mockOriginSink,
    );
  });

  tearDown(() {
    messages.close();
  });

  /// Runs a handshake on fake time over [script], delivering each message
  /// once the handshake has handled the one before. Returns the result, or
  /// null while the handshake is pending. The timeout fires only when fake
  /// time passes it, so a machine that runs the steps slowly cannot fail
  /// the handshake.
  BackendHandshakeResult? handshakeStepwise(List<String> script) =>
      fakeAsync((async) {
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
        for (final message in script) {
          inbound.add(message);
          async.flushMicrotasks();
        }
        unawaited(inbound.close());

        return settled;
      });

  group('perform', () {
    test(r'Idle status -> sends $I -> verified command access', () {
      final result = handshakeStepwise([
        '<Idle|MPos:0.000,0.000,0.000>',
        '[VER:3.0.0]',
      ]);

      expect(
        result,
        isA<BackendHandshakeConnected>()
            .having((r) => r.machineStatus, 'machineStatus', MachineStatus.idle)
            .having(
              (r) => r.commandAccessVerified,
              'commandAccessVerified',
              isTrue,
            ),
      );
      verify(() => mockTransport.sendMessage(any())).called(1);
    });

    test(r'Run status -> $I refused with error 8 -> connected as running, '
        'because the refusal still proves the stream answers this '
        'client', () {
      final result = handshakeStepwise([
        '<Run|MPos:0.000,0.000,0.000|FS:60,0>',
        'error:8',
      ]);

      expect(
        result,
        isA<BackendHandshakeConnected>()
            .having(
              (r) => r.machineStatus,
              'machineStatus',
              MachineStatus.running,
            )
            .having(
              (r) => r.commandAccessVerified,
              'commandAccessVerified',
              isTrue,
            ),
      );
    });

    test(r'$I probe is tagged system-origin so its reply stays out of the '
        'console (§spec:grblhal-message-routing)', () {
      expect(
        handshakeStepwise(['<Idle|MPos:0.000,0.000,0.000>', '[VER:3.0.0]']),
        isA<BackendHandshakeConnected>(),
      );

      // The handshake sends $I outside the command seam; it must tag the
      // line system-origin so the router silences the [VER:]/[OPT:] reply.
      verify(
        () => mockOriginSink.recordLine(
          MessageOrigin.system,
          bytes: 3,
          text: r'$I',
        ),
      ).called(1);
      verifyNever(
        () => mockOriginSink.recordLine(
          MessageOrigin.operator,
          bytes: any(named: 'bytes'),
          text: any(named: 'text'),
        ),
      );
    });

    test(r'Alarm status -> connected without $I verify', () async {
      final resultFuture = handshake.perform(
        messages.stream,
        timeout: shortTimeout,
      );

      messages.add('<Alarm|MPos:0.000,0.000,0.000>');

      final result = await resultFuture;
      expect(
        result,
        isA<BackendHandshakeConnected>()
            .having(
              (r) => r.machineStatus,
              'machineStatus',
              MachineStatus.alarm,
            )
            .having(
              (r) => r.commandAccessVerified,
              'commandAccessVerified',
              isFalse,
            ),
      );
      verifyNever(() => mockTransport.sendMessage(any()));
      // No $I sent → no line tagged.
      verifyNever(
        () => mockOriginSink.recordLine(
          any(),
          bytes: any(named: 'bytes'),
          text: any(named: 'text'),
        ),
      );
    });

    test(r'Hold status -> connected without $I verify', () async {
      final resultFuture = handshake.perform(
        messages.stream,
        timeout: shortTimeout,
      );

      messages.add('<Hold|MPos:0.000,0.000,0.000>');

      final result = await resultFuture;
      expect(
        result,
        isA<BackendHandshakeConnected>().having(
          (r) => r.machineStatus,
          'machineStatus',
          MachineStatus.hold,
        ),
      );
      verifyNever(() => mockTransport.sendMessage(any()));
    });

    test('banner only, no status report -> failed(anotherSender)', () async {
      final resultFuture = handshake.perform(
        messages.stream,
        timeout: shortTimeout,
      );

      messages.add("GrblHAL 1.1f ['\$' for help]");

      final result = await resultFuture;
      expect(
        result,
        isA<BackendHandshakeFailed>().having(
          (r) => r.reason,
          'reason',
          ConnectionErrorReason.anotherSender,
        ),
      );
    });

    test(r'status ok but no $I response -> failed(anotherSender)', () async {
      final resultFuture = handshake.perform(
        messages.stream,
        timeout: shortTimeout,
      );

      messages.add('<Idle|MPos:0.000,0.000,0.000>');

      final result = await resultFuture;
      expect(
        result,
        isA<BackendHandshakeFailed>().having(
          (r) => r.reason,
          'reason',
          ConnectionErrorReason.anotherSender,
        ),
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

    messages.add('<Idle|MPos:0.000,0.000,0.000>');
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
    test('extracts identity from firmware identification messages', () {
      expect(
        GrblHalHandshake.deviceInfoFrom("GrblHAL 1.1f ['\$' for help]"),
        isNotNull,
      );
    });

    test('returns null for non-identifying messages', () {
      expect(GrblHalHandshake.deviceInfoFrom('ok'), isNull);
      expect(GrblHalHandshake.deviceInfoFrom('<Idle|MPos:0,0,0>'), isNull);
    });
  });
}
