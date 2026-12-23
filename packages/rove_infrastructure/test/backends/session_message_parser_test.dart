import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    hide MachineConfiguration, Result;
import 'package:cnc_machine_domain/testing.dart';
import 'package:rove_infrastructure/src/backends/controller_backend_drivers.dart';
import 'package:rove_infrastructure/src/backends/link_session_holder.dart';
import 'package:rove_infrastructure/src/backends/session_message_parser.dart';
import 'package:rove_infrastructure/testing.dart';
import 'package:test/test.dart';

/// A parser that records what it was handed and reports nothing. A test
/// writes its console messages.
class _RecordingParser implements BackendMessageParser {
  final List<String> parsed = [];
  // The test's tear-down closes it.
  // ignore: close_sinks
  final StreamController<ConsoleMessage> console =
      StreamController<ConsoleMessage>.broadcast();

  @override
  List<MachineUpdate> parse(ControllerMessage message) {
    parsed.add(message.content);
    return const [];
  }

  @override
  Stream<ConsoleMessage> get consoleMessages => console.stream;
}

ControllerMessage _message(String content) =>
    ControllerMessage(content: content, type: ControllerMessageType.other);

void main() {
  /// @spec §spec:backend-seam, §spec:backend-detection — the parser the
  /// distributor holds outlives every link, and hands each message to the
  /// parser of the open link's session.
  group('SessionMessageParser', () {
    late _RecordingParser grblHal;
    late _RecordingParser linuxCnc;
    late LinkSessionHolder sessions;
    late SessionMessageParser parser;

    setUp(() {
      grblHal = _RecordingParser();
      linuxCnc = _RecordingParser();
      sessions = LinkSessionHolder(
        drivers: ControllerBackendDrivers([
          StubControllerBackendDriver(
            ControllerBackend.grblHal,
            messageParser: grblHal,
          ),
          StubControllerBackendDriver(
            ControllerBackend.linuxCnc,
            messageParser: linuxCnc,
          ),
        ]),
        transport: const AbsentTransport(),
      );
      parser = SessionMessageParser(sessions);
      addTearDown(() async {
        parser.dispose();
        await grblHal.console.close();
        await linuxCnc.console.close();
      });
    });

    test('hands every message to the parser of the open link\'s session, '
        'whatever the message holds', () {
      sessions.adopt(ControllerBackend.linuxCnc);

      parser
        ..parse(_message('ok'))
        ..parse(_message('{"type":"status"}'));

      expect(linuxCnc.parsed, ['ok', '{"type":"status"}']);
      expect(grblHal.parsed, isEmpty);
    });

    test('hands a message to a session that is still in its '
        'handshake', () {
      sessions.adopt(ControllerBackend.grblHal, connected: false);

      parser.parse(_message('<Idle|MPos:0.000,0.000,0.000>'));

      expect(grblHal.parsed, ['<Idle|MPos:0.000,0.000,0.000>']);
    });

    /// @spec §spec:backend-detection — with no session the port behaves
    /// as on a closed link.
    test('distributes nothing with no link open', () {
      expect(parser.parse(_message('ok')), isEmpty);
      expect(parser.parse(_message('{"type":"status"}')), isEmpty);

      expect(grblHal.parsed, isEmpty);
      expect(linuxCnc.parsed, isEmpty);
    });

    test('hands a message to no parser once the link has closed', () {
      sessions
        ..adopt(ControllerBackend.grblHal)
        ..close();

      expect(parser.parse(_message('ok')), isEmpty);
      expect(grblHal.parsed, isEmpty);
    });

    /// @spec §spec:mdi-console
    group('carries on its one console stream', () {
      final line = ConsoleMessage.fromMachine('error:20');

      test('what the open link\'s parser writes', () async {
        final shown = <ConsoleMessage>[];
        final sub = parser.consoleMessages.listen(shown.add);
        sessions.adopt(ControllerBackend.grblHal);

        grblHal.console.add(line);
        await pumpEventQueue();

        expect(shown, [line]);
        await sub.cancel();
      });

      test('what a parser wrote just before its link closed', () async {
        final shown = <ConsoleMessage>[];
        final sub = parser.consoleMessages.listen(shown.add);
        sessions.adopt(ControllerBackend.grblHal);

        grblHal.console.add(line);
        sessions.close();
        await pumpEventQueue();

        expect(shown, [line]);
        await sub.cancel();
      });

      test('nothing a parser writes after its link closed', () async {
        final shown = <ConsoleMessage>[];
        final sub = parser.consoleMessages.listen(shown.add);
        sessions
          ..adopt(ControllerBackend.grblHal)
          ..close();
        await pumpEventQueue();

        grblHal.console.add(line);
        await pumpEventQueue();

        expect(shown, isEmpty);
        await sub.cancel();
      });

      test('each message once, on a link after the first', () async {
        final shown = <ConsoleMessage>[];
        final sub = parser.consoleMessages.listen(shown.add);
        sessions
          ..adopt(ControllerBackend.grblHal)
          ..close()
          ..adopt(ControllerBackend.grblHal);
        await pumpEventQueue();

        grblHal.console.add(line);
        await pumpEventQueue();

        expect(shown, [line]);
        await sub.cancel();
      });
    });
  });
}
