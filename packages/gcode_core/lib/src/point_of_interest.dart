import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

import 'axis.dart';
import 'gcode_parser.dart';
import 'point.dart';

/// Classification of G-code points of interest detected during parsing.
enum PointOfInterestType {
  /// M0 — program pause (unconditional stop)
  pause,

  /// M1 — optional stop (operator-controlled)
  optionalPause,

  /// M6 — tool change
  toolChange,

  /// G28 or G30 — return to home/reference position
  homeReturn,
}

/// Discriminates between G28 and G30 home return commands.
///
/// G28 stores/recalls position via EEPROM slot 1 (reported in `$#` response).
/// G30 stores/recalls position via EEPROM slot 2 (reported in `$#` response).
enum HomeReturnCommand { g28, g30 }

/// A non-motion event detected in a G-code program at a known position.
///
/// Points of interest mark locations where the machine pauses, changes tools,
/// or returns home. The [position] reflects the modal machine state at the
/// line where the POI was encountered.
///
/// For [PointOfInterestType.homeReturn] POIs:
/// - [homeReturnCommand] discriminates G28 vs G30.
/// - [intermediatePoint] carries any explicit axis words from the command
///   (e.g., `G28 X0 Y0` moves to X0 Y0 first, then to the stored position).
///   Unspecified axes inherit from the current modal position.
///   Null when the command has no axis words (direct move to stored position).
@immutable
class PointOfInterest extends Equatable {
  final PointOfInterestType type;

  /// Machine position from modal state at time of encounter.
  final Point position;

  /// 1-based file line number.
  final int lineIndex;

  /// Original G-code line text (trimmed).
  final String rawLine;

  /// Which home return command (G28 or G30). Null for non-homeReturn POIs.
  final HomeReturnCommand? homeReturnCommand;

  /// Intermediate point from G28/G30 axis words. The machine moves here
  /// first, then to the stored EEPROM position. Null when no axis words
  /// are present or for non-homeReturn POIs.
  final Point? intermediatePoint;

  /// The frame each axis of [position] is in (§spec:pre-run-validation).
  /// An axis it does not name is in work coordinates.
  final Map<Axis, AxisFrame> frames;

  /// The frame each axis of [intermediatePoint] is in, like [frames].
  final Map<Axis, AxisFrame> intermediateFrames;

  const PointOfInterest({
    required this.type,
    required this.position,
    required this.lineIndex,
    required this.rawLine,
    this.homeReturnCommand,
    this.intermediatePoint,
    this.frames = const {},
    this.intermediateFrames = const {},
  });

  /// Resolve the final EEPROM destination for a homeReturn POI.
  ///
  /// [destinations] maps [HomeReturnCommand] to the stored position
  /// (queried from the controller via `$#`). Returns null if this POI
  /// is not a homeReturn or the destination is not in the map.
  Point? resolveHomeReturnDestination(
    Map<HomeReturnCommand, Point> destinations,
  ) {
    if (type != PointOfInterestType.homeReturn || homeReturnCommand == null) {
      return null;
    }
    return destinations[homeReturnCommand!];
  }

  @override
  List<Object?> get props => [
    type,
    position,
    lineIndex,
    rawLine,
    homeReturnCommand,
    intermediatePoint,
    frames,
    intermediateFrames,
  ];

  @override
  String toString() =>
      'PointOfInterest(${type.name}, pos: $position, line: $lineIndex)';
}
