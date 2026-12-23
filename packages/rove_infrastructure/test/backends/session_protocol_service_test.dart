import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart' as lcnc;
import 'package:rove_infrastructure/src/backends/controller_backend_drivers.dart';
import 'package:rove_infrastructure/src/backends/link_session_holder.dart';
import 'package:rove_infrastructure/src/backends/session_protocol_service.dart';
import 'package:rove_infrastructure/testing.dart';
import 'package:test/test.dart';

/// @spec §spec:backend-seam, §spec:backend-detection — the protocol
/// service the app holds outlives every link. It frames with the framer
/// of the open link's session, and with no session it behaves as on a
/// closed link.
void main() {
  late TestBackends backends;
  late LinkSessionHolder sessions;
  late SessionProtocolService service;

  setUp(() {
    backends = TestBackends(link: FakeConnectionStateProvider.new);
    sessions = backends.linkSessions;
    service = SessionProtocolService(
      drivers: backends.drivers,
      sessions: sessions,
    );
  });

  tearDown(() {
    sessions.dispose();
    service.dispose();
  });

  group('on a grblHAL link', () {
    setUp(() => sessions.adopt(ControllerBackend.grblHal));

    test('reassembles the frames it is handed into lines', () async {
      final emitted = <String>[];
      final sub = service.messageStream.listen(emitted.add);

      service
        ..processRawMessage('<Idle|MPos:0.000,')
        ..processRawMessage('0.000,0.000>\r\nok\r\n');
      await pumpEventQueue();

      expect(emitted, ['<Idle|MPos:0.000,0.000,0.000>', 'ok']);
      await sub.cancel();
    });

    test('ends a command with one line feed', () {
      expect(service.formatCommand(r'$I'), '\$I\n');
    });

    test('reassembles a frame that opens with a brace as a line', () async {
      const braced = '{"type":"status"}';
      final emitted = <String>[];
      final sub = service.messageStream.listen(emitted.add);

      service.processRawMessage(braced);
      await pumpEventQueue();
      expect(emitted, isEmpty, reason: 'a line without its terminator');

      service.processRawMessage('\r\n');
      await pumpEventQueue();
      expect(emitted, [braced]);
      await sub.cancel();
    });

    test('ends a command that opens with a brace with a line feed', () {
      expect(service.formatCommand('{x}'), '{x}\n');
    });

    test('passes real-time bytes through as they came', () {
      expect(service.formatRawBytesCommand([0x87]), [0x87]);
    });
  });

  group('on a LinuxCNC link', () {
    setUp(() => sessions.adopt(ControllerBackend.linuxCnc));

    test('passes a bridge frame through verbatim, with no line end '
        'needed', () async {
      final emitted = <String>[];
      final sub = service.messageStream.listen(emitted.add);
      const hello =
          '{"type":"hello","server":"linuxcnc-ws","server_version":"0.1.0",'
          '"linuxcnc_version":"2.9.8","protocol_versions":[1]}';

      service.processRawMessage(hello);
      await pumpEventQueue();

      expect(emitted, [hello]);
      await sub.cancel();
    });

    test('passes a plain line through as a frame', () async {
      final emitted = <String>[];
      final sub = service.messageStream.listen(emitted.add);

      service.processRawMessage('ok');
      await pumpEventQueue();

      expect(emitted, ['ok']);
      expect(service.formatCommand('ok'), 'ok');
      await sub.cancel();
    });

    test('passes a bridge request through unmodified', () {
      final status = lcnc.BridgeRequests.status();

      expect(service.formatCommand(status), status);
    });
  });

  group('polling configuration', () {
    test('paces at the shortest interval a driver asks for', () {
      final paced = SessionProtocolService(
        drivers: ControllerBackendDrivers([
          StubControllerBackendDriver(
            ControllerBackend.grblHal,
            statusPollingIntervalMs: 20,
          ),
          StubControllerBackendDriver(
            ControllerBackend.linuxCnc,
            statusPollingIntervalMs: 12,
          ),
        ]),
        sessions: sessions,
      );
      addTearDown(paced.dispose);

      expect(paced.defaultPollingIntervalMs, 12);
    });

    test('is known with no link open, at the shared display-rate '
        'interval', () {
      expect(sessions.session, isNull);
      expect(service.defaultPollingIntervalMs, 8);
      expect(
        backends.linuxCnc.statusPollingIntervalMs,
        backends.grblHal.statusPollingIntervalMs,
        reason:
            'both backends share the §spec:bridge-daemon display-rate target',
      );
    });
  });

  /// @spec §spec:backend-detection — while no session exists the port
  /// behaves as on a closed link: it delivers no message and refuses
  /// commands.
  group('with no link open', () {
    test('drops a frame', () async {
      final emitted = <String>[];
      final sub = service.messageStream.listen(emitted.add);

      service
        ..processRawMessage('<Idle|MPos:0.000,0.000,0.000>\r\n')
        ..processRawMessage('{"type":"status"}');
      await pumpEventQueue();

      expect(emitted, isEmpty);
      expect(sessions.session, isNull);
      await sub.cancel();
    });

    test('refuses to frame a command or real-time bytes', () {
      expect(
        () => service.formatCommand(r'$I'),
        throwsA(isA<ProtocolException>()),
      );
      expect(
        () => service.formatRawBytesCommand([0x18]),
        throwsA(isA<ProtocolException>()),
      );
    });

    test('starting, stopping and resetting do nothing', () {
      service
        ..start()
        ..stop()
        ..reset();

      expect(sessions.session, isNull);
    });
  });

  /// @spec §spec:backend-detection — a session is disposed when its link
  /// closes, and the next link reads no state it held.
  group('when the link closes', () {
    test('the next link\'s framer holds no fragment of a line the closed '
        'link left unfinished', () async {
      final emitted = <String>[];
      final sub = service.messageStream.listen(emitted.add);
      sessions.adopt(ControllerBackend.grblHal);
      service.processRawMessage('<Idle|MPos:0.000');

      sessions
        ..close()
        ..adopt(ControllerBackend.grblHal);
      service.processRawMessage('ok\r\n');
      await pumpEventQueue();

      expect(emitted, ['ok']);
      await sub.cancel();
    });

    test('drops a frame that arrives afterwards, and refuses a '
        'command', () async {
      final emitted = <String>[];
      final sub = service.messageStream.listen(emitted.add);
      sessions.adopt(ControllerBackend.grblHal);
      service.processRawMessage('ok\r\n');
      await pumpEventQueue();
      expect(emitted, ['ok']);

      sessions.close();
      service.processRawMessage('ok\r\n');
      await pumpEventQueue();

      expect(emitted, ['ok']);
      expect(
        () => service.formatCommand(r'$I'),
        throwsA(isA<ProtocolException>()),
      );
      await sub.cancel();
    });

    test('forwards the messages of the next link\'s session, whichever '
        'backend holds it', () async {
      final emitted = <String>[];
      final sub = service.messageStream.listen(emitted.add);
      sessions.adopt(ControllerBackend.grblHal);
      service.processRawMessage('ok\r\n');
      await pumpEventQueue();

      sessions
        ..close()
        ..adopt(ControllerBackend.linuxCnc);
      service.processRawMessage('{"type":"status"}');
      await pumpEventQueue();

      expect(emitted, ['ok', '{"type":"status"}']);
      await sub.cancel();
    });

    test('a stop does not end the link\'s session: the owner of the '
        'connection closes it', () {
      final session = sessions.adopt(ControllerBackend.grblHal);

      service.stop();

      expect(sessions.session, same(session));
    });
  });
}
