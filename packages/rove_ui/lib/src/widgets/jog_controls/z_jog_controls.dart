import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:gcode_core/gcode_core.dart' as domain;
import 'package:gcode_core/gcode_core.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '_helpers.dart';

/// Short-step ladder for discrete Z jog.
///
/// @spec §spec:jogging — Z buttons enable per-axis against `5 s × $112`.
/// Different axes may disable different buttons because `$112`
/// (Z max rate) typically lags `$110`/`$111`.
const List<double> _zDistanceLadderMm = [0.1, 1.0, 10.0, 50.0, 100.0];

/// Row of Z distance buttons: 0.1 / 1 / 10 / 50 / 100 mm.
///
/// Reactive against `5 s × $112`. Disabled buttons carry a tooltip
/// naming the minimum Z rate needed.
class ZDistanceSelector extends StatelessWidget {
  final double selectedZDistance;
  final bool canJog;

  const ZDistanceSelector({
    super.key,
    required this.selectedZDistance,
    this.canJog = true,
  });

  static double _maxDistance(double zMaxMmPerMin) =>
      (zMaxMmPerMin / 60.0) * DiscreteJogUseCase.maxDiscreteJogDurationSeconds;

  static double _minRate(double distanceMm) =>
      distanceMm * 60.0 / DiscreteJogUseCase.maxDiscreteJogDurationSeconds;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<MachineConfigurationCubit, MachineConfigurationState>(
      buildWhen: (prev, next) => _zMaxOf(prev) != _zMaxOf(next),
      builder: (context, state) {
        final zMax = _zMaxOf(state);

        return SizedBox(
          width: double.infinity,
          child: SegmentedButton<double>(
            segments: [
              for (final distance in _zDistanceLadderMm)
                _segment(distance, zMax),
            ],
            selected: {selectedZDistance},
            showSelectedIcon: false,
            onSelectionChanged: canJog
                ? (selection) => context.read<JoggingBloc>().add(
                    JoggingSettingsUpdated(
                      selectedZDistance: Distance.mm(selection.first),
                    ),
                  )
                : null,
          ),
        );
      },
    );
  }

  double? _zMaxOf(MachineConfigurationState state) {
    return switch (state) {
      MachineConfigurationUpdated(:final configuration) =>
        configuration.zMaxRate,
      MachineConfigurationInitial() => null,
    };
  }

  /// One Z ladder rung. Disabled — with a cap-explaining tooltip —
  /// when the step exceeds the discrete-jog duration cap at the Z max
  /// rate (`$112`).
  ButtonSegment<double> _segment(double distance, double? zMax) {
    final maxDistance = zMax != null ? _maxDistance(zMax) : double.infinity;
    final withinCap = distance <= maxDistance;

    String? tooltip;
    if (!withinCap) {
      final minRate = _minRate(distance).ceil();
      tooltip =
          'Exceeds the '
          '${DiscreteJogUseCase.maxDiscreteJogDurationSeconds.toStringAsFixed(0)} s '
          'discrete-jog cap at the Z max rate. '
          'Needs ≥$minRate mm/min, or use continuous jog.';
    }

    return ButtonSegment<double>(
      value: distance,
      label: Text(formatDistance(distance)),
      enabled: withinCap,
      tooltip: tooltip,
    );
  }
}

/// Z+ / Z- direction buttons. Tap-to-step in Step mode, press-and-hold
/// in Continuous mode (see [JogDirectionButton]).
class ZDirectionButtons extends StatelessWidget {
  final bool canJog;
  final JogMode mode;
  final double selectedZDistance;
  final double selectedRatePercent;

  const ZDirectionButtons({
    super.key,
    required this.canJog,
    required this.mode,
    required this.selectedZDistance,
    required this.selectedRatePercent,
  });

  @override
  Widget build(BuildContext context) {
    // Square arrow buttons sized and spaced to match the XY direction
    // pad, with a centred "Z" axis label between them — the four
    // machine-movement buttons read as one group. Up = Z+, down = Z-.
    return Center(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildZButton(
            context,
            'Z+',
            Symbols.keyboard_arrow_up_rounded,
            selectedZDistance,
          ),
          const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
          SizedBox(
            width: 40,
            height: 40,
            child: Center(
              child: Text(
                'Z',
                style: context.workbenchTheme.smallText.copyWith(
                  color: context.workbenchTheme.descriptionForeground,
                ),
              ),
            ),
          ),
          const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
          _buildZButton(
            context,
            'Z-',
            Symbols.keyboard_arrow_down_rounded,
            -selectedZDistance,
          ),
        ],
      ),
    );
  }

  Widget _buildZButton(
    BuildContext context,
    String label,
    IconData icon,
    double signedDistance,
  ) {
    return SizedBox(
      width: 40,
      height: 40,
      child: JogDirectionButton(
        canJog: canJog,
        mode: mode,
        axis: domain.Axis.z,
        distanceMm: signedDistance,
        percent: selectedRatePercent,
        tooltip: label,
        style: jogButtonStyle(context),
        child: Icon(icon, size: WorkbenchLayoutConstants.iconLg),
      ),
    );
  }
}
