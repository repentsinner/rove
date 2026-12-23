import 'dart:convert';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart' as lcnc;
import 'package:linuxcnc_protocol/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_backend_linuxcnc/rove_backend_linuxcnc.dart';
import 'package:test/test.dart';

class _MockTransport extends Mock implements TransportService {}

class _MockCommunication extends Mock implements CommunicationRepository {}

Never _unused() => throw StateError('the test reads no part that needs this');

void main() {
  /// @spec §spec:backend-seam — LinuxCNC's driver holds what the app knows
  /// of LinuxCNC before a link exists, and builds its session for a link.
  group('LinuxCncDriver', () {
    late FakeConnectionStateProvider link;
    late LinuxCncDriver driver;

    setUp(() {
      link = FakeConnectionStateProvider.opened();
      driver = LinuxCncDriver(
        transport: _MockTransport(),
        link: () => link,
        communication: _unused,
        sendFrame: (_) => _unused(),
        incomingFrames: _unused,
      );
    });

    test('serves LinuxCNC', () {
      expect(driver.backend, ControllerBackend.linuxCnc);
    });

    /// @spec §spec:backend-detection — the bridge speaks first.
    test('has no prompt to send', () {
      expect(driver.identificationPrompt, isNull);
    });

    /// @spec §spec:backend-detection
    test('builds a fingerprint that identifies the bridge hello and no '
        'plain line', () {
      const hello =
          '{"type":"hello","server":"linuxcnc-ws","server_version":"0.1.0",'
          '"linuxcnc_version":"2.9.8","protocol_versions":[1]}';

      expect(driver.fingerprint().read(hello)?.carried, hello);
      expect(driver.fingerprint().read('ok\r\n'), isNull);
      expect(
        driver.fingerprint().read('<Idle|MPos:0.000,0.000,0.000>\r\n'),
        isNull,
      );
    });

    test('polls at the display rate, known without a link', () {
      link.emit(const CncDisconnected());

      expect(driver.statusPollingIntervalMs, 8);
    });
  });

  /// @spec §spec:backend-detection — a session holds LinuxCNC's objects
  /// for one link, and the next link's session reads no state it held.
  group('LinuxCncSession', () {
    late FakeConnectionStateProvider link;
    late LinuxCncDriver driver;
    late BackendSession session;

    String statusWithUnits() => jsonEncode(
      (LinuxCncScenarios.idle()..stat.linearUnits = 1).toProto3Json(),
    );

    setUp(() {
      link = FakeConnectionStateProvider.opened();
      driver = LinuxCncDriver(
        transport: _MockTransport(),
        link: () => link,
        communication: _unused,
        sendFrame: (_) => _unused(),
        incomingFrames: _unused,
      );
      session = driver.openSession();
    });

    test('serves LinuxCNC, and so does its initializer', () {
      expect(session.backend, ControllerBackend.linuxCnc);
      expect(session.initializer.backend, ControllerBackend.linuxCnc);
    });

    test('frames a request and a reply verbatim', () async {
      final framed = <String>[];
      final subscription = session.protocolService.messageStream.listen(
        framed.add,
      );
      final request = lcnc.BridgeRequests.status();

      expect(session.protocolService.formatCommand(request), request);
      session.protocolService.processRawMessage('{"type":"status"}');
      await pumpEventQueue();

      expect(framed, ['{"type":"status"}']);
      await subscription.cancel();
    });

    /// @spec §spec:derived-state — the units belong to the link the
    /// session was built for.
    test('holds the units its plane reads, for the open link only', () {
      session.messagePlane.inbound(statusWithUnits());
      expect(session.messagePlane.machineUnitsReported, isTrue);

      link.emit(const CncDisconnected());
      expect(session.messagePlane.machineUnitsReported, isNull);
    });

    test('translates for the bridge and answers its link traits', () {
      final wire = session.commandTranslator.translate(
        const StatusRequestCommand(),
      );

      expect(wire, isA<TextWireCommand>());
      expect(session.linkTraits.commandsJog(r'$J=G91 X1 F100'), isFalse);
      expect(session.linkTraits.homedTrailsHomeAnswer, isFalse);
    });

    /// @spec §spec:backend-seam — a seam only some backends implement is
    /// an optional member of the session.
    group('as a controller-paced controller\'s session', () {
      test('has no link motion record, no code tables, no sender and no '
          'check-mode validation', () {
        expect(session.linkMotionRecord, isNull);
        expect(session.alarmErrorMetadata, isNull);
        expect(session.commandStreaming, isNull);
        expect(session.checkModeValidation, isNull);
      });

      test('has an interpreter validation and a program upload, each '
          'built once from the shared services', () {
        final communication = _MockCommunication();
        final supplied = LinuxCncDriver(
          transport: _MockTransport(),
          link: () => link,
          communication: () => communication,
          sendFrame: (_) {},
          incomingFrames: () => const Stream.empty(),
        ).openSession();
        addTearDown(supplied.dispose);

        expect(supplied.interpreterValidation, isNotNull);
        expect(
          supplied.interpreterValidation,
          same(supplied.interpreterValidation),
        );
        expect(supplied.programUpload, isNotNull);
        expect(supplied.programUpload, same(supplied.programUpload));
      });
    });

    test('builds each part once', () {
      expect(session.messagePlane, same(session.messagePlane));
      expect(session.messageParser, same(session.messageParser));
      expect(session.protocolService, same(session.protocolService));
    });

    test('asks for a shared service only when a part that needs it is '
        'read', () {
      session
        ..messagePlane
        ..messageParser
        ..protocolService
        ..initializer;

      expect(() => session.introspection, throwsStateError);
      expect(() => session.programDirectory, throwsStateError);
    });

    /// @spec §spec:backend-detection — the session completes its
    /// backend's handshake over its own framer.
    group('completes the handshake', () {
      const hello =
          '{"type":"hello","server":"linuxcnc-ws","server_version":"0.1.0",'
          '"linuxcnc_version":"2.9.8","protocol_versions":[1]}';

      test('on the messages its framer carries, writing its requests on '
          'its transport', () async {
        final transport = _MockTransport();
        final handshaking = LinuxCncDriver(
          transport: transport,
          link: () => link,
          communication: _unused,
          sendFrame: (_) => _unused(),
          incomingFrames: _unused,
        ).openSession();

        final result = handshaking.performHandshake(
          timeout: const Duration(seconds: 30),
        );
        handshaking.protocolService.processRawMessage(hello);
        await pumpEventQueue();
        verify(
          () => transport.sendMessage(lcnc.BridgeRequests.selectVersion(1)),
        ).called(1);
        handshaking.protocolService
          ..processRawMessage(
            '{"type":"version_selected","protocol_version":1}',
          )
          ..processRawMessage(statusWithUnits());

        expect(
          await result,
          isA<BackendHandshakeConnected>()
              .having((r) => r.commandAccessVerified, 'verified', isTrue)
              .having((r) => r.deviceInfo, 'device info', 'LinuxCNC 2.9.8'),
        );
      });

      test('and ends it at once when the session is disposed', () async {
        final result = session.performHandshake(
          timeout: const Duration(seconds: 30),
        );

        session.dispose();

        expect(
          await result,
          isA<BackendHandshakeFailed>().having(
            (r) => r.reason,
            'reason',
            ConnectionErrorReason.transportFailed,
          ),
        );
      });

      test('reads the device identity off the hello', () {
        expect(session.deviceInfoFrom(hello), 'LinuxCNC 2.9.8');
        expect(session.deviceInfoFrom('{"type":"status"}'), isNull);
      });
    });

    group('and the session of the next link', () {
      test('are built apart, part by part', () {
        final next = driver.openSession();

        expect(next, isNot(same(session)));
        expect(next.protocolService, isNot(same(session.protocolService)));
        expect(next.messagePlane, isNot(same(session.messagePlane)));
        expect(next.messageParser, isNot(same(session.messageParser)));
      });

      /// The link stays open under both sessions, so a fact keyed by the
      /// link alone would be read by the second.
      test('share no units the first one\'s plane read', () {
        session.messagePlane.inbound(statusWithUnits());
        expect(session.messagePlane.machineUnitsReported, isTrue);
        session.dispose();

        final next = driver.openSession();

        expect(next.messagePlane.machineUnitsReported, isNull);
        expect(next.messagePlane.millimetresPerMachineUnit, isNull);
      });
    });

    group('disposed', () {
      test('ends its framer\'s stream and its parser\'s console '
          'stream', () async {
        final framerDone = expectLater(
          session.protocolService.messageStream,
          emitsDone,
        );
        final consoleDone = expectLater(
          session.messageParser.consoleMessages,
          emitsDone,
        );

        session.dispose();

        await framerDone;
        await consoleDone;
      });

      test('builds no part it was never asked for', () {
        var lookups = 0;
        final lazy = LinuxCncDriver(
          transport: _MockTransport(),
          link: () {
            lookups++;
            return link;
          },
          communication: _unused,
          sendFrame: (_) => _unused(),
          incomingFrames: _unused,
        );

        lazy.openSession().dispose();

        expect(lookups, 0);
      });
    });
  });
}
