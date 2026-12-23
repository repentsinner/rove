import 'dart:async';
import 'dart:convert';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart';
import 'package:rove_backend_linuxcnc/src/bridge_hal_introspection_service.dart';
import 'package:test/test.dart';

void main() {
  group('BridgeHalIntrospectionService', () {
    late StreamController<String> frames;
    late List<String> sent;

    setUp(() {
      frames = StreamController<String>.broadcast();
      sent = [];
    });

    tearDown(() => frames.close());

    BridgeHalIntrospectionService service({Duration? timeout}) =>
        BridgeHalIntrospectionService(
          send: sent.add,
          incomingFrames: frames.stream,
          timeout: timeout ?? const Duration(seconds: 5),
        );

    test('sends a hal_introspect request and decodes the reply', () async {
      final future = service().enumerate();

      // The request frame is the canonical hal_introspect request.
      expect(sent, [BridgeRequests.halIntrospect()]);

      frames.add(
        _wire(
          HalIntrospectReply(
            type: 'hal_introspect',
            nodes: [
              HalNode(
                name: 'joint.0.pos-fb',
                type: 2,
                direction: 32,
                value: '12.5',
              ),
            ],
          ),
        ),
      );

      final nodes = await future;
      expect(nodes, hasLength(1));
      expect(nodes.single.name, 'joint.0.pos-fb');
      expect(nodes.single.type, IntrospectionType.float);
      expect(nodes.single.direction, IntrospectionDirection.out);
      // The adapter formats a float to the curated coordinate precision.
      expect(nodes.single.value, '12.500');
    });

    test('ignores interleaved status frames before the reply', () async {
      final future = service().enumerate();

      // A status snapshot interleaving on the same stream is not a reply.
      frames.add('{"type":"status","stat":{}}');
      frames.add(
        _wire(
          HalIntrospectReply(
            type: 'hal_introspect',
            nodes: [HalNode(name: 'estop', type: 1, direction: 16, value: '0')],
          ),
        ),
      );

      final nodes = await future;
      expect(nodes.single.name, 'estop');
    });

    test('throws on timeout when no reply arrives', () async {
      final future = service(
        timeout: const Duration(milliseconds: 20),
      ).enumerate();

      await expectLater(future, throwsA(isA<HalIntrospectionException>()));
    });
  });
}

/// The bridge wire form: ProtoJSON text, the same shape
/// [LinuxCncMessageParser] parses.
String _wire(HalIntrospectReply reply) => jsonEncode(reply.toProto3Json());
