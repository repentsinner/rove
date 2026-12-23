part of 'jogging_bloc.dart';

/// States for the Jogging BLoC.
///
/// The state is derived (§spec:derived-state): disabled off an operational
/// lifecycle, active while [JogActivity] shows a jog, ready otherwise.
/// Every state carries the operator's [settings].
@immutable
sealed class JoggingState extends Equatable {
  const JoggingState();

  /// The operator's selection: step, rate and mode. No phase resets it,
  /// and the selectors show it in every state.
  JogSettings get settings;

  /// The state for the facts given, carrying [settings]: disabled off an
  /// operational [lifecycle], active while a jog is active, ready
  /// otherwise (§spec:derived-state).
  static JoggingState forFacts(
    SystemLifecycle lifecycle, {
    required bool jogActive,
    required JogSettings settings,
  }) {
    if (!lifecycle.isOperational) return JoggingDisabled(settings: settings);

    return jogActive
        ? JoggingActive(settings: settings)
        : JoggingReady(settings: settings);
  }

  @override
  List<Object?> get props => [settings];
}

/// Jogging is disabled: the lifecycle is not operational.
final class JoggingDisabled extends JoggingState {
  @override
  final JogSettings settings;

  const JoggingDisabled({required this.settings});
}

/// Jogging is ready with current settings
final class JoggingReady extends JoggingState {
  @override
  final JogSettings settings;

  const JoggingReady({required this.settings});
}

/// A jog is active: one this bloc is sending, or one the link's record
/// shows in motion, from any sender (§spec:jogging).
final class JoggingActive extends JoggingState {
  @override
  final JogSettings settings;

  const JoggingActive({required this.settings});
}

/// Jog mode enumeration using domain concepts
enum JogMode {
  discrete, // Fixed distance jogging
  continuous, // Hold-down jogging
}

/// Jog settings value object.
///
/// @spec §spec:jogging — Discrete jog dispatches at full per-axis `$11x`
/// (no rate control). Continuous jog dispatches at
/// `selectedRatePercent × axisMax` for the commanded axis.
/// `selectedRatePercent` is meaningful only in continuous mode;
/// step mode ignores it.
@immutable
class JogSettings extends Equatable {
  final Distance selectedDistance;
  final Distance selectedZDistance;

  /// Continuous-mode rate as a fraction of per-axis max
  /// (`$110`/`$111`/`$112`). Range `(0.0, 1.0]`. Step mode ignores
  /// this — discrete jog always dispatches at full axis rate.
  final double selectedRatePercent;
  final JogMode mode;

  const JogSettings({
    required this.selectedDistance,
    required this.selectedZDistance,
    required this.selectedRatePercent,
    required this.mode,
  });

  @override
  List<Object?> get props => [
    selectedDistance,
    selectedZDistance,
    selectedRatePercent,
    mode,
  ];

  JogSettings copyWith({
    Distance? selectedDistance,
    Distance? selectedZDistance,
    double? selectedRatePercent,
    JogMode? mode,
  }) {
    return JogSettings(
      selectedDistance: selectedDistance ?? this.selectedDistance,
      selectedZDistance: selectedZDistance ?? this.selectedZDistance,
      selectedRatePercent: selectedRatePercent ?? this.selectedRatePercent,
      mode: mode ?? this.mode,
    );
  }

  /// Default jog settings — Step mode, 1 mm step, 100% continuous rate.
  static final JogSettings defaultSettings = JogSettings(
    selectedDistance: Distance.mm(1.0),
    selectedZDistance: Distance.mm(1.0),
    selectedRatePercent: 1.0,
    mode: .discrete,
  );
}
