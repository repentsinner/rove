import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart';

import '../value_objects/jog_direction.dart';

/// What becomes of a step jog request (§spec:jogging).
sealed class StepJogVerdict extends Equatable {
  const StepJogVerdict();

  @override
  List<Object?> get props => const [];
}

/// The step runs whole, at [feedRate], the axis maximum.
final class StepJogSend extends StepJogVerdict {
  final FeedRate feedRate;

  const StepJogSend(this.feedRate);

  @override
  List<Object?> get props => [feedRate];
}

/// Why a step jog is refused before the envelope is asked.
enum StepJogRefusal {
  /// The machine definition has not reported the axis rate, and a jog is
  /// not sent at an unknown one.
  rateUnknown,

  /// The machine is homed and no envelope is known, so there is nothing
  /// to keep the step inside.
  envelopeUnknown,
}

/// The step is refused for [reason].
final class StepJogRefused extends StepJogVerdict {
  final StepJogRefusal reason;

  const StepJogRefused(this.reason);

  @override
  List<Object?> get props => [reason];
}

/// The step is refused whole: the envelope leaves [room] mm on the axis,
/// signed as the step, and the step is longer.
final class StepJogPastEnvelope extends StepJogVerdict {
  final double room;

  const StepJogPastEnvelope(this.room);

  @override
  List<Object?> get props => [room];
}

/// What becomes of a hold jog request (§spec:jogging).
sealed class HoldJogVerdict extends Equatable {
  const HoldJogVerdict();

  @override
  List<Object?> get props => const [];
}

/// The hold jog runs [distance] mm, signed, to the envelope edge at
/// [feedRate].
final class HoldJogSend extends HoldJogVerdict {
  final double distance;
  final FeedRate feedRate;

  const HoldJogSend({required this.distance, required this.feedRate});

  @override
  List<Object?> get props => [distance, feedRate];
}

/// Why a hold jog is refused.
enum HoldJogRefusal {
  /// The controller does not report the machine homed, so the envelope
  /// places nothing and there is no edge to run to. The homing setting
  /// says what the operator can do about it
  /// ([SafetyValidator.holdJogRefusal]).
  notHomed,

  /// The machine is homed, and the definition, the envelope or the
  /// machine position is not known, so there is no edge to stop at.
  edgeUnknown,

  /// The machine definition has not reported the axis rate.
  rateUnknown,
}

/// The hold jog is refused for [reason].
final class HoldJogRefused extends HoldJogVerdict {
  final HoldJogRefusal reason;

  const HoldJogRefused(this.reason);

  @override
  List<Object?> get props => [reason];
}

/// The hold jog does not run: the machine is at, or past, the envelope
/// edge it heads for.
final class HoldJogAtLimit extends HoldJogVerdict {
  const HoldJogAtLimit();
}

/// The rules of jogging, as pure decisions (§spec:jogging,
/// §spec:layered-design).
///
/// Each function takes the facts and returns a verdict. It reads no clock
/// and holds no state, so every branch is testable as a table. Whether a
/// run excludes a jog is `ProgramExecutionPolicy.mayJog`.
abstract final class JogPolicy {
  /// What becomes of a step jog of [distance] mm, signed, on [axis].
  ///
  /// A step runs at the axis maximum rate, so it waits for [definition]
  /// to report one. On a homed machine it runs its whole distance or not
  /// at all: one cut short would leave the operator counting steps from
  /// the wrong place. The room is what [envelope] leaves from
  /// [machinePosition], a margin inside its end
  /// ([SafetyValidator.axisRoom]).
  ///
  /// [isHomed] is the controller's homed fact, null until it reports one.
  /// Unless it is true the envelope places nothing, so the step is sent
  /// with no envelope check and its own distance bounds it. A rotary axis
  /// has no range in the envelope, and neither has a machine whose
  /// position is unknown.
  static StepJogVerdict step({
    required Axis axis,
    required double distance,
    required MachineDefinition? definition,
    required bool? isHomed,
    required WorkEnvelope? envelope,
    required Point? machinePosition,
  }) {
    final feedRate = definition?.axisMaxRate(axis);
    if (feedRate == null) {
      return const StepJogRefused(StepJogRefusal.rateUnknown);
    }
    final send = StepJogSend(feedRate);
    if (isHomed != true) return send;
    if (envelope == null) {
      return const StepJogRefused(StepJogRefusal.envelopeUnknown);
    }
    if (machinePosition == null) return send;

    final current = machinePosition.getValue(axis);
    final lower = envelope.bounds.minBounds;
    final upper = envelope.bounds.maxBounds;
    final min = _along(axis, lower.x, lower.y, lower.z);
    final max = _along(axis, upper.x, upper.y, upper.z);
    if (current == null || min == null || max == null) return send;

    final room = SafetyValidator.axisRoom(
      requested: distance,
      current: current,
      min: min,
      max: max,
    );

    return (room - distance).abs() >= SafetyValidator.minMovementThreshold
        ? StepJogPastEnvelope(room)
        : send;
  }

  /// What becomes of a hold jog on [axis] in [direction] at [percent] of
  /// the axis maximum rate.
  ///
  /// A hold jog runs to the envelope edge, so it needs a homed machine
  /// ([isHomed], null until the controller reports it), and then
  /// [definition], [envelope] and [machinePosition]. Not homed comes
  /// first, because homing is what the operator can do about it.
  static HoldJogVerdict hold({
    required Axis axis,
    required JogDirection direction,
    required double percent,
    required bool? isHomed,
    required MachineDefinition? definition,
    required WorkEnvelope? envelope,
    required Point? machinePosition,
  }) {
    if (isHomed != true) return const HoldJogRefused(HoldJogRefusal.notHomed);
    if (definition == null || envelope == null || machinePosition == null) {
      return const HoldJogRefused(HoldJogRefusal.edgeUnknown);
    }

    final axisMax = definition.axisMaxRate(axis);
    if (axisMax == null) {
      return const HoldJogRefused(HoldJogRefusal.rateUnknown);
    }
    final feedRate = FeedRate.mmPerMin(percent * axisMax.mmPerMin);

    final distance = envelopeEdgeDistance(
      axis: axis,
      direction: direction,
      machinePosition: machinePosition,
      envelope: envelope,
    );
    if (distance == 0.0) return const HoldJogAtLimit();

    return HoldJogSend(distance: distance, feedRate: feedRate);
  }

  /// The signed distance, in mm, from [machinePosition] to the end of
  /// [envelope] that a jog on [axis] in [direction] heads for.
  ///
  /// It is never of the other sign: at or past that end the jog has no
  /// room, and a distance of the other sign would run it the opposite
  /// way. Returns 0.0 then, within [edgeResidue] of the end, and for a
  /// rotary axis, which has no range in the envelope.
  static double envelopeEdgeDistance({
    required Axis axis,
    required JogDirection direction,
    required Point machinePosition,
    required WorkEnvelope envelope,
  }) {
    final current = machinePosition.getValue(axis);
    final bound = direction == JogDirection.positive
        ? envelope.bounds.maxBounds
        : envelope.bounds.minBounds;
    final end = _along(axis, bound.x, bound.y, bound.z);
    if (current == null || end == null) return 0.0;

    final distance = end - current;

    final towardEnd = distance.sign == direction.multiplier;

    return towardEnd && distance.abs() >= edgeResidue ? distance : 0.0;
  }

  /// The hold jog's own tolerance, in mm: with less room than this to the
  /// envelope edge, the jog is not sent. It keeps the value the jog
  /// handler used. [WorkEnvelope.limitTolerance] is a different, tighter
  /// constant: the distance within which a position counts as on a limit
  /// when the envelope is checked.
  static const double edgeResidue = 1e-6;

  /// The input of a continuous jog on [axis] in [direction]: the asked
  /// axis driven by the direction, X and Y otherwise at rest, and Z null
  /// when it is not the asked axis.
  static ({double x, double y, double? z}) continuousInput({
    required Axis axis,
    required JogDirection direction,
  }) => (
    x: axis == Axis.x ? direction.multiplier : 0.0,
    y: axis == Axis.y ? direction.multiplier : 0.0,
    z: axis == Axis.z ? direction.multiplier : null,
  );

  /// Where the machine is on [axis] in the coordinates the DRO shows:
  /// [workPosition], or [machinePosition] when the controller reports no
  /// work position. Null with no position, or none on the axis.
  ///
  /// A refused step names its end and the limit from here, so the
  /// operator reads the numbers the DRO shows (§spec:jogging).
  static double? droPosition({
    required Axis axis,
    required Point? workPosition,
    required Point? machinePosition,
  }) => (workPosition ?? machinePosition)?.getValue(axis);

  /// The component of a vector's [x], [y], [z] on [axis], or null for a
  /// rotary axis, which the envelope does not range. A position answers
  /// for itself (`Point.getValue`).
  static double? _along(Axis axis, double x, double y, double z) =>
      switch (axis) {
        Axis.x => x,
        Axis.y => y,
        Axis.z => z,
        _ => null,
      };
}
