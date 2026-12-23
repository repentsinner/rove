import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    show ConsoleMessage, ControllerMessage, ControllerMessageType, MachineError;
import 'package:cnc_machine_domain/testing.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart'
    show GrblMessageParser, GrblRealtimeReportParser;
import 'package:rove_backend_grblhal/src/grblhal_backend_parser.dart';
import 'package:test/test.dart';

/// @spec §spec:mdi-console — grbl error enrichment ($EE-sourced descriptions)
/// is one backend's contribution to the neutral console-message stream. The
/// grblHAL backend parser owns the enrichment and emits neutral
/// [ConsoleMessage]s on [GrblHalBackendParser.consoleMessages].
void main() {
  ControllerMessage msg(String content, ControllerMessageType type) =>
      ControllerMessage(content: content, type: type);

  GrblHalBackendParser parserWith(Map<int, MachineError> metadata) =>
      GrblHalBackendParser(
        GrblMessageParser(GrblRealtimeReportParser()),
        FakeAlarmErrorMetadataRepository(metadata),
        link: FakeConnectionStateProvider.opened(),
        pendantMode: () => null,
      );

  group('GrblHalBackendParser console enrichment', () {
    test(
      'formats error message with description when metadata available',
      () async {
        final parser = parserWith({
          20: MachineError(
            code: 20,
            description: 'Unsupported or invalid G-code command',
            detectedAt: DateTime(2024),
          ),
        });
        addTearDown(parser.dispose);

        final emitted = <ConsoleMessage>[];
        final sub = parser.consoleMessages.listen(emitted.add);

        parser.parse(msg('error:20', ControllerMessageType.error));
        await Future<void>.delayed(Duration.zero);
        await sub.cancel();

        expect(emitted, hasLength(1));
        expect(
          emitted.single.value,
          'error:20: Unsupported or invalid G-code command',
        );
      },
    );

    test('keeps raw error message when no metadata available', () async {
      final parser = parserWith({});
      addTearDown(parser.dispose);

      final emitted = <ConsoleMessage>[];
      final sub = parser.consoleMessages.listen(emitted.add);

      parser.parse(msg('error:20', ControllerMessageType.error));
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();

      expect(emitted, hasLength(1));
      expect(emitted.single.value, 'error:20');
    });

    test('emits raw machine line for non-error results', () async {
      final parser = parserWith({});
      addTearDown(parser.dispose);

      final emitted = <ConsoleMessage>[];
      final sub = parser.consoleMessages.listen(emitted.add);

      parser.parse(msg('ok', ControllerMessageType.acknowledgment));
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();

      expect(emitted, hasLength(1));
      expect(emitted.single.value, 'ok');
      expect(emitted.single.isOutgoing, isFalse);
    });
  });
}
