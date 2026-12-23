import 'package:gcode_core/gcode_core.dart';

import '../entities/machine_command.dart' as domain;

/// RS274 G-code for the typed work-offset commands
/// (§spec:work-coordinate-control). The G-code itself (`G10 L20`, `G54`)
/// is standard and common to both backends; only the dispatch vehicle
/// differs (grbl's unified text channel versus LinuxCNC's MDI
/// interpreter), so both translators build the identical string here.
abstract final class WorkOffsetGcode {
  /// `G10 L20 P{n} X0 Y0 Z0` — zero the named axes in the command's WCS.
  ///
  /// The `P` parameter is 1-based (G54 → P1); axes emit in canonical
  /// X→Y→Z order regardless of set ordering.
  static String setWorkZero(domain.SetWorkZeroCommand cmd) {
    final buffer = StringBuffer('G10 L20 P${cmd.wcs.systemNumber + 1}');
    for (final axis in const [Axis.x, Axis.y, Axis.z]) {
      if (cmd.axes.contains(axis)) {
        buffer.write(' ${axis.name.toUpperCase()}0');
      }
    }
    return buffer.toString();
  }

  /// `G54` to `G59.3` — the modal WCS-select word for the command's WCS.
  static String selectWcs(domain.SelectWorkCoordinateSystemCommand cmd) =>
      cmd.wcs.gCodeName;
}
