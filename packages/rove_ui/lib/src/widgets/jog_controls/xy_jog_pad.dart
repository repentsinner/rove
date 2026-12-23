import 'package:gcode_core/gcode_core.dart' as domain;
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '_helpers.dart';

/// D-pad with Y+, X-, XY label, X+, Y- buttons.
///
/// In Step mode buttons tap-to-step the selected distance. In
/// Continuous mode buttons are press-and-hold and dispatch
/// [HoldJogStarted] / [JoggingStopRequested] (see [JogDirectionButton]).
class XYJogPad extends StatelessWidget {
  final bool canJog;
  final JogMode mode;
  final double selectedDistance;
  final double selectedRatePercent;

  const XYJogPad({
    super.key,
    required this.canJog,
    required this.mode,
    required this.selectedDistance,
    required this.selectedRatePercent,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        children: [
          _build(
            context,
            Symbols.keyboard_arrow_up_rounded,
            'Y+',
            domain.Axis.y,
            selectedDistance,
          ),
          const SizedBox(height: WorkbenchLayoutConstants.spacingSize80),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _build(
                context,
                Symbols.keyboard_arrow_left_rounded,
                'X-',
                domain.Axis.x,
                -selectedDistance,
              ),
              const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
              // Centre slot is a label, not a control — a plain axis tag
              // occupying the same 40×40 footprint so the four direction
              // buttons stay on a symmetric cross.
              SizedBox(
                width: 40,
                height: 40,
                child: Center(
                  child: Text(
                    'XY',
                    style: context.workbenchTheme.smallText.copyWith(
                      color: context.workbenchTheme.descriptionForeground,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
              _build(
                context,
                Symbols.keyboard_arrow_right_rounded,
                'X+',
                domain.Axis.x,
                selectedDistance,
              ),
            ],
          ),
          const SizedBox(height: WorkbenchLayoutConstants.spacingSize80),
          _build(
            context,
            Symbols.keyboard_arrow_down_rounded,
            'Y-',
            domain.Axis.y,
            -selectedDistance,
          ),
        ],
      ),
    );
  }

  Widget _build(
    BuildContext context,
    IconData icon,
    String label,
    domain.Axis axis,
    double signedDistance,
  ) {
    return SizedBox(
      width: 40,
      height: 40,
      child: JogDirectionButton(
        canJog: canJog,
        mode: mode,
        axis: axis,
        distanceMm: signedDistance,
        percent: selectedRatePercent,
        tooltip: label,
        style: jogButtonStyle(context),
        child: Icon(icon, size: WorkbenchLayoutConstants.iconLg),
      ),
    );
  }
}
