import 'gcode_modal_state.dart';
import 'spindle_mode.dart';

/// Generates a G-code preamble that restores the controller to the
/// state captured in [snapshot].
///
/// Used for resume-from-line (§spec:resume-from-line): after a job interruption, the
/// system reconstructs machine state at the target line and streams
/// this preamble before resuming the program.
///
/// Emits power-on defaults explicitly for every modal group — even
/// fields the program never set — to guard against controller state
/// drift (§spec:implicit-state-analysis).
///
/// If [currentPosition] is provided, position moves are omitted when
/// the machine is already at the snapshot position (post-jog).
///
/// Ordering per spec §spec:resume-from-line:
/// 1. Modal group resets (distance, units, plane, feed rate mode, WCS)
/// 2. Feed rate (F) and spindle speed (S)
/// 3. Tool number (T, no M6)
/// 4. Spindle start (M3/M4) if on
/// 5. Coolant (M7/M8) if on
/// 6. Position: G0 XY first, then G0 Z
List<String> generateResumePreamble(
  GCodeModalState snapshot, {
  ({double x, double y, double z})? currentPosition,
}) {
  final commands = <String>[];

  // 1. Modal group resets — always emit, even at defaults.
  commands.add(snapshot.distanceMode == DistanceMode.absolute ? 'G90' : 'G91');
  commands.add(snapshot.units == UnitMode.millimeters ? 'G21' : 'G20');
  commands.add(switch (snapshot.planeSelect) {
    PlaneSelect.xy => 'G17',
    PlaneSelect.xz => 'G18',
    PlaneSelect.yz => 'G19',
  });
  commands.add(
    snapshot.feedRateMode == FeedRateMode.unitsPerMinute ? 'G94' : 'G93',
  );
  commands.add(snapshot.wcs.gCode);

  // 2. Feed rate and spindle speed.
  commands.add('F${_formatNumber(snapshot.feedRate)}');
  commands.add('S${_formatNumber(snapshot.spindleSpeed)}');

  // 3. Tool number (no M6 — operator handles tool loading during recovery).
  commands.add('T${snapshot.toolNumber}');

  // 4. Spindle start if on.
  if (snapshot.spindleMode != SpindleMode.off) {
    commands.add(snapshot.spindleMode.mCode);
  }

  // 5. Coolant if on.
  if (snapshot.coolantMode != CoolantMode.off) {
    commands.add(snapshot.coolantMode.mCode);
  }

  // 6. Position moves: XY first (rapid), then Z (§spec:resume-from-line XY-then-Z ordering).
  final targetX = snapshot.x;
  final targetY = snapshot.y;
  final targetZ = snapshot.z;

  final atTarget =
      currentPosition != null &&
      currentPosition.x == targetX &&
      currentPosition.y == targetY &&
      currentPosition.z == targetZ;

  if (!atTarget) {
    final needXY = currentPosition != null
        ? (currentPosition.x != targetX || currentPosition.y != targetY)
        : (targetX != 0 || targetY != 0);
    final needZ = currentPosition != null
        ? currentPosition.z != targetZ
        : targetZ != 0;

    if (needXY) {
      commands.add('G0 X${_formatNumber(targetX)} Y${_formatNumber(targetY)}');
    }
    if (needZ) {
      commands.add('G0 Z${_formatNumber(targetZ)}');
    }
  }

  return commands;
}

/// Format a number without unnecessary trailing zeros.
String _formatNumber(double value) {
  if (value == value.truncateToDouble()) {
    return value.toInt().toString();
  }
  return value.toString();
}
