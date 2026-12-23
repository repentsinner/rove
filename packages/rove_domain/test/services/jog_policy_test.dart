import 'package:gcode_core/gcode_core.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// The clamp's margin inside each envelope end, in millimetres.
const _margin = SafetyValidator.defaultSafetyBuffer;

/// The X rate every definition here reports, in mm/min.
const _xRate = 6000.0;

/// An envelope with a different range on each axis, so a decision that
/// reads the wrong axis returns a different number.
final _envelope = WorkEnvelope(
  bounds: BoundingBox(
    minBounds: vm.Vector3(-300, -200, -80),
    maxBounds: vm.Vector3(0, 10, 5),
  ),
);

final _definition = MachineDefinition(
  axisMaxRates: {Axis.x: _xRate, Axis.y: 5000, Axis.z: 1000, Axis.a: 360},
);

/// @spec §spec:jogging, §spec:layered-design — each jog decision is a
/// function of the facts, called here with no bloc constructed.
void main() {
  group('JogDirection.multiplier', () {
    test('signs a distance by the direction', () {
      expect(JogDirection.positive.multiplier, 1.0);
      expect(JogDirection.negative.multiplier, -1.0);
    });
  });

  group('JogPolicy.step', () {
    StepJogVerdict step({
      Axis axis = Axis.x,
      required double distance,
      MachineDefinition? definition,
      bool definitionKnown = true,
      bool? isHomed = true,
      WorkEnvelope? envelope,
      bool envelopeKnown = true,
      Point? machinePosition,
    }) => JogPolicy.step(
      axis: axis,
      distance: distance,
      definition: definitionKnown ? definition ?? _definition : null,
      isHomed: isHomed,
      envelope: envelopeKnown ? envelope ?? _envelope : null,
      machinePosition: machinePosition,
    );

    final inside = Point.xyz(-150, -100, -40);

    test('sends a step that fits, at the axis maximum rate', () {
      expect(
        step(distance: 10, machinePosition: inside),
        StepJogSend(FeedRate.mmPerMin(_xRate)),
      );
      expect(
        step(axis: Axis.z, distance: -10, machinePosition: inside),
        StepJogSend(FeedRate.mmPerMin(1000)),
      );
    });

    // Each row: axis, position on it, distance asked, room the clamp
    // leaves. The clamp stops a margin inside each end.
    final refused = [
      (Axis.x, -5.0, 10.0, 5.0 - _margin),
      (Axis.x, -295.0, -10.0, -(5.0 - _margin)),
      (Axis.y, 5.0, 10.0, 5.0 - _margin),
      (Axis.y, -195.0, -10.0, -(5.0 - _margin)),
      (Axis.z, 0.0, 10.0, 5.0 - _margin),
      (Axis.z, -75.0, -10.0, -(5.0 - _margin)),
      // At or past the end it heads for, the room is nothing.
      (Axis.x, -_margin, 1.0, 0.0),
      (Axis.x, 0.0, 1.0, 0.0),
    ];
    for (final (axis, at, distance, room) in refused) {
      test('refuses a ${axis.name} step of $distance mm from $at whole, '
          'with $room mm of room', () {
        final position = Point.xyz(
          axis == Axis.x ? at : inside.x,
          axis == Axis.y ? at : inside.y,
          axis == Axis.z ? at : inside.z,
        );
        final verdict = step(
          axis: axis,
          distance: distance,
          machinePosition: position,
        );

        expect(
          verdict,
          isA<StepJogPastEnvelope>().having(
            (v) => v.room,
            'room',
            closeTo(room, 1e-9),
          ),
        );
      });
    }

    test('sends a step that ends exactly on the clamped end', () {
      expect(
        step(distance: 4, machinePosition: Point.xyz(-5, -100, -40)),
        isA<StepJogSend>(),
      );
    });

    test('refuses a step a clamp threshold longer than the room', () {
      const over = SafetyValidator.minMovementThreshold;
      expect(
        step(distance: 4 + over, machinePosition: Point.xyz(-5, -100, -40)),
        isA<StepJogPastEnvelope>(),
      );
      expect(
        step(distance: 4 + over / 2, machinePosition: Point.xyz(-5, -100, -40)),
        isA<StepJogSend>(),
      );
    });

    test('refuses a step of the clamp threshold with no room', () {
      expect(
        step(
          distance: SafetyValidator.minMovementThreshold,
          machinePosition: Point.xyz(-_margin, -100, -40),
        ),
        const StepJogPastEnvelope(0),
      );
    });

    test('reads only the asked axis: another axis at its end does not '
        'refuse the step', () {
      expect(
        step(distance: 10, machinePosition: Point.xyz(-150, 10, 5)),
        isA<StepJogSend>(),
      );
    });

    test('refuses a step while the axis rate is unknown', () {
      expect(
        step(distance: 1, definitionKnown: false, machinePosition: inside),
        const StepJogRefused(StepJogRefusal.rateUnknown),
      );
      expect(
        step(
          distance: 1,
          definition: MachineDefinition(axisMaxRates: {Axis.y: 5000}),
          machinePosition: inside,
        ),
        const StepJogRefused(StepJogRefusal.rateUnknown),
      );
    });

    test('the unknown rate outranks the unknown envelope', () {
      expect(
        step(distance: 1, definitionKnown: false, envelopeKnown: false),
        const StepJogRefused(StepJogRefusal.rateUnknown),
      );
    });

    test('refuses a step on a homed machine with no envelope', () {
      expect(
        step(distance: 1, envelopeKnown: false, machinePosition: inside),
        const StepJogRefused(StepJogRefusal.envelopeUnknown),
      );
    });

    // Unknown homing is treated as not homed: the envelope places nothing
    // until the controller reports the machine homed, so the step is sent
    // with no envelope check.
    for (final isHomed in const [false, null]) {
      test('with the homed fact $isHomed, sends a step past the envelope, '
          'and one with no envelope', () {
        final atEnd = Point.xyz(0, 0, 0);
        expect(
          step(distance: 50, isHomed: isHomed, machinePosition: atEnd),
          isA<StepJogSend>(),
        );
        expect(
          step(distance: 50, isHomed: isHomed, envelopeKnown: false),
          isA<StepJogSend>(),
        );
      });
    }

    test('sends a step while the machine position is unknown', () {
      expect(step(distance: 500), isA<StepJogSend>());
    });

    test('sends a step on a rotary axis, which the envelope does not '
        'bound', () {
      expect(
        step(axis: Axis.a, distance: 720, machinePosition: Point.xyz(0, 10, 5)),
        StepJogSend(FeedRate.mmPerMin(360)),
      );
    });
  });

  group('a verdict', () {
    test('equals another of its kind only with the same facts', () {
      final slow = FeedRate.mmPerMin(100);
      final fast = FeedRate.mmPerMin(200);
      expect(StepJogSend(slow), isNot(StepJogSend(fast)));
      expect(const StepJogPastEnvelope(1), isNot(const StepJogPastEnvelope(2)));
      expect(
        HoldJogSend(distance: 1, feedRate: slow),
        isNot(HoldJogSend(distance: 2, feedRate: slow)),
      );
      expect(
        HoldJogSend(distance: 1, feedRate: slow),
        isNot(HoldJogSend(distance: 1, feedRate: fast)),
      );
      expect(
        const StepJogRefused(StepJogRefusal.rateUnknown),
        isNot(const StepJogRefused(StepJogRefusal.envelopeUnknown)),
      );
      expect(
        const HoldJogRefused(HoldJogRefusal.notHomed),
        isNot(const HoldJogRefused(HoldJogRefusal.edgeUnknown)),
      );
      expect(
        const HoldJogRefused(HoldJogRefusal.rateUnknown),
        isNot(const HoldJogAtLimit()),
      );
    });
  });

  group('JogPolicy.envelopeEdgeDistance', () {
    double edge(Axis axis, JogDirection direction, Point position) =>
        JogPolicy.envelopeEdgeDistance(
          axis: axis,
          direction: direction,
          machinePosition: position,
          envelope: _envelope,
        );

    final inside = Point.xyz(-100, -50, -30);

    test('runs to the end the jog heads for, on its own axis', () {
      expect(edge(Axis.x, JogDirection.positive, inside), 100);
      expect(edge(Axis.x, JogDirection.negative, inside), -200);
      expect(edge(Axis.y, JogDirection.positive, inside), 60);
      expect(edge(Axis.y, JogDirection.negative, inside), -150);
      expect(edge(Axis.z, JogDirection.positive, inside), 35);
      expect(edge(Axis.z, JogDirection.negative, inside), -50);
    });

    test('is nothing on the end, and never of the other sign past it', () {
      expect(edge(Axis.x, JogDirection.positive, Point.xyz(0, 0, 0)), 0.0);
      expect(edge(Axis.x, JogDirection.positive, Point.xyz(3, 0, 0)), 0.0);
      expect(edge(Axis.x, JogDirection.negative, Point.xyz(-300, 0, 0)), 0.0);
      expect(edge(Axis.x, JogDirection.negative, Point.xyz(-303, 0, 0)), 0.0);
    });

    test('past one end, still runs to the other', () {
      expect(edge(Axis.x, JogDirection.negative, Point.xyz(3, 0, 0)), -303);
      expect(edge(Axis.x, JogDirection.positive, Point.xyz(-303, 0, 0)), 303);
    });

    test('drops a floating-point residue short of the end', () {
      const residue = JogPolicy.edgeResidue;
      expect(
        edge(Axis.x, JogDirection.positive, Point.xyz(-residue / 2, 0, 0)),
        0.0,
      );
      expect(
        edge(Axis.x, JogDirection.positive, Point.xyz(-residue, 0, 0)),
        residue,
      );
      expect(
        edge(
          Axis.x,
          JogDirection.negative,
          Point.xyz(-300 + residue / 2, 0, 0),
        ),
        0.0,
      );
    });

    // A distance that is not a number has no direction, so the jog has
    // no room rather than an unreadable target.
    test('is nothing when the position is not a number', () {
      final nowhere = Point.xyz(double.nan, 0, 0);
      expect(edge(Axis.x, JogDirection.positive, nowhere), 0.0);
      expect(edge(Axis.x, JogDirection.negative, nowhere), 0.0);
    });

    test('is nothing on a rotary axis', () {
      expect(edge(Axis.a, JogDirection.positive, inside), 0.0);
      expect(edge(Axis.a, JogDirection.negative, inside), 0.0);
    });
  });

  group('JogPolicy.hold', () {
    HoldJogVerdict hold({
      Axis axis = Axis.x,
      JogDirection direction = JogDirection.positive,
      double percent = 0.5,
      bool? isHomed = true,
      bool definitionKnown = true,
      bool envelopeKnown = true,
      Point? machinePosition,
      bool positionKnown = true,
    }) => JogPolicy.hold(
      axis: axis,
      direction: direction,
      percent: percent,
      isHomed: isHomed,
      definition: definitionKnown ? _definition : null,
      envelope: envelopeKnown ? _envelope : null,
      machinePosition: positionKnown
          ? machinePosition ?? Point.xyz(-100, -50, -30)
          : null,
    );

    test('runs to the envelope edge at the percent of the axis rate', () {
      expect(
        hold(),
        HoldJogSend(distance: 100, feedRate: FeedRate.mmPerMin(_xRate * 0.5)),
      );
      expect(
        hold(axis: Axis.z, direction: JogDirection.negative, percent: 1),
        HoldJogSend(distance: -50, feedRate: FeedRate.mmPerMin(1000)),
      );
    });

    test('is at the limit when the edge it heads for leaves no room', () {
      expect(
        hold(machinePosition: Point.xyz(0, -50, -30)),
        const HoldJogAtLimit(),
      );
    });

    for (final isHomed in const [false, null]) {
      test('refuses a machine not known to be homed: homed $isHomed', () {
        expect(
          hold(isHomed: isHomed),
          const HoldJogRefused(HoldJogRefusal.notHomed),
        );
      });
    }

    test('not homed outranks a missing fact', () {
      expect(
        hold(isHomed: false, envelopeKnown: false),
        const HoldJogRefused(HoldJogRefusal.notHomed),
      );
    });

    test('refuses a homed machine with no edge to stop at', () {
      const refusal = HoldJogRefused(HoldJogRefusal.edgeUnknown);
      expect(hold(definitionKnown: false), refusal);
      expect(hold(envelopeKnown: false), refusal);
      expect(hold(positionKnown: false), refusal);
    });

    test('refuses while the axis rate is unknown', () {
      expect(
        hold(axis: Axis.b),
        const HoldJogRefused(HoldJogRefusal.rateUnknown),
      );
    });

    test('a rotary axis with a rate has no edge, so it is at the limit', () {
      expect(hold(axis: Axis.a), const HoldJogAtLimit());
    });
  });

  group('JogPolicy.continuousInput', () {
    test('drives the asked axis by the direction and rests the others', () {
      expect(
        JogPolicy.continuousInput(
          axis: Axis.x,
          direction: JogDirection.positive,
        ),
        (x: 1.0, y: 0.0, z: null),
      );
      expect(
        JogPolicy.continuousInput(
          axis: Axis.y,
          direction: JogDirection.negative,
        ),
        (x: 0.0, y: -1.0, z: null),
      );
      expect(
        JogPolicy.continuousInput(
          axis: Axis.z,
          direction: JogDirection.negative,
        ),
        (x: 0.0, y: 0.0, z: -1.0),
      );
    });

    test('rests every axis for a rotary one', () {
      expect(
        JogPolicy.continuousInput(
          axis: Axis.a,
          direction: JogDirection.positive,
        ),
        (x: 0.0, y: 0.0, z: null),
      );
    });
  });

  group('JogPolicy.droPosition', () {
    final work = Point.xyz(48, 7, 9);
    final machine = Point.xyz(-2, -43, -41);

    double? at(Axis axis, {Point? workPosition, Point? machinePosition}) =>
        JogPolicy.droPosition(
          axis: axis,
          workPosition: workPosition,
          machinePosition: machinePosition,
        );

    test('is the work position on the asked axis', () {
      expect(at(Axis.x, workPosition: work, machinePosition: machine), 48);
      expect(at(Axis.y, workPosition: work, machinePosition: machine), 7);
      expect(at(Axis.z, workPosition: work, machinePosition: machine), 9);
    });

    test('falls back to the machine position with no work position', () {
      expect(at(Axis.x, machinePosition: machine), -2);
      expect(at(Axis.y, machinePosition: machine), -43);
    });

    test('is unknown with no position, or none on the axis', () {
      expect(at(Axis.x), isNull);
      expect(at(Axis.a, workPosition: work, machinePosition: machine), isNull);
    });
  });
}
