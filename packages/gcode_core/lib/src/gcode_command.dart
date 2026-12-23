import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

import 'gcode_comments.dart';
import 'point_of_interest.dart';

/// G-code command value object
///
/// Represents a parsed G-code command with parameters and metadata.
/// Immutable value object with parsing and validation capabilities.
@immutable
class GCodeCommand extends Equatable {
  final String rawCommand;
  final GCodeCommandType commandType;
  final int lineNumber;
  final Map<String, double> parameters;
  final String? comment;

  GCodeCommand({
    required this.rawCommand,
    required this.commandType,
    required this.lineNumber,
    Map<String, double> parameters = const {},
    this.comment,
  }) : parameters = Map.unmodifiable(parameters);

  /// Create GCodeCommand with validation
  factory GCodeCommand.create({
    required String rawCommand,
    required GCodeCommandType commandType,
    required int lineNumber,
    Map<String, double> parameters = const {},
    String? comment,
  }) {
    // Validate line number is positive
    if (lineNumber <= 0) {
      throw ArgumentError('Line number must be positive');
    }

    // Validate raw command is not empty for non-empty types
    if (rawCommand.isEmpty && commandType != .empty) {
      throw ArgumentError(
        'Raw command cannot be empty for non-empty command types',
      );
    }

    return GCodeCommand(
      rawCommand: rawCommand,
      commandType: commandType,
      lineNumber: lineNumber,
      parameters: Map.unmodifiable(parameters),
      comment: comment,
    );
  }

  /// Parse G-code command from string
  factory GCodeCommand.parse(String line, int lineNumber) {
    final trimmed = line.trim();

    // Handle empty lines
    if (trimmed.isEmpty) {
      return GCodeCommand.create(
        rawCommand: '',
        commandType: .empty,
        lineNumber: lineNumber,
      );
    }

    // Handle comment-only lines
    if (trimmed.startsWith(';')) {
      final comment = trimmed.substring(1).trim();

      return GCodeCommand.create(
        rawCommand: trimmed,
        commandType: .comment,
        lineNumber: lineNumber,
        comment: comment,
      );
    }

    // Split command and comment
    final parts = trimmed.split(';');
    final commandPart = GCodeComments.withoutBlockDelete(
      GCodeComments.strip(trimmed),
    );
    final comment = parts.length > 1 ? parts[1].trim() : null;

    if (commandPart.isEmpty) {
      return GCodeCommand.create(
        rawCommand: trimmed,
        commandType: .comment,
        lineNumber: lineNumber,
        comment: comment,
      );
    }

    // Parse command type and parameters
    final commandType = _parseCommandType(commandPart);
    final parameters = _parseParameters(commandPart);

    return GCodeCommand.create(
      rawCommand: trimmed,
      commandType: commandType,
      lineNumber: lineNumber,
      parameters: parameters,
      comment: comment,
    );
  }

  @override
  List<Object?> get props => [
    rawCommand,
    commandType,
    lineNumber,
    parameters,
    comment,
  ];

  @override
  String toString() => rawCommand;

  /// Check if this is a movement command
  bool get isMovementCommand => switch (commandType) {
    .rapid || .linear || .arcClockwise || .arcCounterClockwise => true,
    _ => false,
  };

  /// Check if this is an arc command
  bool get isArcCommand {
    return commandType == .arcClockwise || commandType == .arcCounterClockwise;
  }

  /// Check if command has specific parameter
  bool hasParameter(String parameter) {
    return parameters.containsKey(parameter.toUpperCase());
  }

  /// Get parameter value with optional default
  double? getParameter(String parameter, {double? defaultValue}) {
    return parameters[parameter.toUpperCase()] ?? defaultValue;
  }

  /// Parse command type from command string
  static GCodeCommandType _parseCommandType(String command) {
    final upperCommand = command.toUpperCase();

    // Extract the first G-code word for matching
    // Handle G53 specially — it's a non-modal prefix
    if (upperCommand.startsWith('G53')) return .machineCoordinateMove;

    if (upperCommand.startsWith('G0 ') || upperCommand == 'G0') {
      return .rapid;
    } else if (upperCommand.startsWith('G1 ') || upperCommand == 'G1') {
      return .linear;
    } else if (upperCommand.startsWith('G2 ') || upperCommand == 'G2') {
      return .arcClockwise;
    } else if (upperCommand.startsWith('G3 ') || upperCommand == 'G3') {
      return .arcCounterClockwise;
    }

    // Non-motion G-codes
    if (upperCommand.startsWith('G')) {
      final gCode = _extractGCode(upperCommand);
      final type = _gCodeMap[gCode];
      if (type != null) return type;
    }

    if (upperCommand.startsWith('M')) {
      final mCode = _extractMCode(upperCommand);
      if (mCode != null) {
        final type = _mCodeMap[mCode];
        if (type != null) return type;
      }
      return .mCode;
    }

    return .unknown;
  }

  /// Extract the G-code word (e.g., "G90" from "G90 X10", "G28.1" from
  /// "G28.1"). Handles both integer and decimal sub-codes.
  static String _extractGCode(String upperCommand) {
    final match = RegExp(r'G\d+(?:\.\d+)?').firstMatch(upperCommand);
    return match?.group(0) ?? '';
  }

  /// Map of non-motion G-code strings to command types.
  ///
  /// Motion codes G0–G3 are handled by prefix matching in
  /// [_parseCommandType]; everything else is looked up here.
  static const _gCodeMap = <String, GCodeCommandType>{
    // Non-modal commands
    'G4': GCodeCommandType.dwell,
    'G10': GCodeCommandType.coordinateSystemData,
    'G28': GCodeCommandType.homeReturn,
    'G28.1': GCodeCommandType.storeHome,
    'G30': GCodeCommandType.homeReturn2,
    'G30.1': GCodeCommandType.storeHome2,
    'G92': GCodeCommandType.coordinateOffset,
    'G92.1': GCodeCommandType.clearCoordinateOffset,

    // Motion modes (non G0–G3)
    'G5': GCodeCommandType.cubicSpline,
    'G5.1': GCodeCommandType.quadraticSpline,
    'G33': GCodeCommandType.threading,
    'G38.2': GCodeCommandType.probeToward,
    'G38.3': GCodeCommandType.probeTowardNoError,
    'G38.4': GCodeCommandType.probeAway,
    'G38.5': GCodeCommandType.probeAwayNoError,

    // Canned cycles
    'G73': GCodeCommandType.highSpeedPeckDrilling,
    'G76': GCodeCommandType.threadingCycle,
    'G80': GCodeCommandType.cancelCannedCycle,
    'G81': GCodeCommandType.drilling,
    'G82': GCodeCommandType.drillingWithDwell,
    'G83': GCodeCommandType.peckDrilling,
    'G85': GCodeCommandType.boring,
    'G86': GCodeCommandType.boringSpindleStop,
    'G89': GCodeCommandType.boringWithDwell,
    'G98': GCodeCommandType.cannedReturnInitial,
    'G99': GCodeCommandType.cannedReturnR,

    // Plane select (modal group 2)
    'G17': GCodeCommandType.planeXY,
    'G18': GCodeCommandType.planeXZ,
    'G19': GCodeCommandType.planeYZ,

    // Units (modal group 6)
    'G20': GCodeCommandType.inches,
    'G21': GCodeCommandType.millimeters,

    // Lathe modes
    'G7': GCodeCommandType.latheDiameter,
    'G8': GCodeCommandType.latheRadius,

    // Tool management
    'G40': GCodeCommandType.cutterCompOff,
    'G43': GCodeCommandType.toolLengthOffset,
    'G43.1': GCodeCommandType.dynamicToolLengthOffset,
    'G43.2': GCodeCommandType.additionalToolLengthOffset,
    'G49': GCodeCommandType.cancelToolLengthOffset,

    // Scaling
    'G50': GCodeCommandType.scalingCancel,
    'G51': GCodeCommandType.scaling,

    // Machine coordinate move
    'G53': GCodeCommandType.machineCoordinateMove,

    // Work coordinate systems
    'G54': GCodeCommandType.workCoordinateSystem,
    'G55': GCodeCommandType.workCoordinateSystem,
    'G56': GCodeCommandType.workCoordinateSystem,
    'G57': GCodeCommandType.workCoordinateSystem,
    'G58': GCodeCommandType.workCoordinateSystem,
    'G59': GCodeCommandType.workCoordinateSystem,
    'G59.1': GCodeCommandType.workCoordinateSystem,
    'G59.2': GCodeCommandType.workCoordinateSystem,
    'G59.3': GCodeCommandType.workCoordinateSystem,

    // Control modes
    'G61': GCodeCommandType.exactPathMode,

    // Distance modes
    'G90': GCodeCommandType.absoluteDistance,
    'G91': GCodeCommandType.incrementalDistance,
    'G91.1': GCodeCommandType.arcIncrementalMode,

    // Feed rate modes
    'G93': GCodeCommandType.inverseTimeFeedRate,
    'G94': GCodeCommandType.unitsPerMinuteFeedRate,
    'G95': GCodeCommandType.feedPerRevolution,
    'G96': GCodeCommandType.constantSurfaceSpeed,
    'G97': GCodeCommandType.rpmMode,
  };

  /// Extract the integer M-code number from a command string, e.g.
  /// "M6 T2" → 6, "M30" → 30. Returns null if no valid M-code found.
  static int? _extractMCode(String upperCommand) {
    final match = RegExp(r'M(\d+)').firstMatch(upperCommand);
    if (match == null) return null;
    return int.tryParse(match.group(1)!);
  }

  /// Map of specific M-code numbers to dedicated command types.
  ///
  /// M-codes not in this map fall through to [GCodeCommandType.mCode].
  static const _mCodeMap = <int, GCodeCommandType>{
    0: GCodeCommandType.pause,
    1: GCodeCommandType.optionalPause,
    6: GCodeCommandType.toolChange,
  };

  /// Parse parameters from command string
  static Map<String, double> _parseParameters(String command) {
    final parameters = <String, double>{};
    final upperCommand = command.toUpperCase();

    // Regular expression to match parameter patterns like X10.5, Y-20.3, etc.
    final parameterRegex = RegExp(r'([A-Z])([+-]?\d*\.?\d+)');
    final matches = parameterRegex.allMatches(upperCommand);

    for (final match in matches) {
      final letter = match.group(1)!;
      final valueStr = match.group(2)!;

      try {
        final value = double.parse(valueStr);
        parameters[letter] = value;
      } on FormatException {
        // Skip invalid parameters
        continue;
      }
    }

    return parameters;
  }
}

/// Familiarity tier for G-code commands.
///
/// Determines annotation visibility thresholds. Higher tiers are less
/// familiar to operators and more likely to need annotation.
enum FamiliarityTier {
  /// In every program: G0, G1, M3, M4, M5, M30.
  common,

  /// In most programs: G2/G3, G90/G91, G20/G21, M0, M1, M6, F, S, T.
  moderate,

  /// Encountered infrequently: plane select, homing, TLO.
  rare;

  /// Whether this tier meets the given visibility threshold.
  ///
  /// A command is annotated when its tier >= the threshold:
  /// - threshold=common: annotate all
  /// - threshold=moderate: annotate moderate + rare
  /// - threshold=rare: annotate rare only
  bool meetsThreshold(FamiliarityTier threshold) => index >= threshold.index;
}

/// G-code command types
enum GCodeCommandType {
  // Motion commands (modal group 1)
  rapid,
  linear,
  arcClockwise,
  arcCounterClockwise,
  cubicSpline,
  quadraticSpline,
  threading,
  probeToward,
  probeTowardNoError,
  probeAway,
  probeAwayNoError,

  // Canned cycles (modal group 1)
  cancelCannedCycle,
  drilling,
  drillingWithDwell,
  peckDrilling,
  highSpeedPeckDrilling,
  boring,
  boringSpindleStop,
  boringWithDwell,
  threadingCycle,
  cannedReturnInitial,
  cannedReturnR,

  // Distance mode (modal group 6)
  absoluteDistance,
  incrementalDistance,

  // Units (modal group 6)
  inches,
  millimeters,

  // Plane select (modal group 2)
  planeXY,
  planeXZ,
  planeYZ,

  // Feed rate mode (modal group 5)
  inverseTimeFeedRate,
  unitsPerMinuteFeedRate,
  feedPerRevolution,
  constantSurfaceSpeed,
  rpmMode,

  // Tool management (modal group 7 / non-modal)
  toolLengthOffset,
  dynamicToolLengthOffset,
  additionalToolLengthOffset,
  cancelToolLengthOffset,
  cutterCompOff,

  // Coordinate systems (modal group 12)
  workCoordinateSystem,

  // Non-modal actions
  dwell,
  coordinateSystemData,
  homeReturn,
  homeReturn2,
  storeHome,
  storeHome2,
  machineCoordinateMove,
  coordinateOffset,
  clearCoordinateOffset,

  // Lathe modes
  latheDiameter,
  latheRadius,

  // Other modal
  exactPathMode,
  scaling,
  scalingCancel,
  arcIncrementalMode,

  // Specific M-codes (operator intervention points)
  pause,
  optionalPause,
  toolChange,

  // Other
  mCode,
  comment,
  empty,
  unknown;

  /// Display name for UI
  String get displayName => switch (this) {
    .rapid => 'Rapid Move',
    .linear => 'Linear Move',
    .arcClockwise => 'Arc (CW)',
    .arcCounterClockwise => 'Arc (CCW)',
    .cubicSpline => 'Cubic Spline',
    .quadraticSpline => 'Quadratic Spline',
    .threading => 'Threading',
    .probeToward => 'Probe Toward',
    .probeTowardNoError => 'Probe Toward (No Error)',
    .probeAway => 'Probe Away',
    .probeAwayNoError => 'Probe Away (No Error)',
    .cancelCannedCycle => 'Cancel Canned Cycle',
    .drilling => 'Drilling',
    .drillingWithDwell => 'Drilling with Dwell',
    .peckDrilling => 'Peck Drilling',
    .highSpeedPeckDrilling => 'High-Speed Peck Drilling',
    .boring => 'Boring',
    .boringSpindleStop => 'Boring (Spindle Stop)',
    .boringWithDwell => 'Boring with Dwell',
    .threadingCycle => 'Threading Cycle',
    .cannedReturnInitial => 'Canned Return to Initial',
    .cannedReturnR => 'Canned Return to R',
    .absoluteDistance => 'Absolute Distance',
    .incrementalDistance => 'Incremental Distance',
    .inches => 'Inches',
    .millimeters => 'Millimeters',
    .planeXY => 'XY Plane',
    .planeXZ => 'XZ Plane',
    .planeYZ => 'YZ Plane',
    .inverseTimeFeedRate => 'Inverse Time Feed',
    .unitsPerMinuteFeedRate => 'Units/Min Feed',
    .feedPerRevolution => 'Feed/Rev',
    .constantSurfaceSpeed => 'Constant Surface Speed',
    .rpmMode => 'RPM Mode',
    .toolLengthOffset => 'Tool Length Offset',
    .dynamicToolLengthOffset => 'Dynamic Tool Length Offset',
    .additionalToolLengthOffset => 'Additional Tool Length Offset',
    .cancelToolLengthOffset => 'Cancel Tool Length Offset',
    .cutterCompOff => 'Cutter Compensation Off',
    .workCoordinateSystem => 'Work Coordinate System',
    .dwell => 'Dwell',
    .coordinateSystemData => 'Coordinate System Data',
    .homeReturn => 'Home Return',
    .homeReturn2 => 'Home Return 2',
    .storeHome => 'Store Home Position',
    .storeHome2 => 'Store Home Position 2',
    .machineCoordinateMove => 'Machine Coordinate Move',
    .coordinateOffset => 'Coordinate Offset',
    .clearCoordinateOffset => 'Clear Coordinate Offset',
    .latheDiameter => 'Lathe Diameter Mode',
    .latheRadius => 'Lathe Radius Mode',
    .exactPathMode => 'Exact Path Mode',
    .scaling => 'Scaling',
    .scalingCancel => 'Cancel Scaling',
    .arcIncrementalMode => 'Arc Incremental Mode',
    .pause => 'Program Pause',
    .optionalPause => 'Optional Pause',
    .toolChange => 'Tool Change',
    .mCode => 'M-Code',
    .comment => 'Comment',
    .empty => 'Empty',
    .unknown => 'Unknown',
  };

  /// Familiarity tier for visibility threshold filtering.
  ///
  /// Returns null for non-executable lines (comment, empty).
  FamiliarityTier? get familiarityTier => switch (this) {
    .rapid || .linear || .mCode => FamiliarityTier.common,
    .arcClockwise ||
    .arcCounterClockwise ||
    .absoluteDistance ||
    .incrementalDistance ||
    .inches ||
    .millimeters ||
    .dwell ||
    .workCoordinateSystem ||
    .pause ||
    .optionalPause ||
    .toolChange => FamiliarityTier.moderate,
    .planeXY ||
    .planeXZ ||
    .planeYZ ||
    .homeReturn ||
    .homeReturn2 ||
    .storeHome ||
    .storeHome2 ||
    .machineCoordinateMove ||
    .inverseTimeFeedRate ||
    .unitsPerMinuteFeedRate ||
    .feedPerRevolution ||
    .constantSurfaceSpeed ||
    .rpmMode ||
    .toolLengthOffset ||
    .dynamicToolLengthOffset ||
    .additionalToolLengthOffset ||
    .cancelToolLengthOffset ||
    .cutterCompOff ||
    .coordinateSystemData ||
    .coordinateOffset ||
    .clearCoordinateOffset ||
    .probeToward ||
    .probeTowardNoError ||
    .probeAway ||
    .probeAwayNoError ||
    .cubicSpline ||
    .quadraticSpline ||
    .threading ||
    .cancelCannedCycle ||
    .drilling ||
    .drillingWithDwell ||
    .peckDrilling ||
    .highSpeedPeckDrilling ||
    .boring ||
    .boringSpindleStop ||
    .boringWithDwell ||
    .threadingCycle ||
    .cannedReturnInitial ||
    .cannedReturnR ||
    .latheDiameter ||
    .latheRadius ||
    .exactPathMode ||
    .scaling ||
    .scalingCancel ||
    .arcIncrementalMode => FamiliarityTier.rare,
    .comment || .empty => null,
    .unknown => FamiliarityTier.rare,
  };

  /// Point-of-interest type for this command, or null if not a POI.
  ///
  /// POIs are operator intervention points: pauses, tool changes, and
  /// home returns. The overlay uses this to mark lines visually.
  PointOfInterestType? get poiType => switch (this) {
    .pause => PointOfInterestType.pause,
    .optionalPause => PointOfInterestType.optionalPause,
    .toolChange => PointOfInterestType.toolChange,
    .homeReturn || .homeReturn2 => PointOfInterestType.homeReturn,
    _ => null,
  };
}
