import 'dart:math';
import 'package:vector_math/vector_math_64.dart' as vm;
import 'axis.dart';
import 'bounding_box.dart';
import 'gcode_comments.dart';
import 'gcode_modal_state.dart';
import 'point.dart';
import 'point_of_interest.dart';
import 'spindle_mode.dart';

/// Millimetres per inch, for words read under `G20`.
const double _millimetresPerInch = 25.4;

/// A word: a letter and the number after it. grblHAL drops whitespace
/// before it reads a block, so `G0X1`, `G0 X 1` and tabs all read alike.
final RegExp _wordPattern = RegExp(r'([A-Z])([+-]?(?:\d+\.?\d*|\.\d+))');
final RegExp _whitespace = RegExp(r'\s+');

// G code numbers the parser acts on.
const double _rapid = 0;
const double _linear = 1;
const double _clockwise = 2;
const double _counterClockwise = 3;
const double _goHome = 28;
const double _goSecondHome = 30;
const double _absoluteOverride = 53;
const double _cancelMotion = 80;
const double _setOrigin = 92;

/// Straight probes, `G38.2`–`G38.5`.
final Set<double> _probes = {38.2, 38.3, 38.4, 38.5};

/// Codes whose axis words set an offset or a stored point, so the tool does
/// not move: `G10` (any `L`), `G28.1`, `G30.1`, and `G43.1`.
final Set<double> _settingCodes = {10, 28.1, 30.1, 43.1};

// M code numbers that set the spindle.
const double _spindleClockwise = 3;
const double _spindleCounterClockwise = 4;
const double _spindleOff = 5;
const double _pause = 0;
const double _optionalPause = 1;
const double _toolChange = 6;

const List<Axis> _axes = [Axis.x, Axis.y, Axis.z];

/// The frame an axis of a position is held in (§spec:pre-run-validation).
enum AxisFrame {
  /// An offset from the start position, the machine position at which the
  /// run begins. Every axis is in it until a word names the axis.
  startRelative,

  /// In work coordinates: the position an absolute word names.
  work,

  /// In machine coordinates, after `G53` named it.
  machine,

  /// Not known: after a probe, or after `G28`/`G30` went to a stored point.
  unknown,
}

/// The range an axis's positions span in one frame.
typedef AxisRange = ({double min, double max});

/// Reads a program into the toolpath its moves trace, in work coordinates
/// and millimetres.
///
/// Each axis word is resolved through the distance mode (`G90`/`G91`) and
/// the units (`G20`/`G21`) in force on its line, so the scene and the
/// envelope check read where the tool goes. A program that sets neither
/// mode before a move runs in the controller's, which [startDistanceMode]
/// and [startUnits] carry; they default to the power-on modes.
///
/// Each axis starts at the start position, as an offset from it. An
/// absolute word puts the axis in work coordinates, and a `G53` word in
/// machine coordinates. An axis a probe or `G28`/`G30` moves is unknown
/// until an absolute or `G53` word names it. An incremental move keeps the
/// axis in its frame. A move carries the axes it holds in each frame, so
/// no consumer reads them as work coordinates.
class GCodeParser {
  GCodeParser({
    DistanceMode startDistanceMode = .absolute,
    UnitMode startUnits = .millimeters,
  }) : _distanceMode = startDistanceMode,
       _units = startUnits;

  DistanceMode _distanceMode;
  UnitMode _units;

  /// The motion that bare axis words make. Power-on is G0. G80 and G38.x
  /// leave none that draws a segment.
  GCodeParserCommandType? _motionMode = .rapidMove;

  /// Whether a G38.x probe is the modal motion.
  bool _probing = false;

  vm.Vector3 _currentPosition = vm.Vector3.zero();
  final Map<Axis, AxisFrame> _frames = {
    for (final axis in _axes) axis: .startRelative,
  };

  /// Whether an incremental move has moved an axis away from the start.
  bool _dependsOnStartPosition = false;
  double _currentFeedRate = 0.0;
  SpindleMode _currentSpindleMode = .off;
  double _currentSpindleSpeed = 0.0;

  /// Parse G-code from string content
  GCodePath parseString(String content) {
    final lines = content.split('\n');

    return _parseLines(lines);
  }

  GCodePath _parseLines(List<String> lines) {
    final commands = <GCodeParserCommand>[];
    final pois = <PointOfInterest>[];
    final minBounds = <Axis, double>{};
    final maxBounds = <Axis, double>{};
    final frameBounds = <AxisFrame, Map<Axis, AxisRange>>{
      .startRelative: {},
      .work: {},
      .machine: {},
    };

    for (int i = 0; i < lines.length; i++) {
      // The code is what the sender sends, so the preview and every check
      // built on it see each move the controller makes. A block-delete
      // slash runs the block while block delete is off.
      final line = GCodeComments.withoutBlockDelete(
        GCodeComments.strip(lines[i]),
      );
      if (line.isEmpty) continue;

      final lineNumber = i + 1;
      final (command, poi) = _parseLine(line, lineNumber);
      if (poi != null) pois.add(poi);
      if (command == null) continue;
      commands.add(command);

      for (final (index, axis) in _axes.indexed) {
        final frame = command.frameOf(axis);
        if (frame == .unknown) continue;
        final value = command.position[index];
        final ranges = frameBounds[frame]!;
        final range = ranges[axis];
        ranges[axis] = (
          min: min(range?.min ?? value, value),
          max: max(range?.max ?? value, value),
        );
        // These bounds are the job envelope of a program that does not
        // depend on its start, so a start-relative position, which stays at
        // the start, counts from work zero.
        if (frame == .machine) continue;
        minBounds[axis] = min(minBounds[axis] ?? value, value);
        maxBounds[axis] = max(maxBounds[axis] ?? value, value);
      }
    }

    vm.Vector3 corner(Map<Axis, double> bound) =>
        vm.Vector3(bound[Axis.x] ?? 0, bound[Axis.y] ?? 0, bound[Axis.z] ?? 0);

    return GCodePath.fromBounds(
      motionCommands: commands,
      pointsOfInterest: pois,
      minBounds: corner(minBounds),
      maxBounds: corner(maxBounds),
      totalOperations: commands.length,
      frameBounds: frameBounds,
      dependsOnStartPosition: _dependsOnStartPosition,
    );
  }

  /// Reads one line: the move it makes, if any, and the point of interest
  /// it names (M0, M1, M6, G28, G30), placed where the line starts.
  (GCodeParserCommand?, PointOfInterest?) _parseLine(
    String line,
    int lineNumber,
  ) {
    final before = vm.Vector3.copy(_currentPosition);
    final framesBefore = _framesOutsideWork();
    final words = [
      for (final match in _wordPattern.allMatches(
        line.toUpperCase().replaceAll(_whitespace, ''),
      ))
        (letter: match.group(1)!, value: double.parse(match.group(2)!)),
    ];

    final axisWords = <Axis, double>{};
    double? i, j, k;
    double? radius;
    double? feedRate;
    var machineLine = false;
    var setsOrigin = false;
    var setsOffset = false;
    HomeReturnCommand? home;
    PointOfInterestType? poiType;

    for (final (:letter, :value) in words) {
      switch (letter) {
        case 'G':
          final name = 'G${_codeText(value)}';
          _distanceMode = DistanceMode.fromGCode(name) ?? _distanceMode;
          _units = UnitMode.fromGCode(name) ?? _units;
          switch (value) {
            case _rapid:
              _setMotion(.rapidMove);
            case _linear:
              _setMotion(.linearMove);
            case _clockwise:
              _setMotion(.clockwiseArc);
            case _counterClockwise:
              _setMotion(.counterClockwiseArc);
            case _cancelMotion:
              _setMotion(null);
            case _absoluteOverride:
              machineLine = true;
            case _setOrigin:
              setsOrigin = true;
            case _goHome:
              home = .g28;
            case _goSecondHome:
              home = .g30;
            default:
              if (_probes.contains(value)) {
                _motionMode = null;
                _probing = true;
              }
              if (_settingCodes.contains(value)) setsOffset = true;
          }
        case 'X':
          axisWords[Axis.x] = value;
        case 'Y':
          axisWords[Axis.y] = value;
        case 'Z':
          axisWords[Axis.z] = value;
        case 'I':
          i = value;
        case 'J':
          j = value;
        case 'K':
          k = value;
        case 'R':
          radius = value;
        case 'F':
          feedRate = value;
        case 'S':
          _currentSpindleSpeed = value;
        case 'M':
          switch (value) {
            case _spindleClockwise:
              _currentSpindleMode = .clockwise;
            case _spindleCounterClockwise:
              _currentSpindleMode = .counterClockwise;
            case _spindleOff:
              _currentSpindleMode = .off;
            case _pause:
              poiType = .pause;
            case _optionalPause:
              poiType = .optionalPause;
            case _toolChange:
              poiType = .toolChange;
          }
      }
    }
    if (home != null) poiType = .homeReturn;

    // A mode word takes effect for the whole line, wherever it stands, so
    // the words resolve once every word has been read.
    final scale = _units == .inches ? _millimetresPerInch : 1.0;
    if (feedRate != null) _currentFeedRate = feedRate * scale;
    // I, J and K are offsets from the arc's start in either distance mode.
    final center = (i != null || j != null || k != null)
        ? vm.Vector3((i ?? 0) * scale, (j ?? 0) * scale, (k ?? 0) * scale)
        : null;
    if (radius != null) radius *= scale;

    GCodeParserCommandType? commandType;
    vm.Vector3? intermediate;
    Map<Axis, AxisFrame> intermediateFrames = const {};
    if (axisWords.isEmpty || setsOffset) {
      // A setting moves nothing, and neither does a line with no axis word.
    } else if (setsOrigin) {
      // G92 names the current position, so the words are where the tool
      // now is in work coordinates, whatever the distance mode.
      for (final MapEntry(key: axis, value: word) in axisWords.entries) {
        _place(axis, word * scale, .work);
      }
    } else if (home != null) {
      _moveTo(axisWords, scale, machine: false);
      commandType = .rapidMove;
      intermediate = vm.Vector3.copy(_currentPosition);
      intermediateFrames = _framesOutsideWork();
    } else if (_probing) {
      // A probe stops where it touches, which the program cannot know.
      for (final axis in axisWords.keys) {
        _frames[axis] = .unknown;
      }
    } else if (_motionMode case final mode?) {
      // G53 runs only with G0 or G1, so the controller refuses it with an
      // arc and the tool stays where it was.
      final arc = mode == .clockwiseArc || mode == .counterClockwiseArc;
      if (!(machineLine && arc)) {
        _moveTo(axisWords, scale, machine: machineLine);
        commandType = mode;
      }
    }
    // After G80 grblHAL refuses axis words (Status_GcodeAxisWordsExist), so
    // the tool stays where it was.

    final command = commandType == null
        ? null
        : GCodeParserCommand(
            type: commandType,
            position: vm.Vector3.copy(_currentPosition),
            center: center,
            radius: radius,
            feedRate: _currentFeedRate,
            lineNumber: lineNumber,
            spindleMode: _currentSpindleMode,
            spindleSpeed: _currentSpindleSpeed,
            machineAxes: _axesIn(.machine),
            unknownAxes: _axesIn(.unknown),
            startRelativeAxes: _axesIn(.startRelative),
          );

    // G28 and G30 end at a stored point on every axis, which the program
    // does not name.
    if (home != null) {
      for (final axis in _axes) {
        _frames[axis] = .unknown;
      }
    }

    final poi = poiType == null
        ? null
        : PointOfInterest(
            type: poiType,
            position: Point.xyz(before.x, before.y, before.z),
            lineIndex: lineNumber,
            rawLine: line,
            homeReturnCommand: home,
            intermediatePoint: intermediate == null
                ? null
                : Point.xyz(intermediate.x, intermediate.y, intermediate.z),
            frames: framesBefore,
            intermediateFrames: intermediateFrames,
          );

    return (command, poi);
  }

  void _setMotion(GCodeParserCommandType? mode) {
    _motionMode = mode;
    _probing = false;
  }

  /// Moves the tracked position by [axisWords]. A `G53` word is a machine
  /// coordinate. Otherwise an absolute word is a work coordinate, and an
  /// incremental one keeps the frame the axis was in.
  ///
  /// An incremental word that moves a start-relative axis makes the
  /// program depend on its start position. A zero word leaves the axis at
  /// the start, which lies inside the envelope whenever the machine does.
  void _moveTo(
    Map<Axis, double> axisWords,
    double scale, {
    required bool machine,
  }) {
    final incremental = _distanceMode == .incremental;
    for (final MapEntry(key: axis, value: word) in axisWords.entries) {
      final index = _axes.indexOf(axis);
      if (machine) {
        _place(axis, word * scale, .machine);
      } else if (incremental) {
        final frame = _frames[axis]!;
        if (frame == .startRelative && word != 0) {
          _dependsOnStartPosition = true;
        }
        _place(axis, _currentPosition[index] + word * scale, frame);
      } else {
        _place(axis, word * scale, .work);
      }
    }
  }

  void _place(Axis axis, double value, AxisFrame frame) {
    final index = _axes.indexOf(axis);
    _currentPosition = vm.Vector3.copy(_currentPosition)..[index] = value;
    _frames[axis] = frame;
  }

  /// The frame of each axis not in work coordinates, as a point of
  /// interest holds them.
  Map<Axis, AxisFrame> _framesOutsideWork() => {
    for (final MapEntry(key: axis, value: frame) in _frames.entries)
      if (frame != .work) axis: frame,
  };

  Set<Axis> _axesIn(AxisFrame frame) => {
    for (final axis in _axes)
      if (_frames[axis] == frame) axis,
  };

  /// The code number as a G word writes it: `1` for `G01` or `G1.0`.
  static String _codeText(double value) => value == value.truncateToDouble()
      ? value.toInt().toString()
      : value.toString();
}

enum GCodeParserCommandType {
  rapidMove, // G0
  linearMove, // G1
  clockwiseArc, // G2
  counterClockwiseArc, // G3
}

class GCodeParserCommand {
  final GCodeParserCommandType type;

  /// The end of the move. An axis in [machineAxes] holds a machine
  /// coordinate, an axis in [unknownAxes] holds no position, an axis in
  /// [startRelativeAxes] an offset from the start position, and every
  /// other axis a work coordinate.
  final vm.Vector3 position;
  final vm.Vector3? center; // I,J,K values for arcs (relative to start point)
  final double? radius; // R value for arcs
  final double feedRate;
  final int lineNumber;
  final SpindleMode spindleMode;
  final double spindleSpeed;

  /// Axes whose [position] is a machine coordinate, named by `G53`.
  final Set<Axis> machineAxes;

  /// Axes whose [position] the program cannot know, after a probe or
  /// `G28`/`G30`.
  final Set<Axis> unknownAxes;

  /// Axes whose [position] is an offset from the start position: no
  /// absolute or `G53` word has named them yet.
  final Set<Axis> startRelativeAxes;

  const GCodeParserCommand({
    required this.type,
    required this.position,
    this.center,
    this.radius,
    this.feedRate = 0,
    required this.lineNumber,
    this.spindleMode = .off,
    this.spindleSpeed = 0,
    this.machineAxes = const {},
    this.unknownAxes = const {},
    this.startRelativeAxes = const {},
  });

  /// Returns the frame [axis] of [position] is held in.
  AxisFrame frameOf(Axis axis) {
    if (machineAxes.contains(axis)) return .machine;
    if (unknownAxes.contains(axis)) return .unknown;
    if (startRelativeAxes.contains(axis)) return .startRelative;
    return .work;
  }

  /// Whether every axis of [position] is a work coordinate.
  bool get inWorkCoordinates =>
      machineAxes.isEmpty && unknownAxes.isEmpty && startRelativeAxes.isEmpty;

  @override
  String toString() =>
      'GCodeParserCommand(${type.name}, pos: $position, line: $lineNumber)';
}

class GCodePath {
  final List<GCodeParserCommand> motionCommands;

  /// Non-motion events (pauses, tool changes, home returns) with positions.
  final List<PointOfInterest> pointsOfInterest;

  /// Axis-aligned bounding box of all command positions
  final BoundingBox bounds;

  final int totalOperations;

  /// The range of each axis's move ends in each known frame, by frame. An
  /// axis with no move end in a frame has no range there.
  final Map<AxisFrame, Map<Axis, AxisRange>> frameBounds;

  /// Whether an incremental move resolves an axis from the start position,
  /// so where the program goes depends on where it starts
  /// (§spec:pre-run-validation).
  final bool dependsOnStartPosition;

  const GCodePath({
    required this.motionCommands,
    this.pointsOfInterest = const [],
    required this.bounds,
    required this.totalOperations,
    this.frameBounds = const {},
    this.dependsOnStartPosition = false,
  });

  /// Factory constructor to create GCodePath from min/max vectors
  factory GCodePath.fromBounds({
    required List<GCodeParserCommand> motionCommands,
    List<PointOfInterest> pointsOfInterest = const [],
    required vm.Vector3 minBounds,
    required vm.Vector3 maxBounds,
    required int totalOperations,
    Map<AxisFrame, Map<Axis, AxisRange>> frameBounds = const {},
    bool dependsOnStartPosition = false,
  }) {
    return GCodePath(
      motionCommands: motionCommands,
      pointsOfInterest: pointsOfInterest,
      bounds: BoundingBox(minBounds: minBounds, maxBounds: maxBounds),
      totalOperations: totalOperations,
      frameBounds: frameBounds,
      dependsOnStartPosition: dependsOnStartPosition,
    );
  }
}
