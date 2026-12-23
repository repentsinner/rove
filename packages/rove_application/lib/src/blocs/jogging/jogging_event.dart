part of 'jogging_bloc.dart';

/// Events for the Jogging BLoC following DDD patterns
@immutable
sealed class JoggingEvent extends Equatable {
  const JoggingEvent();

  @override
  List<Object?> get props => [];
}

/// Update jog settings.
final class JoggingSettingsUpdated extends JoggingEvent {
  final Distance? selectedDistance;
  final Distance? selectedZDistance;
  final double? selectedRatePercent;
  final JogMode? mode;

  const JoggingSettingsUpdated({
    this.selectedDistance,
    this.selectedZDistance,
    this.selectedRatePercent,
    this.mode,
  });

  @override
  List<Object?> get props => [
    selectedDistance,
    selectedZDistance,
    selectedRatePercent,
    mode,
  ];
}

/// Request discrete jog movement.
///
/// @spec §spec:jogging — The dispatched feed rate is resolved by
/// [JoggingBloc._onDiscreteRequested] from the per-axis `$11x` at
/// use-case boundary; this event carries only axis and distance.
final class JoggingDiscreteRequested extends JoggingEvent {
  final Axis axis;
  final Distance distance;

  const JoggingDiscreteRequested({required this.axis, required this.distance});

  @override
  List<Object?> get props => [axis, distance];
}

/// Start continuous jog movement
final class JoggingContinuousStarted extends JoggingEvent {
  final Axis axis;
  final JogDirection direction;
  final FeedRate feedRate;

  const JoggingContinuousStarted({
    required this.axis,
    required this.direction,
    required this.feedRate,
  });

  @override
  List<Object?> get props => [axis, direction, feedRate];
}

/// Start button-hold continuous jog along [axis] in [direction] at the
/// given [percent] of the axis's max rate (`$11x`).
///
/// @spec §spec:jogging — Open-core continuous jog dispatches a single `$J=`
/// to the work-envelope edge along the commanded axis at
/// `percent × axisMax`. Cancelled by [JoggingStopRequested].
final class HoldJogStarted extends JoggingEvent {
  final Axis axis;
  final JogDirection direction;

  /// Continuous-mode rate fraction in `(0.0, 1.0]`.
  final double percent;

  const HoldJogStarted({
    required this.axis,
    required this.direction,
    required this.percent,
  });

  @override
  List<Object?> get props => [axis, direction, percent];
}

/// Stop any active jog movement
final class JoggingStopRequested extends JoggingEvent {
  const JoggingStopRequested();
}

/// Internal event: a fact the state is derived from changed, the
/// lifecycle or the jog activity.
final class _JogFactsChanged extends JoggingEvent {
  const _JogFactsChanged();
}
