import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';

/// Percentage rate ladder for continuous jog.
///
/// @spec §spec:jogging — Presets are percentages of the per-axis max rate
/// (`$110`/`$111`/`$112`), resolved at dispatch as `percent × axisMax`
/// for the axis being commanded. This avoids the slowest-axis penalty
/// where a single absolute rate would either cripple X/Y or overrun Z.
const List<double> _ratePercentPresets = [0.25, 0.50, 0.75, 1.00];

/// Continuous-mode rate selector — percentage presets bounded by the
/// machine's per-axis max rate.
///
/// Renders only in [JogMode.continuous]. Step mode dispatches at full
/// per-axis rate (no percentage selector — see §spec:jogging "Why no rate
/// control on discrete jog").
///
/// Subscribes to [MachineConfigurationCubit] to expose absolute
/// resolved rates per axis as button tooltips.
class JogPercentSelector extends StatelessWidget {
  final double selectedPercent;
  final bool canJog;

  const JogPercentSelector({
    super.key,
    required this.selectedPercent,
    this.canJog = true,
  });

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<MachineConfigurationCubit, MachineConfigurationState>(
      buildWhen: (prev, next) => _ratesOf(prev) != _ratesOf(next),
      builder: (context, state) {
        final config = switch (state) {
          MachineConfigurationUpdated(:final configuration) => configuration,
          MachineConfigurationInitial() => null,
        };

        // Match the selected preset by tolerance so float drift in the
        // stored percent still highlights the right segment. When the
        // stored value is off-ladder (shouldn't happen — the default and
        // every dispatch use a preset), select nothing rather than
        // tripping SegmentedButton's "selected must be a segment" assert.
        final match = _ratePercentPresets
            .where((p) => (selectedPercent - p).abs() < 0.001)
            .toSet();

        return SizedBox(
          width: double.infinity,
          child: SegmentedButton<double>(
            segments: [
              for (final percent in _ratePercentPresets)
                _segment(percent, config),
            ],
            selected: match,
            emptySelectionAllowed: true,
            showSelectedIcon: false,
            onSelectionChanged: canJog
                ? (selection) => context.read<JoggingBloc>().add(
                    JoggingSettingsUpdated(
                      selectedRatePercent: selection.first,
                    ),
                  )
                : null,
          ),
        );
      },
    );
  }

  /// Tuple of resolved rates we care about for [buildWhen]. Only
  /// rebuild when one of the per-axis rates changes — selection state
  /// rebuilds via [DefaultJogControls]'s outer JoggingBloc subscription.
  (double?, double?, double?) _ratesOf(MachineConfigurationState state) {
    return switch (state) {
      MachineConfigurationUpdated(:final configuration) => (
        configuration.xMaxRate,
        configuration.yMaxRate,
        configuration.zMaxRate,
      ),
      MachineConfigurationInitial() => (null, null, null),
    };
  }

  /// One percent preset. Carries the resolved-rates tooltip when the
  /// controller has reported per-axis rates.
  ButtonSegment<double> _segment(double percent, MachineConfiguration? config) {
    return ButtonSegment<double>(
      value: percent,
      label: Text('${(percent * 100).round()}%'),
      tooltip: _resolvedRatesTooltip(percent, config),
    );
  }

  /// Tooltip showing absolute resolved rates per axis. Returns null
  /// when no axis rates are reported by the controller (no useful info).
  String? _resolvedRatesTooltip(double percent, MachineConfiguration? config) {
    if (config == null) return null;
    final parts = <String>[];
    final xRate = config.xMaxRate;
    final yRate = config.yMaxRate;
    final zRate = config.zMaxRate;
    if (xRate != null) parts.add('X ${(percent * xRate).round()}');
    if (yRate != null) parts.add('Y ${(percent * yRate).round()}');
    if (zRate != null) parts.add('Z ${(percent * zRate).round()}');
    if (parts.isEmpty) return null;
    return '${parts.join(' · ')} mm/min';
  }
}
