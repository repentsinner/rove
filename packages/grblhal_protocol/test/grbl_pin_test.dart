import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:test/test.dart';

/// The operator's actual `$pins` reply, used verbatim as the parser fixture.
const _pinsReply = '''
[PIN:PB12,Emergency stop]
[PIN:PC4,Probe]
[PIN:PC15,Toolsetter]
[PIN:PB5,X limit min]
[PIN:PA15,X home]
[PIN:PB9,Y limit min]
[PIN:PA1,Y home]
[PIN:PC13,Z limit min]
[PIN:PA2,Z home]
[PIN:PD12,Aux in 0,P0]
[PIN:PD13,Aux in 1,P1]
[PIN:PD14,Aux in 2,P2]
[PIN:PE1,Aux in 4,P3]
[PIN:PE0,Aux in 5,P4]
[PIN:PC11,Aux in 6,P5]
[PIN:PD15,Aux in 7,P6]
[PIN:PB8,Aux in 8,P7]
[PIN:PD7,Aux in 9,P8]
[PIN:PB3,Aux in 10,P9]
[PIN:PD2,Aux in 12,P10]
[PIN:PA0,Aux analog in 0,E0]
[PIN:PE2,X step]
[PIN:PE3,Y step]''';

void main() {
  group('GrblPin.tryParse', () {
    test('parses a role pin with no aux id', () {
      final pin = GrblPin.tryParse('[PIN:PB12,Emergency stop]');
      expect(pin, isNotNull);
      expect(pin!.port, 'PB12');
      expect(pin.description, 'Emergency stop');
      expect(pin.auxId, isNull);
    });

    test('parses a digital aux pin with a P<n> aux id', () {
      final pin = GrblPin.tryParse('[PIN:PD12,Aux in 0,P0]');
      expect(pin!.port, 'PD12');
      expect(pin.description, 'Aux in 0');
      expect(pin.auxId, 'P0');
    });

    test('parses an analog aux pin with an E<n> aux id', () {
      final pin = GrblPin.tryParse('[PIN:PA0,Aux analog in 0,E0]');
      expect(pin!.port, 'PA0');
      expect(pin.description, 'Aux analog in 0');
      expect(pin.auxId, 'E0');
    });

    test('keeps embedded numbers in the description', () {
      // Port index (P3) differs from the description index (4): the
      // description text is preserved verbatim, gaps and all.
      final pin = GrblPin.tryParse('[PIN:PE1,Aux in 4,P3]');
      expect(pin!.description, 'Aux in 4');
      expect(pin.auxId, 'P3');
    });

    test('returns null for non-PIN content', () {
      expect(GrblPin.tryParse('ok'), isNull);
      expect(GrblPin.tryParse('<Idle|MPos:0,0,0>'), isNull);
      expect(GrblPin.tryParse('[PINSTATE:DIN|P0|3|N|I|0]'), isNull);
      expect(GrblPin.tryParse('[MSG:Hello]'), isNull);
    });
  });

  group('GrblPin.parseAll', () {
    late List<GrblPin> pins;

    setUp(() {
      pins = GrblPin.parseAll(_pinsReply.split('\n'));
    });

    test('parses every line of the operator fixture', () {
      expect(pins, hasLength(23));
    });

    test('preserves controller order', () {
      expect(pins.first.description, 'Emergency stop');
      expect(pins.last.description, 'Y step');
    });

    test('captures the role pins', () {
      final byDesc = {for (final p in pins) p.description: p};
      expect(byDesc['Probe']!.port, 'PC4');
      expect(byDesc['Toolsetter']!.port, 'PC15');
      expect(byDesc['X limit min']!.port, 'PB5');
      expect(byDesc['X home']!.port, 'PA15');
      expect(byDesc['X step']!.port, 'PE2');
    });

    test('captures all 11 digital aux ports and the analog one', () {
      final auxIds = pins
          .where((p) => p.auxId != null)
          .map((p) => p.auxId)
          .toList();
      expect(auxIds, hasLength(12));
      expect(auxIds.where((id) => id!.startsWith('P')), hasLength(11));
      expect(auxIds.where((id) => id!.startsWith('E')), hasLength(1));
    });

    test('skips blank and non-PIN lines', () {
      final mixed = GrblPin.parseAll([
        '',
        '[PIN:PB12,Emergency stop]',
        'ok',
        '   ',
      ]);
      expect(mixed, hasLength(1));
    });
  });

  group('GrblPinState.tryParse', () {
    test('parses a digital input state', () {
      final state = GrblPinState.tryParse('[PINSTATE:DIN|P0|3|N|I|1]');
      expect(state, isNotNull);
      expect(state!.type, GrblPinStateType.digitalIn);
      expect(state.portLabel, 'P0');
      expect(state.state, '1');
    });

    test('parses an analog input state', () {
      final state = GrblPinState.tryParse('[PINSTATE:AIN|E0|0|N||512]');
      expect(state!.type, GrblPinStateType.analogIn);
      expect(state.portLabel, 'E0');
      expect(state.state, '512');
    });

    test('preserves an unreadable "?" state', () {
      final state = GrblPinState.tryParse('[PINSTATE:DOUT|P2|5|N|I|?]');
      expect(state!.type, GrblPinStateType.digitalOut);
      expect(state.state, '?');
    });

    test('returns null for non-PINSTATE content', () {
      expect(GrblPinState.tryParse('[PIN:PB12,Emergency stop]'), isNull);
      expect(GrblPinState.tryParse('ok'), isNull);
    });
  });
}
