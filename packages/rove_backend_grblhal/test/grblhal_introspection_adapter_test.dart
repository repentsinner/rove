import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:rove_backend_grblhal/src/grblhal_introspection_adapter.dart';
import 'package:test/test.dart';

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
[PIN:PA0,Aux analog in 0,E0]
[PIN:PE2,X step]
[PIN:PE3,Y step]
[PIN:PA8,Spindle on]
[PIN:PA9,Flood]
[PIN:PA10,Mist]''';

List<GrblPin> get _fixturePins => GrblPin.parseAll(_pinsReply.split('\n'));

Map<String, IntrospectionNode> _byName(List<IntrospectionNode> nodes) => {
  for (final n in nodes) n.name: n,
};

void main() {
  group('GrblHalIntrospectionAdapter.build', () {
    test('empty \$pins falls back to the Pn: input vocabulary', () {
      // Before the $pins reply lands, the section still shows the known
      // live inputs (#734 behaviour) rather than an empty list.
      final nodes = GrblHalIntrospectionAdapter.build(pins: const []);
      expect(
        nodes.map((n) => n.name),
        containsAll(<String>[
          'limit.x',
          'limit.y',
          'limit.z',
          'probe',
          'door',
          'e-stop',
          'control.reset',
          'control.feed-hold',
          'control.cycle-start',
        ]),
      );
      // Every fallback row is a live bit input, inactive without a report.
      for (final n in nodes) {
        expect(n.kind, IntrospectionKind.pin);
        expect(n.type, IntrospectionType.bit);
        expect(n.direction, IntrospectionDirection.in_);
        expect(n.value, '0');
      }
    });

    test('builds the roster from \$pins identity', () {
      final byName = _byName(
        GrblHalIntrospectionAdapter.build(pins: _fixturePins),
      );

      // Roles derived from the descriptions.
      expect(
        byName.keys,
        containsAll(<String>[
          'e-stop',
          'probe',
          'toolsetter',
          'limit.x',
          'limit.y',
          'limit.z',
          'home.x',
          'home.y',
          'home.z',
          'aux.in.0',
          'aux.in.1',
          'aux.analog-in.0',
          'step.x',
          'step.y',
        ]),
      );
    });

    test('rows with a Pn: source read live, the rest are identity-only', () {
      final byName = _byName(
        GrblHalIntrospectionAdapter.build(pins: _fixturePins),
      );

      // Pn:-covered inputs read live '0' when no report / not asserted.
      expect(byName['limit.x']!.value, '0');
      expect(byName['probe']!.value, '0');
      expect(byName['e-stop']!.value, '0');

      // No live source → identity-only (null).
      expect(byName['toolsetter']!.value, isNull);
      expect(byName['home.x']!.value, isNull);
      expect(byName['step.x']!.value, isNull);
      expect(byName['aux.in.0']!.value, isNull);
      expect(byName['aux.analog-in.0']!.value, isNull);
    });

    test('overlays the Pn: field onto the inputs among the \$pins rows', () {
      // X limit, probe, e-stop asserted.
      final pins = PinSignals.fromSignals('XPE');
      final byName = _byName(
        GrblHalIntrospectionAdapter.build(pins: _fixturePins, signals: pins),
      );

      expect(byName['limit.x']!.value, '1');
      expect(byName['probe']!.value, '1');
      expect(byName['e-stop']!.value, '1');
      expect(byName['limit.y']!.value, '0');
      // Identity-only rows are untouched by Pn:.
      expect(byName['home.x']!.value, isNull);
    });

    test('control inputs absent from \$pins still show, from Pn:', () {
      // R reset, H feed-hold, S cycle-start.
      final pins = PinSignals.fromSignals('RHS');
      final byName = _byName(
        GrblHalIntrospectionAdapter.build(pins: _fixturePins, signals: pins),
      );

      expect(byName['control.reset']!.value, '1');
      expect(byName['control.feed-hold']!.value, '1');
      expect(byName['control.cycle-start']!.value, '1');
      expect(byName['door']!.value, '0');
    });

    test('aux rows carry type and direction; analog decodes to analog', () {
      final byName = _byName(
        GrblHalIntrospectionAdapter.build(pins: _fixturePins),
      );

      expect(byName['aux.in.0']!.type, IntrospectionType.bit);
      expect(byName['aux.in.0']!.direction, IntrospectionDirection.in_);
      expect(byName['aux.analog-in.0']!.type, IntrospectionType.analog);
      expect(byName['aux.analog-in.0']!.direction, IntrospectionDirection.in_);
      // Step pins are outputs.
      expect(byName['step.x']!.direction, IntrospectionDirection.out);
    });

    test('\$pinstate live values overlay the aux rows by aux id', () {
      final states = {
        'P0': const GrblPinState(
          type: GrblPinStateType.digitalIn,
          portLabel: 'P0',
          state: '1',
        ),
        'E0': const GrblPinState(
          type: GrblPinStateType.analogIn,
          portLabel: 'E0',
          state: '512',
        ),
      };
      final byName = _byName(
        GrblHalIntrospectionAdapter.build(
          pins: _fixturePins,
          pinStates: states,
        ),
      );

      expect(byName['aux.in.0']!.value, '1');
      expect(byName['aux.analog-in.0']!.value, '512');
      // No state for P1 → stays identity-only.
      expect(byName['aux.in.1']!.value, isNull);
    });

    test('an unreadable "?" aux state stays identity-only', () {
      final states = {
        'P0': const GrblPinState(
          type: GrblPinStateType.digitalIn,
          portLabel: 'P0',
          state: '?',
        ),
      };
      final byName = _byName(
        GrblHalIntrospectionAdapter.build(
          pins: _fixturePins,
          pinStates: states,
        ),
      );
      expect(byName['aux.in.0']!.value, isNull);
    });

    test('\$pinstate overlays live state onto non-aux rows by description', () {
      // grblHAL emits the same description in `$pinstate` as in `$pins`, so
      // a home / probe / output row matches its live value by description.
      final states = {
        'X home': const GrblPinState(
          type: GrblPinStateType.digitalIn,
          portLabel: 'X home',
          state: '1',
        ),
        'Z home': const GrblPinState(
          type: GrblPinStateType.digitalIn,
          portLabel: 'Z home',
          state: '0',
        ),
        'Probe': const GrblPinState(
          type: GrblPinStateType.digitalIn,
          portLabel: 'Probe',
          state: '1',
        ),
        'Flood': const GrblPinState(
          type: GrblPinStateType.digitalOut,
          portLabel: 'Flood',
          state: '1',
        ),
      };
      final byName = _byName(
        GrblHalIntrospectionAdapter.build(
          pins: _fixturePins,
          pinStates: states,
        ),
      );

      // Homes have no `Pn:` source — `$pinstate` is the only live source.
      expect(byName['home.x']!.value, '1');
      expect(byName['home.z']!.value, '0');
      // Probe with no report falls through to its `$pinstate` value.
      expect(byName['probe']!.value, '1');
      // Output overlaid by description.
      expect(byName['coolant.flood']!.value, '1');
      // A row absent from `$pinstate` stays identity-only.
      expect(byName['home.y']!.value, isNull);
      expect(byName['toolsetter']!.value, isNull);
    });

    test('the Pn: fast-path wins over \$pinstate for covered inputs', () {
      // `$pinstate` reports the X limit inactive, but the fresher `Pn:` field
      // reports it asserted. The display-rate `Pn:` value must win.
      final states = {
        'X limit min': const GrblPinState(
          type: GrblPinStateType.digitalIn,
          portLabel: 'X limit min',
          state: '0',
        ),
      };
      final byName = _byName(
        GrblHalIntrospectionAdapter.build(
          pins: _fixturePins,
          signals: PinSignals.fromSignals('X'),
          pinStates: states,
        ),
      );
      expect(byName['limit.x']!.value, '1');
    });

    test('coolant and spindle outputs render as out bits', () {
      final byName = _byName(
        GrblHalIntrospectionAdapter.build(pins: _fixturePins),
      );
      for (final name in const ['coolant.flood', 'coolant.mist', 'spindle']) {
        expect(byName[name]!.direction, IntrospectionDirection.out);
        expect(byName[name]!.type, IntrospectionType.bit);
        // No `$pinstate` reply yet → identity-only.
        expect(byName[name]!.value, isNull);
      }
    });
  });
}
