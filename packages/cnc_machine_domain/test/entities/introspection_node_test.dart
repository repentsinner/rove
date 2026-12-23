import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

void main() {
  group('formatHalDisplayValue', () {
    test('rounds a float to the curated coordinate decimals', () {
      expect(
        formatHalDisplayValue('-786.7749998274526', isFloat: true),
        '-786.775',
      );
    });

    test('pads an exact float to the fixed decimals', () {
      expect(formatHalDisplayValue('0.0', isFloat: true), '0.000');
    });

    test('leaves a non-float value untouched', () {
      expect(formatHalDisplayValue('True', isFloat: false), 'True');
      expect(formatHalDisplayValue('4285788', isFloat: false), '4285788');
    });

    test('leaves an unparseable float untouched', () {
      expect(formatHalDisplayValue('n/a', isFloat: true), 'n/a');
    });

    test('uses three decimals, matching the curated coordinate rows', () {
      expect(halFloatDisplayDecimals, 3);
    });
  });

  group('IntrospectionNode.typeDirection', () {
    test('returns direction then type, in_ as "in"', () {
      const node = IntrospectionNode(
        name: 'joint.0.pos-fb',
        kind: IntrospectionKind.pin,
        type: IntrospectionType.float,
        direction: IntrospectionDirection.in_,
        value: '1.0',
      );
      expect(node.typeDirection, (direction: 'in', type: 'float'));
    });

    test('returns bidirectional direction as "io"', () {
      const node = IntrospectionNode(
        name: 'aux.dio.0',
        kind: IntrospectionKind.pin,
        type: IntrospectionType.bit,
        direction: IntrospectionDirection.io,
      );
      expect(node.typeDirection, (direction: 'io', type: 'bit'));
    });

    test('returns out direction verbatim', () {
      const node = IntrospectionNode(
        name: 'estop-out',
        kind: IntrospectionKind.signal,
        type: IntrospectionType.bit,
        direction: IntrospectionDirection.out,
        value: 'False',
      );
      expect(node.typeDirection, (direction: 'out', type: 'bit'));
    });

    test('returns unknown type and direction verbatim', () {
      const node = IntrospectionNode(
        name: 'mystery',
        kind: IntrospectionKind.param,
        type: IntrospectionType.unknown,
        direction: IntrospectionDirection.unknown,
      );
      expect(node.typeDirection, (direction: 'unknown', type: 'unknown'));
    });
  });
}
