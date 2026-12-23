import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart';
import 'package:rove_backend_linuxcnc/src/hal_introspection_adapter.dart';
import 'package:test/test.dart';

void main() {
  group('HalIntrospectionAdapter', () {
    test('decodes a pin: type, direction, value', () {
      final reply = HalIntrospectReply(
        type: 'hal_introspect',
        nodes: [
          HalNode(
            name: 'joint.0.pos-fb',
            type: 2,
            direction: 32,
            value: '12.5',
          ),
        ],
      );

      final nodes = HalIntrospectionAdapter.fromReply(reply);

      expect(nodes, hasLength(1));
      expect(nodes.single.name, 'joint.0.pos-fb');
      expect(nodes.single.type, IntrospectionType.float);
      expect(nodes.single.direction, IntrospectionDirection.out);
      // Floats render at the curated coordinate precision (3 decimals).
      expect(nodes.single.value, '12.500');
    });

    test('formats a float value to the curated coordinate decimals', () {
      final reply = HalIntrospectReply(
        nodes: [
          HalNode(
            name: 'x',
            type: 2,
            direction: 32,
            value: '-786.7749998274526',
          ),
        ],
      );

      final node = HalIntrospectionAdapter.fromReply(reply).single;

      expect(node.value, '-786.775');
    });

    test('leaves a non-float value verbatim', () {
      final reply = HalIntrospectReply(
        nodes: [
          HalNode(name: 'b', type: 1, direction: 16, value: 'TRUE'),
          HalNode(name: 's', type: 3, direction: 16, value: '4285788'),
        ],
      );

      final values = HalIntrospectionAdapter.fromReply(
        reply,
      ).map((n) => n.value).toList();

      expect(values, ['TRUE', '4285788']);
    });

    test('decodes all HAL types', () {
      final reply = HalIntrospectReply(
        nodes: [
          HalNode(name: 'a', type: 1, direction: 16, value: 'TRUE'),
          HalNode(name: 'b', type: 2, direction: 16, value: '0.0'),
          HalNode(name: 'c', type: 3, direction: 16, value: '0'),
          HalNode(name: 'd', type: 4, direction: 16, value: '0'),
          HalNode(name: 'e', type: 99, direction: 16, value: '0'),
        ],
      );

      final types = HalIntrospectionAdapter.fromReply(
        reply,
      ).map((n) => n.type).toList();

      expect(types, [
        IntrospectionType.bit,
        IntrospectionType.float,
        IntrospectionType.s32,
        IntrospectionType.u32,
        IntrospectionType.unknown,
      ]);
    });

    test('decodes pin and parameter directions', () {
      final reply = HalIntrospectReply(
        nodes: [
          HalNode(name: 'in', type: 1, direction: 16, value: '0'),
          HalNode(name: 'out', type: 1, direction: 32, value: '0'),
          HalNode(name: 'io', type: 1, direction: 48, value: '0'),
          // Parameters: RO observed as out, RW observed as io.
          HalNode(name: 'ro', direction: 64, value: '0'),
          HalNode(name: 'rw', direction: 192, value: '0'),
        ],
      );

      final dirs = HalIntrospectionAdapter.fromReply(
        reply,
      ).map((n) => n.direction).toList();

      expect(dirs, [
        IntrospectionDirection.in_,
        IntrospectionDirection.out,
        IntrospectionDirection.io,
        IntrospectionDirection.out,
        IntrospectionDirection.io,
      ]);
    });

    test('a signal without a direction decodes to unknown', () {
      // The bridge omits `direction` for signals (they carry a driver,
      // not a direction); `hasDirection()` is false on the wire.
      final reply = HalIntrospectReply(
        nodes: [HalNode(name: 'spindle-speed', type: 2, value: '0.0')],
      );

      final node = HalIntrospectionAdapter.fromReply(reply).single;

      expect(node.direction, IntrospectionDirection.unknown);
      expect(node.type, IntrospectionType.float);
    });

    test('preserves bridge order across kinds', () {
      final reply = HalIntrospectReply(
        nodes: [
          HalNode(name: 'p', type: 1, direction: 16, value: '0'),
          HalNode(name: 's', type: 1, value: '0'),
          HalNode(name: 'm', direction: 64, value: '0'),
        ],
      );

      final names = HalIntrospectionAdapter.fromReply(
        reply,
      ).map((n) => n.name).toList();

      expect(names, ['p', 's', 'm']);
    });

    test('carries the kind verbatim from the wire, not re-inferred', () {
      final reply = HalIntrospectReply(
        nodes: [
          HalNode(name: 'p', type: 1, direction: 16, value: '0', kind: 'pin'),
          HalNode(name: 's', type: 1, value: '0', kind: 'signal'),
          HalNode(name: 'm', direction: 64, value: '0', kind: 'param'),
        ],
      );

      final kinds = HalIntrospectionAdapter.fromReply(
        reply,
      ).map((n) => n.kind).toList();

      expect(kinds, [
        IntrospectionKind.pin,
        IntrospectionKind.signal,
        IntrospectionKind.param,
      ]);
    });

    test('an unknown or empty kind falls back to pin (grblHAL fill)', () {
      final reply = HalIntrospectReply(
        nodes: [
          HalNode(name: 'a', type: 1, direction: 16, value: '0'),
          HalNode(name: 'b', type: 1, direction: 16, value: '0', kind: 'wat'),
        ],
      );

      final kinds = HalIntrospectionAdapter.fromReply(
        reply,
      ).map((n) => n.kind).toList();

      expect(kinds, [IntrospectionKind.pin, IntrospectionKind.pin]);
    });
  });
}
