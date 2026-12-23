import 'gcode_command.dart';
import 'gcode_modal_state.dart';

/// Interface for inlay hint annotation formatters.
///
/// Each implementation produces a different textual style from the same
/// parsed command and modal state. The overlay widget selects the active
/// formatter based on user preference.
abstract class InlayHintFormatter {
  const InlayHintFormatter();

  /// Format a G-code command as an annotation string.
  ///
  /// When [modalState] is provided, the formatter can show implied
  /// modal context (active motion mode, feed rate, etc.). When null,
  /// only literal information from the command is used.
  ///
  /// Returns an empty string for non-executable lines (comments, blanks).
  String format(GCodeCommand command, {GCodeModalState? modalState});
}

/// Pseudocode annotation formatter.
///
/// Produces compact functional notation:
/// - `rapid(X=10, Y=20, Z=5)`
/// - `(G1) linear(X=10, Y=20) [F=1200]`
/// - `absolute_mode`
class PseudocodeAnnotationFormatter extends InlayHintFormatter {
  const PseudocodeAnnotationFormatter();

  @override
  String format(GCodeCommand command, {GCodeModalState? modalState}) {
    return switch (command.commandType) {
      // Motion commands
      GCodeCommandType.rapid => _formatMotion('rapid', command, modalState),
      GCodeCommandType.linear => _formatMotion('linear', command, modalState),
      GCodeCommandType.arcClockwise => _formatMotion(
        'arc_cw',
        command,
        modalState,
      ),
      GCodeCommandType.arcCounterClockwise => _formatMotion(
        'arc_ccw',
        command,
        modalState,
      ),
      GCodeCommandType.cubicSpline => _formatMotion(
        'spline',
        command,
        modalState,
      ),
      GCodeCommandType.quadraticSpline => _formatMotion(
        'spline_quad',
        command,
        modalState,
      ),
      GCodeCommandType.threading => _formatMotion(
        'thread',
        command,
        modalState,
      ),

      // Probing
      GCodeCommandType.probeToward => 'probe_toward(${_probeParams(command)})',
      GCodeCommandType.probeTowardNoError =>
        'probe_toward_no_err(${_probeParams(command)})',
      GCodeCommandType.probeAway => 'probe_away(${_probeParams(command)})',
      GCodeCommandType.probeAwayNoError =>
        'probe_away_no_err(${_probeParams(command)})',

      // Canned cycles
      GCodeCommandType.cancelCannedCycle => 'cancel_canned_cycle',
      GCodeCommandType.drilling => 'drill(${_cannedCycleParams(command)})',
      GCodeCommandType.drillingWithDwell =>
        'drill_dwell(${_cannedCycleParams(command)})',
      GCodeCommandType.peckDrilling =>
        'peck_drill(${_cannedCycleParams(command)})',
      GCodeCommandType.highSpeedPeckDrilling =>
        'peck_drill_fast(${_cannedCycleParams(command)})',
      GCodeCommandType.boring => 'bore(${_cannedCycleParams(command)})',
      GCodeCommandType.boringSpindleStop =>
        'bore_stop(${_cannedCycleParams(command)})',
      GCodeCommandType.boringWithDwell =>
        'bore_dwell(${_cannedCycleParams(command)})',
      GCodeCommandType.threadingCycle =>
        'thread_cycle(${_cannedCycleParams(command)})',
      GCodeCommandType.cannedReturnInitial => 'canned_return_initial',
      GCodeCommandType.cannedReturnR => 'canned_return_r',

      // Distance / units / planes
      GCodeCommandType.absoluteDistance => 'absolute_mode',
      GCodeCommandType.incrementalDistance => 'incremental_mode',
      GCodeCommandType.inches => 'units_inch',
      GCodeCommandType.millimeters => 'units_mm',
      GCodeCommandType.planeXY => 'plane_xy',
      GCodeCommandType.planeXZ => 'plane_xz',
      GCodeCommandType.planeYZ => 'plane_yz',

      // Feed rate modes
      GCodeCommandType.inverseTimeFeedRate => 'feed_inverse_time',
      GCodeCommandType.unitsPerMinuteFeedRate => 'feed_units_per_min',
      GCodeCommandType.feedPerRevolution => 'feed_per_rev',
      GCodeCommandType.constantSurfaceSpeed => 'css_mode',
      GCodeCommandType.rpmMode => 'rpm_mode',

      // Tool management
      GCodeCommandType.toolLengthOffset => _formatTlo('tlo', command),
      GCodeCommandType.dynamicToolLengthOffset => _formatTlo(
        'tlo_dynamic',
        command,
      ),
      GCodeCommandType.additionalToolLengthOffset => _formatTlo(
        'tlo_add',
        command,
      ),
      GCodeCommandType.cancelToolLengthOffset => 'tlo_cancel',
      GCodeCommandType.cutterCompOff => 'cutter_comp_off',

      // Coordinate systems
      GCodeCommandType.workCoordinateSystem => _formatWcs(command),
      GCodeCommandType.coordinateSystemData => _formatG10(command),
      GCodeCommandType.coordinateOffset =>
        'coord_offset(${_coordParams(command)})',
      GCodeCommandType.clearCoordinateOffset => 'coord_offset_clear',

      // Home / machine coordinates
      GCodeCommandType.homeReturn => _formatHome('home', command),
      GCodeCommandType.homeReturn2 => _formatHome('home2', command),
      GCodeCommandType.storeHome => 'store_home',
      GCodeCommandType.storeHome2 => 'store_home2',
      GCodeCommandType.machineCoordinateMove =>
        'machine_move(${_coordParams(command)})',

      // Dwell
      GCodeCommandType.dwell => _formatDwell(command),

      // Lathe
      GCodeCommandType.latheDiameter => 'lathe_diameter',
      GCodeCommandType.latheRadius => 'lathe_radius',

      // Other modal
      GCodeCommandType.exactPathMode => 'exact_path',
      GCodeCommandType.scaling => 'scaling(${_coordParams(command)})',
      GCodeCommandType.scalingCancel => 'scaling_cancel',
      GCodeCommandType.arcIncrementalMode => 'arc_ijk_incremental',

      // Specific M-codes (operator intervention)
      GCodeCommandType.pause => 'program_pause',
      GCodeCommandType.optionalPause => 'optional_pause',
      GCodeCommandType.toolChange => _formatToolChange(command),

      // M-codes, comments, unknown
      GCodeCommandType.mCode => _formatMCode(command),
      GCodeCommandType.comment || GCodeCommandType.empty => '',
      GCodeCommandType.unknown => _formatUnknownWithModal(command, modalState),
    };
  }

  String _formatMotion(
    String name,
    GCodeCommand command,
    GCodeModalState? state,
  ) {
    final params = _motionParams(command);
    final base = '$name($params)';

    // Active feed rate suffix for feed moves (G1-G3) without explicit F
    final suffix = _feedSuffix(command, state);

    return '$base$suffix';
  }

  String _formatUnknownWithModal(GCodeCommand command, GCodeModalState? state) {
    if (state == null) return command.rawCommand;

    // Bare coordinate lines — use implied motion mode
    final hasCoords =
        command.hasParameter('X') ||
        command.hasParameter('Y') ||
        command.hasParameter('Z');
    if (!hasCoords) return command.rawCommand;

    final motionName = switch (state.motionMode) {
      MotionMode.rapid => 'rapid',
      MotionMode.linear => 'linear',
      MotionMode.arcCW => 'arc_cw',
      MotionMode.arcCCW => 'arc_ccw',
    };

    final prefix = '(${state.motionMode.gCode}) ';
    final params = _motionParams(command);
    final base = '$motionName($params)';
    final suffix = _feedSuffix(command, state);

    return '$prefix$base$suffix';
  }

  String _feedSuffix(GCodeCommand command, GCodeModalState? state) {
    if (state == null) return '';

    // Only show for feed moves (G1-G3), not rapids
    final isFeedMove = switch (command.commandType) {
      GCodeCommandType.linear ||
      GCodeCommandType.arcClockwise ||
      GCodeCommandType.arcCounterClockwise => true,
      GCodeCommandType.unknown => state.motionMode != MotionMode.rapid,
      _ => false,
    };

    if (!isFeedMove) return '';

    // Don't show if F is explicit on this line
    if (command.hasParameter('F')) return '';

    // Show active feed rate if nonzero
    if (state.feedRate > 0) {
      return ' [F=${_formatNum(state.feedRate)}]';
    }

    return '';
  }

  String _formatHome(String name, GCodeCommand command) {
    final coords = _coordList(command);
    if (coords.isEmpty) return name;
    return '$name(${coords.join(', ')})';
  }

  String _formatMCode(GCodeCommand command) {
    final m = command.getParameter('M');
    if (m == null) return command.rawCommand;

    final mCode = m.toInt();
    final s = command.getParameter('S');

    return switch (mCode) {
      0 => 'program_pause',
      1 => 'optional_pause',
      2 || 30 => 'program_end',
      3 => s != null ? 'spindle_cw(S=${_formatNum(s)})' : 'spindle_cw',
      4 => s != null ? 'spindle_ccw(S=${_formatNum(s)})' : 'spindle_ccw',
      5 => 'spindle_off',
      6 => _formatToolChange(command),
      7 => 'coolant_mist',
      8 => 'coolant_flood',
      9 => 'coolant_off',
      _ => command.rawCommand,
    };
  }

  String _formatToolChange(GCodeCommand command) {
    final t = command.getParameter('T');
    if (t != null) return 'tool_change(T=${_formatNum(t)})';
    return 'tool_change';
  }

  String _motionParams(GCodeCommand command) {
    final parts = <String>[];
    for (final p in ['X', 'Y', 'Z']) {
      final v = command.getParameter(p);
      if (v != null) parts.add('$p=${_formatNum(v)}');
    }
    for (final p in ['I', 'J', 'K']) {
      final v = command.getParameter(p);
      if (v != null) parts.add('$p=${_formatNum(v)}');
    }
    final r = command.getParameter('R');
    if (r != null) parts.add('R=${_formatNum(r)}');
    final f = command.getParameter('F');
    if (f != null) parts.add('F=${_formatNum(f)}');
    return parts.join(', ');
  }

  String _coordParams(GCodeCommand command) {
    return _coordList(command).join(', ');
  }

  List<String> _coordList(GCodeCommand command) {
    final parts = <String>[];
    for (final p in ['X', 'Y', 'Z']) {
      final v = command.getParameter(p);
      if (v != null) parts.add('$p=${_formatNum(v)}');
    }
    return parts;
  }

  String _formatDwell(GCodeCommand command) {
    final p = command.getParameter('P');
    if (p != null) return 'dwell(P=${_formatNum(p)})';
    return 'dwell';
  }

  String _formatWcs(GCodeCommand command) {
    final g = command.getParameter('G');
    if (g == null) return 'select_wcs';
    final wcsNum = _gToWcsNumber(g);
    return 'select_wcs($wcsNum)';
  }

  String _formatG10(GCodeCommand command) {
    final parts = <String>[];
    final l = command.getParameter('L');
    if (l != null) parts.add('L=${_formatNum(l)}');
    final p = command.getParameter('P');
    if (p != null) parts.add('P=${_formatNum(p)}');
    for (final c in ['X', 'Y', 'Z', 'R']) {
      final v = command.getParameter(c);
      if (v != null) parts.add('$c=${_formatNum(v)}');
    }
    final name = switch (l?.toInt()) {
      2 => 'set_wcs_offset',
      20 => 'redefine_wcs_offset',
      1 || 10 || 11 => 'set_tool_table',
      _ => 'coord_data',
    };
    return parts.isEmpty ? name : '$name(${parts.join(', ')})';
  }

  String _formatTlo(String name, GCodeCommand command) {
    final h = command.getParameter('H');
    if (h != null) return '$name(H=${_formatNum(h)})';
    return name;
  }

  String _probeParams(GCodeCommand command) {
    final parts = <String>[];
    for (final p in ['X', 'Y', 'Z', 'F']) {
      final v = command.getParameter(p);
      if (v != null) parts.add('$p=${_formatNum(v)}');
    }
    return parts.join(', ');
  }

  String _cannedCycleParams(GCodeCommand command) {
    final parts = <String>[];
    for (final p in ['X', 'Y', 'Z', 'R', 'Q', 'P', 'F', 'L']) {
      final v = command.getParameter(p);
      if (v != null) parts.add('$p=${_formatNum(v)}');
    }
    return parts.join(', ');
  }
}

/// Map a G-code number (from the G parameter) to WCS number 1–9.
int _gToWcsNumber(double g) {
  // G54=1, G55=2, … G59=6, G59.1=7, G59.2=8, G59.3=9
  final i = g.toInt();
  if (i >= 54 && i <= 59) {
    final frac = g - i;
    if (frac < 0.05) return i - 53; // G54–G59 → 1–6
    return 6 + (frac * 10).round(); // G59.1–G59.3 → 7–9
  }
  return 0;
}

/// Natural language annotation formatter.
///
/// Produces full English descriptions:
/// - `rapid move to X=10 Y=20 Z=5`
/// - `(G1) linear feed to X=50 at F=1200`
/// - `set absolute distance mode`
class NaturalLanguageAnnotationFormatter extends InlayHintFormatter {
  const NaturalLanguageAnnotationFormatter();

  @override
  String format(GCodeCommand command, {GCodeModalState? modalState}) {
    return switch (command.commandType) {
      // Motion commands
      GCodeCommandType.rapid => _formatMotion(
        'rapid move',
        command,
        modalState,
        isFeedMove: false,
      ),
      GCodeCommandType.linear => _formatMotion(
        'linear feed',
        command,
        modalState,
        isFeedMove: true,
      ),
      GCodeCommandType.arcClockwise => _formatArc(
        'clockwise arc',
        command,
        modalState,
      ),
      GCodeCommandType.arcCounterClockwise => _formatArc(
        'counter-clockwise arc',
        command,
        modalState,
      ),
      GCodeCommandType.cubicSpline => _formatMotion(
        'cubic spline',
        command,
        modalState,
        isFeedMove: true,
      ),
      GCodeCommandType.quadraticSpline => _formatMotion(
        'quadratic spline',
        command,
        modalState,
        isFeedMove: true,
      ),
      GCodeCommandType.threading => _formatMotion(
        'threading pass',
        command,
        modalState,
        isFeedMove: true,
      ),

      // Probing
      GCodeCommandType.probeToward => _formatProbe(
        'probe toward workpiece',
        command,
      ),
      GCodeCommandType.probeTowardNoError => _formatProbe(
        'probe toward workpiece (no error)',
        command,
      ),
      GCodeCommandType.probeAway => _formatProbe(
        'probe away from workpiece',
        command,
      ),
      GCodeCommandType.probeAwayNoError => _formatProbe(
        'probe away from workpiece (no error)',
        command,
      ),

      // Canned cycles
      GCodeCommandType.cancelCannedCycle => 'cancel canned cycle',
      GCodeCommandType.drilling => _formatCannedCycle('drill', command),
      GCodeCommandType.drillingWithDwell => _formatCannedCycle(
        'drill with dwell',
        command,
      ),
      GCodeCommandType.peckDrilling => _formatCannedCycle(
        'peck drill',
        command,
      ),
      GCodeCommandType.highSpeedPeckDrilling => _formatCannedCycle(
        'high-speed peck drill',
        command,
      ),
      GCodeCommandType.boring => _formatCannedCycle('bore', command),
      GCodeCommandType.boringSpindleStop => _formatCannedCycle(
        'bore with spindle stop',
        command,
      ),
      GCodeCommandType.boringWithDwell => _formatCannedCycle(
        'bore with dwell',
        command,
      ),
      GCodeCommandType.threadingCycle => _formatCannedCycle(
        'threading cycle',
        command,
      ),
      GCodeCommandType.cannedReturnInitial =>
        'canned cycle return to initial Z',
      GCodeCommandType.cannedReturnR => 'canned cycle return to R',

      // Distance / units / planes
      GCodeCommandType.absoluteDistance => 'set absolute distance mode',
      GCodeCommandType.incrementalDistance => 'set incremental distance mode',
      GCodeCommandType.inches => 'set units to inches',
      GCodeCommandType.millimeters => 'set units to millimeters',
      GCodeCommandType.planeXY => 'select XY plane',
      GCodeCommandType.planeXZ => 'select XZ plane',
      GCodeCommandType.planeYZ => 'select YZ plane',

      // Feed rate modes
      GCodeCommandType.inverseTimeFeedRate => 'set inverse time feed rate mode',
      GCodeCommandType.unitsPerMinuteFeedRate =>
        'set units per minute feed rate mode',
      GCodeCommandType.feedPerRevolution => 'set feed per revolution mode',
      GCodeCommandType.constantSurfaceSpeed =>
        'set constant surface speed mode',
      GCodeCommandType.rpmMode => 'set RPM mode',

      // Tool management
      GCodeCommandType.toolLengthOffset => _formatTloNl(command),
      GCodeCommandType.dynamicToolLengthOffset =>
        'apply dynamic tool length offset',
      GCodeCommandType.additionalToolLengthOffset => _formatTloNl(
        command,
        prefix: 'apply additional tool length offset',
      ),
      GCodeCommandType.cancelToolLengthOffset => 'cancel tool length offset',
      GCodeCommandType.cutterCompOff => 'cancel cutter compensation',

      // Coordinate systems
      GCodeCommandType.workCoordinateSystem => _formatWcsNl(command),
      GCodeCommandType.coordinateSystemData => _formatG10Nl(command),
      GCodeCommandType.coordinateOffset => _formatCoordOffset(command),
      GCodeCommandType.clearCoordinateOffset =>
        'clear coordinate system offset',

      // Home / machine coordinates
      GCodeCommandType.homeReturn => _formatHomeReturn(command),
      GCodeCommandType.homeReturn2 => _formatHomeReturn2(command),
      GCodeCommandType.storeHome => 'store home position',
      GCodeCommandType.storeHome2 => 'store home position 2',
      GCodeCommandType.machineCoordinateMove => 'machine coordinate move',

      // Dwell
      GCodeCommandType.dwell => _formatDwellNl(command),

      // Lathe
      GCodeCommandType.latheDiameter => 'set lathe diameter mode',
      GCodeCommandType.latheRadius => 'set lathe radius mode',

      // Other modal
      GCodeCommandType.exactPathMode => 'set exact path mode',
      GCodeCommandType.scaling => 'enable scaling',
      GCodeCommandType.scalingCancel => 'cancel scaling',
      GCodeCommandType.arcIncrementalMode => 'set arc IJK incremental mode',

      // Specific M-codes (operator intervention)
      GCodeCommandType.pause => 'pause program',
      GCodeCommandType.optionalPause => 'optional pause',
      GCodeCommandType.toolChange => _formatToolChangeNl(command),

      // M-codes, comments, unknown
      GCodeCommandType.mCode => _formatMCode(command),
      GCodeCommandType.comment || GCodeCommandType.empty => '',
      GCodeCommandType.unknown => _formatUnknownWithModal(command, modalState),
    };
  }

  String _formatMotion(
    String verb,
    GCodeCommand command,
    GCodeModalState? state, {
    required bool isFeedMove,
  }) {
    final coords = _coordString(command);
    final feed = _feedString(command, state, isFeedMove: isFeedMove);
    if (coords.isEmpty) return verb;
    return '$verb to $coords$feed';
  }

  String _formatArc(String verb, GCodeCommand command, GCodeModalState? state) {
    final coords = _destCoords(command);
    final center = _centerCoords(command);
    final feed = _feedString(command, state, isFeedMove: true);

    final parts = <String>[verb];
    if (coords.isNotEmpty) {
      parts.add('to $coords');
    }
    if (center.isNotEmpty) {
      parts.add('center $center');
    }

    return '${parts.join(' ')}$feed';
  }

  String _formatUnknownWithModal(GCodeCommand command, GCodeModalState? state) {
    if (state == null) return command.rawCommand;

    final hasCoords =
        command.hasParameter('X') ||
        command.hasParameter('Y') ||
        command.hasParameter('Z');
    if (!hasCoords) return command.rawCommand;

    final prefix = '(${state.motionMode.gCode}) ';
    final isArc =
        state.motionMode == MotionMode.arcCW ||
        state.motionMode == MotionMode.arcCCW;
    final isFeedMove = state.motionMode != MotionMode.rapid;

    if (isArc) {
      final verb = switch (state.motionMode) {
        MotionMode.arcCW => 'clockwise arc',
        MotionMode.arcCCW => 'counter-clockwise arc',
        _ => '',
      };
      return '$prefix${_formatArc(verb, command, state)}';
    }

    final verb = switch (state.motionMode) {
      MotionMode.rapid => 'rapid move',
      MotionMode.linear => 'linear feed',
      _ => '',
    };

    return '$prefix${_formatMotion(verb, command, state, isFeedMove: isFeedMove)}';
  }

  String _formatHomeReturn(GCodeCommand command) {
    final coords = _destCoords(command);
    if (coords.isEmpty) return 'return to home position';
    return 'return to home position via $coords';
  }

  String _formatHomeReturn2(GCodeCommand command) {
    final coords = _destCoords(command);
    if (coords.isEmpty) return 'return to home position 2';
    return 'return to home position 2 via $coords';
  }

  String _formatMCode(GCodeCommand command) {
    final m = command.getParameter('M');
    if (m == null) return command.rawCommand;

    final mCode = m.toInt();
    final s = command.getParameter('S');
    final t = command.getParameter('T');

    return switch (mCode) {
      0 => 'pause program',
      1 => 'optional pause',
      2 || 30 => 'end program',
      3 =>
        s != null
            ? 'start spindle clockwise at ${_formatGroupedInt(s)} RPM'
            : 'start spindle clockwise',
      4 =>
        s != null
            ? 'start spindle counter-clockwise at ${_formatGroupedInt(s)} RPM'
            : 'start spindle counter-clockwise',
      5 => 'stop spindle',
      6 => t != null ? 'tool change to tool ${t.toInt()}' : 'tool change',
      7 => 'coolant mist on',
      8 => 'coolant flood on',
      9 => 'coolant off',
      _ => command.rawCommand,
    };
  }

  String _formatToolChangeNl(GCodeCommand command) {
    final t = command.getParameter('T');
    if (t != null) return 'tool change to tool ${t.toInt()}';
    return 'tool change';
  }

  String _feedString(
    GCodeCommand command,
    GCodeModalState? state, {
    required bool isFeedMove,
  }) {
    if (!isFeedMove) return '';

    // Explicit F on the line
    final f = command.getParameter('F');
    if (f != null) return ' at F=${_formatNum(f)}';

    // Modal feed rate
    if (state != null && state.feedRate > 0) {
      return ' at F=${_formatNum(state.feedRate)}';
    }

    return '';
  }

  String _coordString(GCodeCommand command) {
    final parts = <String>[];
    for (final p in ['X', 'Y', 'Z']) {
      final v = command.getParameter(p);
      if (v != null) parts.add('$p=${_formatNum(v)}');
    }
    return parts.join(' ');
  }

  String _destCoords(GCodeCommand command) {
    final parts = <String>[];
    for (final p in ['X', 'Y', 'Z']) {
      final v = command.getParameter(p);
      if (v != null) parts.add('$p=${_formatNum(v)}');
    }
    return parts.join(' ');
  }

  String _centerCoords(GCodeCommand command) {
    final parts = <String>[];
    for (final p in ['I', 'J', 'K']) {
      final v = command.getParameter(p);
      if (v != null) parts.add('$p=${_formatNum(v)}');
    }
    return parts.join(' ');
  }

  String _formatDwellNl(GCodeCommand command) {
    final p = command.getParameter('P');
    if (p != null) return 'dwell ${_formatNum(p)} seconds';
    return 'dwell';
  }

  String _formatProbe(String verb, GCodeCommand command) {
    final coords = _destCoords(command);
    final f = command.getParameter('F');
    final feed = f != null ? ' at F=${_formatNum(f)}' : '';
    if (coords.isEmpty) return verb;
    return '$verb to $coords$feed';
  }

  String _formatCannedCycle(String verb, GCodeCommand command) {
    final coords = _destCoords(command);
    if (coords.isEmpty) return verb;
    return '$verb at $coords';
  }

  String _formatWcsNl(GCodeCommand command) {
    final g = command.getParameter('G');
    if (g == null) return 'select work coordinate system';
    final wcsNum = _gToWcsNumber(g);
    return 'select work coordinate system $wcsNum';
  }

  String _formatG10Nl(GCodeCommand command) {
    final l = command.getParameter('L');
    final p = command.getParameter('P');
    final coords = _destCoords(command);
    final verb = switch (l?.toInt()) {
      2 => 'set work offset',
      20 => 'redefine work offset',
      1 || 10 || 11 => 'set tool table entry',
      _ => 'set coordinate data',
    };
    final pStr = p != null ? ' P=${p.toInt()}' : '';
    final coordStr = coords.isNotEmpty ? ' to $coords' : '';
    return '$verb$pStr$coordStr';
  }

  String _formatTloNl(
    GCodeCommand command, {
    String prefix = 'apply tool length offset',
  }) {
    final h = command.getParameter('H');
    if (h != null) return '$prefix H=${h.toInt()}';
    return prefix;
  }

  String _formatCoordOffset(GCodeCommand command) {
    final coords = _destCoords(command);
    if (coords.isEmpty) return 'set coordinate system offset';
    return 'set coordinate system offset to $coords';
  }
}

/// Format a number, stripping trailing zeros.
String _formatNum(double value) {
  if (value == value.truncateToDouble()) {
    return value.toInt().toString();
  }
  return value.toString();
}

/// Format a double as a grouped integer (e.g. 12000.0 → "12,000").
/// Truncates to int, then inserts comma thousand separators.
String _formatGroupedInt(double value) {
  final digits = value.toInt().toString();
  final buf = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buf.write(',');
    buf.write(digits[i]);
  }
  return buf.toString();
}
