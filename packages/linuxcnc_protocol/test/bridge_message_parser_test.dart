/// @spec §spec:wire-protocol — bridge frames parse into generated wire types; frames
/// that are not bridge messages parse to null so connection routing
/// can treat them as "not this backend".
library;

import 'dart:convert';

import 'package:linuxcnc_protocol/linuxcnc_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('LinuxCncMessageParser', () {
    test('parses hello', () {
      final message = LinuxCncMessageParser.parse(
        jsonEncode({
          'type': 'hello',
          'server': 'linuxcnc-ws',
          'server_version': '0.1.0',
          'linuxcnc_version': '2.9.8',
          'protocol_versions': [1],
        }),
      );

      expect(
        message,
        BridgeHello(
          type: 'hello',
          server: 'linuxcnc-ws',
          serverVersion: '0.1.0',
          linuxcncVersion: '2.9.8',
          protocolVersions: [1],
        ),
      );
    });

    test('parses version_selected', () {
      final message = LinuxCncMessageParser.parse(
        jsonEncode({'type': 'version_selected', 'protocol_version': 1}),
      );

      expect(
        message,
        VersionSelected(type: 'version_selected', protocolVersion: 1),
      );
    });

    test('parses command_ack', () {
      final message = LinuxCncMessageParser.parse(
        jsonEncode({'type': 'command_ack', 'command': 'home', 'serial': 42}),
      );

      expect(
        message,
        CommandAck(type: 'command_ack', command: 'home', serial: 42),
      );
    });

    test('parses error with handshake fields', () {
      final message = LinuxCncMessageParser.parse(
        jsonEncode({
          'type': 'error',
          'error': 'unsupported_protocol_version',
          'detail': 'unsupported protocol version: 99',
          'protocol_versions': [1],
        }),
      );

      expect(
        message,
        BridgeError(
          type: 'error',
          error: 'unsupported_protocol_version',
          detail: 'unsupported protocol version: 99',
          protocolVersions: [1],
        ),
      );
    });

    test('parses error without optional fields', () {
      final message = LinuxCncMessageParser.parse(
        jsonEncode({'type': 'error', 'error': 'invalid_json'}),
      );

      expect(message, isA<BridgeError>());
      final error = message! as BridgeError;
      expect(error.error, 'invalid_json');
      expect(error.hasDetail(), isFalse);
      expect(error.protocolVersions, isEmpty);
    });

    test('returns null for malformed JSON', () {
      expect(LinuxCncMessageParser.parse('{not json'), isNull);
    });

    test('returns null for non-object JSON', () {
      expect(LinuxCncMessageParser.parse('[1, 2]'), isNull);
    });

    test('returns null for unknown message type', () {
      expect(
        LinuxCncMessageParser.parse(jsonEncode({'type': 'subscribe'})),
        isNull,
      );
    });

    test('returns null for grblHAL traffic', () {
      // Backend detection feeds every first message through both
      // parsers; grblHAL lines must not look like bridge messages.
      expect(
        LinuxCncMessageParser.parse('<Idle|MPos:0.000,0.000,0.000>'),
        isNull,
      );
      expect(
        LinuxCncMessageParser.parse('GrblHAL 1.1f [\'\$\' for help]'),
        isNull,
      );
    });

    test('returns null for a null list element', () {
      // The protobuf runtime casts a null element instead of rejecting it.
      expect(
        LinuxCncMessageParser.parse(
          jsonEncode({
            'type': 'hello',
            'protocol_versions': [null],
          }),
        ),
        isNull,
      );
    });

    test('returns null for mistyped fields', () {
      expect(
        LinuxCncMessageParser.parse(
          jsonEncode({'type': 'hello', 'protocol_versions': 'not-a-list'}),
        ),
        isNull,
      );
    });

    test('parses hello with absent fields to proto3 defaults', () {
      // Proto3 fields carry no required-ness; the schema documents the
      // shape and the typed boundary surfaces defaults, not nulls.
      final message = LinuxCncMessageParser.parse(
        jsonEncode({'type': 'hello', 'server': 'linuxcnc-ws'}),
      );

      expect(message, isA<BridgeHello>());
      final hello = message! as BridgeHello;
      expect(hello.serverVersion, isEmpty);
      expect(hello.protocolVersions, isEmpty);
    });

    test('ignores unknown fields from a newer bridge', () {
      final message = LinuxCncMessageParser.parse(
        jsonEncode({
          'type': 'version_selected',
          'protocol_version': 1,
          'future_field': true,
        }),
      );

      expect(
        message,
        VersionSelected(type: 'version_selected', protocolVersion: 1),
      );
    });
  });

  group('LinuxCNC native enum constants', () {
    test('exposes native enum values by name', () {
      const taskState = LinuxCncTaskState.on;
      expect(taskState.value, 4);
      expect(LinuxCncTaskState.fromValue(1), LinuxCncTaskState.estop);
      expect(LinuxCncTaskState.fromValue(99), isNull);
      expect(LinuxCncTaskMode.fromValue(2), LinuxCncTaskMode.auto);
      expect(LinuxCncInterpState.fromValue(3), LinuxCncInterpState.paused);
    });

    test('classifies error kinds', () {
      expect(LinuxCncErrorKind.isError(LinuxCncErrorKind.operatorError), true);
      expect(LinuxCncErrorKind.isError(LinuxCncErrorKind.nmlText), false);
    });
  });

  group('BridgeRequests', () {
    test('command omits args when absent', () {
      expect(jsonDecode(BridgeRequests.command('abort')), {
        'type': 'command',
        'name': 'abort',
      });
    });
  });
}
