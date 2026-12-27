import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';

import '_helpers.dart';

/// Short-step ladder for discrete XY jog.
///
/// @spec §spec:jogging — Ladder ends at 100 mm; longer moves belong to
/// continuous jog. Each button enables only when the implied step
/// completes within the use case's interaction-time cap at the
/// per-axis maximum rate (`min($110, $111)`). Step jog runs at the
/// per-axis maximum (no rate selector in step mode).
const List<double> _distanceLadderMm = [0.1, 1.0, 10.0, 50.0, 100.0];

/// Row of XY distance buttons: 0.1 / 1 / 10 / 50 / 100 mm.
///
/// Reactive against `5 s × min($110, $111)`. Disabled buttons carry
/// a tooltip naming the minimum axis rate needed.
class JogDistanceSelector extends StatelessWidget {
  final double selectedDistance;
  final bool canJog;

  const JogDistanceSelector({
    super.key,
    required this.selectedDistance,
    this.canJog = true,
  });

  /// Maximum distance (mm) permitted at [axisMaxMmPerMin] under the
  /// 5 s discrete-jog duration cap.
  static double _maxDistanceAtAxisRate(double axisMaxMmPerMin) {
    return (axisMaxMmPerMin / 60.0) *
        DiscreteJogUseCase.maxDiscreteJogDurationSeconds;
  }

  /// Minimum axis rate (mm/min) required to jog [distanceMm] under
  /// the cap. Used in disabled-button tooltips.
  static double _minAxisRateForDistance(double distanceMm) {
    return distanceMm * 60.0 / DiscreteJogUseCase.maxDiscreteJogDurationSeconds;
  }

  /// XY-pair effective max rate — the slower of `$110` / `$111`.
  /// Returns null when neither has been reported yet.
  static double? _xyAxisMax(MachineConfiguration? config) {
    if (config == null) return null;
    final x = config.xMaxRate;
    final y = config.yMaxRate;
    if (x == null && y == null) return null;
    if (x == null) return y;
    if (y == null) return x;
    return x < y ? x : y;
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<MachineConfigurationCubit, MachineConfigurationState>(
      buildWhen: (prev, next) => _xyMaxOf(prev) != _xyMaxOf(next),
      builder: (context, state) {
        final config = switch (state) {
          MachineConfigurationUpdated(:final configuration) => configuration,
          MachineConfigurationInitial() => null,
        };
        final axisMax = _xyAxisMax(config);

        return SizedBox(
          width: double.infinity,
          child: SegmentedButton<double>(
            segments: [
              for (final distance in _distanceLadderMm)
                _segment(distance, axisMax),
            ],
            selected: {selectedDistance},
            showSelectedIcon: false,
            onSelectionChanged: canJog
                ? (selection) => context.read<JoggingBloc>().add(
                    JoggingSettingsUpdated(
                      selectedDistance: Distance.mm(selection.first),
                      mode: .discrete,
                    ),
                  )
                : null,
          ),
        );
      },
    );
  }

  double? _xyMaxOf(MachineConfigurationState state) {
    return switch (state) {
      MachineConfigurationUpdated(:final configuration) => _xyAxisMax(
        configuration,
      ),
      MachineConfigurationInitial() => null,
    };
  }

  /// One ladder rung. Disabled — with a cap-explaining tooltip — when
  /// the step exceeds the discrete-jog duration cap at the XY max rate.
  ButtonSegment<double> _segment(double distance, double? axisMax) {
    // When axis rate isn't reported yet, leave the cap unenforced
    // (avoids disabling the entire ladder during initial connect).
    final maxDistance = axisMax != null
        ? _maxDistanceAtAxisRate(axisMax)
        : double.infinity;
    final withinCap = distance <= maxDistance;

    String? tooltip;
    if (!withinCap) {
      final minRate = _minAxisRateForDistance(distance).ceil();
      tooltip =
          'Exceeds the '
          '${DiscreteJogUseCase.maxDiscreteJogDurationSeconds.toStringAsFixed(0)} s '
          'discrete-jog cap at the XY max rate. '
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
