import 'dart:math' as math;

import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:meta/meta.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../value_objects/work_envelope.dart';

/// Which boundary the toolpath exceeded on a given axis.
enum BoundDirection {
  /// Toolpath exceeds the minimum (negative) limit.
  belowMin,

  /// Toolpath exceeds the maximum (positive) limit.
  aboveMax,
}

/// Result for a single segment violation check.
///
/// Reports which axes exceeded the work envelope, by how much, in which
/// direction, and the actual machine-coordinate value that caused the
/// violation. Overage amounts are always positive.
@immutable
class SegmentViolation extends Equatable {
  final int segmentIndex;

  /// 1-based file line number from the source G-code.
  final int lineNumber;

  final Set<Axis> violatedAxes;
  final Map<Axis, double> overageAmounts;

  /// Direction of the violation per axis (below min or above max).
  final Map<Axis, BoundDirection> overageDirections;

  /// Actual machine-coordinate values at the point of violation, per axis.
  final Map<Axis, double> actualCoordinates;

  /// Envelope boundary values that were violated, per axis.
  final Map<Axis, double> boundaryValues;

  SegmentViolation({
    required this.segmentIndex,
    required this.lineNumber,
    required Set<Axis> violatedAxes,
    required Map<Axis, double> overageAmounts,
    Map<Axis, BoundDirection>? overageDirections,
    Map<Axis, double>? actualCoordinates,
    Map<Axis, double>? boundaryValues,
  }) : violatedAxes = Set.unmodifiable(violatedAxes),
       overageAmounts = Map.unmodifiable(overageAmounts),
       overageDirections = Map.unmodifiable(overageDirections ?? const {}),
       actualCoordinates = Map.unmodifiable(actualCoordinates ?? const {}),
       boundaryValues = Map.unmodifiable(boundaryValues ?? const {});

  @override
  List<Object?> get props => [
    segmentIndex,
    lineNumber,
    violatedAxes,
    overageAmounts,
    overageDirections,
    actualCoordinates,
    boundaryValues,
  ];

  @override
  String toString() =>
      'SegmentViolation(index: $segmentIndex, axes: $violatedAxes, '
      'overage: $overageAmounts)';
}

/// Result of checking an entire toolpath against a work envelope.
@immutable
class EnvelopeViolationReport extends Equatable {
  final List<SegmentViolation> violations;

  EnvelopeViolationReport({required List<SegmentViolation> violations})
    : violations = List.unmodifiable(violations);

  bool get hasViolations => violations.isNotEmpty;
  int get violationCount => violations.length;

  @override
  List<Object?> get props => [violations];

  @override
  String toString() => 'EnvelopeViolationReport($violationCount violation(s))';
}

/// Pure domain service that checks G-code toolpath endpoints against a work
/// envelope. No IO, no serial connection.
///
/// For linear moves (G0/G1), checks the endpoint.
/// For arc moves (G2/G3), computes the arc bounding box and checks all
/// extremes against the envelope.
///
/// Each axis is placed in machine coordinates by its frame
/// (§spec:pre-run-validation): a work coordinate by the work coordinate
/// offset (MPos = WPos + WCO), a start-relative one by the start position,
/// and a machine coordinate as it stands.
class EnvelopeViolationChecker {
  /// Check all motion commands in [path] against [envelope].
  ///
  /// [wco] is the work coordinate offset. [startPosition] is the machine
  /// position the run begins at. Without it a start-relative axis is not
  /// checked: it holds the start, which lies inside the envelope whenever
  /// the machine does, unless the program depends on its start position.
  EnvelopeViolationReport check({
    required GCodePath path,
    required WorkEnvelope envelope,
    required Point wco,
    Point? startPosition,
  }) {
    final violations = <SegmentViolation>[];
    final placement = _Placement(wco: wco, start: startPosition);

    for (int i = 0; i < path.motionCommands.length; i++) {
      final command = path.motionCommands[i];
      final violation = _checkCommand(i, command, path, envelope, placement);
      if (violation != null) {
        violations.add(violation);
      }
    }

    return EnvelopeViolationReport(violations: violations);
  }

  SegmentViolation? _checkCommand(
    int index,
    GCodeParserCommand command,
    GCodePath path,
    WorkEnvelope envelope,
    _Placement placement,
  ) {
    switch (command.type) {
      case .rapidMove:
      case .linearMove:
        return _checkEndpoint(index, command, envelope, placement);

      // An arc whose ends are not in one placed frame per axis has no
      // centre the program places, so only its end is checked.
      case .clockwiseArc:
      case .counterClockwiseArc:
        final previous = index > 0 ? path.motionCommands[index - 1] : null;
        if (!placement.placesArc(previous, command)) {
          return _checkEndpoint(index, command, envelope, placement);
        }
        return _checkArc(
          index,
          command.lineNumber,
          command,
          path,
          envelope,
          placement.offsetOf(command),
        );
    }
  }

  /// Check the end of [command] against the envelope, each axis placed by
  /// its frame. An axis [placement] cannot place is not checked.
  SegmentViolation? _checkEndpoint(
    int index,
    GCodeParserCommand command,
    WorkEnvelope envelope,
    _Placement placement,
  ) {
    return _checkPoint(
      index,
      command.lineNumber,
      command.position + placement.offsetOf(command),
      envelope,
      skipped: placement.unplacedAxes(command),
    );
  }

  /// Check an arc command by computing its bounding box in machine
  /// coordinates. Both ends are in the frames [offset] places.
  SegmentViolation? _checkArc(
    int index,
    int lineNumber,
    GCodeParserCommand command,
    GCodePath path,
    WorkEnvelope envelope,
    vm.Vector3 offset,
  ) {
    // The arc starts at the previous command's end, or at the start.
    final startWork = index > 0
        ? path.motionCommands[index - 1].position
        : vm.Vector3.zero();
    final endWork = command.position;

    // Arc center is start + I,J,K (relative offsets)
    final ijk = command.center ?? vm.Vector3.zero();
    final centerWork = vm.Vector3(
      startWork.x + ijk.x,
      startWork.y + ijk.y,
      startWork.z + ijk.z,
    );

    // Compute arc bounding box in XY plane, then check all extreme points
    final arcBBox = _computeArcBoundingBox(
      startWork,
      endWork,
      centerWork,
      command.type == .clockwiseArc,
    );

    // Translate bounding box to machine coordinates
    final minMachine = arcBBox.minBounds + offset;
    final maxMachine = arcBBox.maxBounds + offset;

    // Check all extremes of the arc bounding box
    final violatedAxes = <Axis>{};
    final overageAmounts = <Axis, double>{};
    final overageDirections = <Axis, BoundDirection>{};
    final actualCoordinates = <Axis, double>{};
    final boundaryValues = <Axis, double>{};

    _checkAxisRange(
      Axis.x,
      minMachine.x,
      maxMachine.x,
      envelope.bounds.minBounds.x,
      envelope.bounds.maxBounds.x,
      violatedAxes,
      overageAmounts,
      overageDirections,
      actualCoordinates,
      boundaryValues,
    );
    _checkAxisRange(
      Axis.y,
      minMachine.y,
      maxMachine.y,
      envelope.bounds.minBounds.y,
      envelope.bounds.maxBounds.y,
      violatedAxes,
      overageAmounts,
      overageDirections,
      actualCoordinates,
      boundaryValues,
    );
    _checkAxisRange(
      Axis.z,
      minMachine.z,
      maxMachine.z,
      envelope.bounds.minBounds.z,
      envelope.bounds.maxBounds.z,
      violatedAxes,
      overageAmounts,
      overageDirections,
      actualCoordinates,
      boundaryValues,
    );

    if (violatedAxes.isEmpty) return null;

    return SegmentViolation(
      segmentIndex: index,
      lineNumber: lineNumber,
      violatedAxes: violatedAxes,
      overageAmounts: overageAmounts,
      overageDirections: overageDirections,
      actualCoordinates: actualCoordinates,
      boundaryValues: boundaryValues,
    );
  }

  /// Check if a range [minVal, maxVal] on a single axis exceeds
  /// the envelope range [envMin, envMax]. Records the worst overage.
  void _checkAxisRange(
    Axis axis,
    double minVal,
    double maxVal,
    double envMin,
    double envMax,
    Set<Axis> violatedAxes,
    Map<Axis, double> overageAmounts,
    Map<Axis, BoundDirection> overageDirections,
    Map<Axis, double> actualCoordinates,
    Map<Axis, double> boundaryValues,
  ) {
    double overage = 0;
    BoundDirection? direction;
    double? actual;
    double? boundary;

    if (maxVal > envMax + WorkEnvelope.limitTolerance) {
      final aboveMaxOverage = maxVal - envMax;
      if (aboveMaxOverage > overage) {
        overage = aboveMaxOverage;
        direction = BoundDirection.aboveMax;
        actual = maxVal;
        boundary = envMax;
      }
    }
    if (minVal < envMin - WorkEnvelope.limitTolerance) {
      final belowMinOverage = envMin - minVal;
      if (belowMinOverage > overage) {
        overage = belowMinOverage;
        direction = BoundDirection.belowMin;
        actual = minVal;
        boundary = envMin;
      }
    }

    if (overage > 0 && direction != null) {
      violatedAxes.add(axis);
      overageAmounts[axis] = overage;
      overageDirections[axis] = direction;
      actualCoordinates[axis] = actual!;
      boundaryValues[axis] = boundary!;
    }
  }

  /// Check a single machine-coordinate point against the envelope.
  SegmentViolation? _checkPoint(
    int index,
    int lineNumber,
    vm.Vector3 machinePos,
    WorkEnvelope envelope, {
    Set<Axis> skipped = const {},
  }) {
    final violatedAxes = <Axis>{};
    final overageAmounts = <Axis, double>{};
    final overageDirections = <Axis, BoundDirection>{};
    final actualCoordinates = <Axis, double>{};
    final boundaryValues = <Axis, double>{};

    for (final (i, axis) in [Axis.x, Axis.y, Axis.z].indexed) {
      if (skipped.contains(axis)) continue;
      _checkAxisValue(
        axis,
        machinePos[i],
        envelope.bounds.minBounds[i],
        envelope.bounds.maxBounds[i],
        violatedAxes,
        overageAmounts,
        overageDirections,
        actualCoordinates,
        boundaryValues,
      );
    }

    if (violatedAxes.isEmpty) return null;

    return SegmentViolation(
      segmentIndex: index,
      lineNumber: lineNumber,
      violatedAxes: violatedAxes,
      overageAmounts: overageAmounts,
      overageDirections: overageDirections,
      actualCoordinates: actualCoordinates,
      boundaryValues: boundaryValues,
    );
  }

  /// Check a single axis value against envelope bounds.
  void _checkAxisValue(
    Axis axis,
    double value,
    double envMin,
    double envMax,
    Set<Axis> violatedAxes,
    Map<Axis, double> overageAmounts,
    Map<Axis, BoundDirection> overageDirections,
    Map<Axis, double> actualCoordinates,
    Map<Axis, double> boundaryValues,
  ) {
    if (value > envMax + WorkEnvelope.limitTolerance) {
      violatedAxes.add(axis);
      overageAmounts[axis] = value - envMax;
      overageDirections[axis] = BoundDirection.aboveMax;
      actualCoordinates[axis] = value;
      boundaryValues[axis] = envMax;
    } else if (value < envMin - WorkEnvelope.limitTolerance) {
      violatedAxes.add(axis);
      overageAmounts[axis] = envMin - value;
      overageDirections[axis] = BoundDirection.belowMin;
      actualCoordinates[axis] = value;
      boundaryValues[axis] = envMin;
    }
  }

  /// Compute the axis-aligned bounding box of a circular arc in the XY plane.
  ///
  /// The bounding box includes the start and end points, plus any axis-aligned
  /// extremes (0, 90, 180, 270 degrees) that the arc passes through.
  /// Z is interpolated linearly between start and end.
  BoundingBox _computeArcBoundingBox(
    vm.Vector3 start,
    vm.Vector3 end,
    vm.Vector3 center,
    bool clockwise,
  ) {
    final radius = math.sqrt(
      math.pow(start.x - center.x, 2) + math.pow(start.y - center.y, 2),
    );

    // Full circle: start and end coincide. Bounding box is the full circle.
    final isFullCircle =
        (start.x - end.x).abs() < 1e-9 && (start.y - end.y).abs() < 1e-9;

    if (isFullCircle) {
      final minZ = math.min(start.z, end.z);
      final maxZ = math.max(start.z, end.z);
      return BoundingBox(
        minBounds: vm.Vector3(center.x - radius, center.y - radius, minZ),
        maxBounds: vm.Vector3(center.x + radius, center.y + radius, maxZ),
      );
    }

    // Start and end angles
    final startAngle = math.atan2(start.y - center.y, start.x - center.x);
    final endAngle = math.atan2(end.y - center.y, end.x - center.x);

    // Initialize bbox with start and end points
    var minX = math.min(start.x, end.x);
    var maxX = math.max(start.x, end.x);
    var minY = math.min(start.y, end.y);
    var maxY = math.max(start.y, end.y);

    // Check each cardinal direction (0, pi/2, pi, -pi/2) for extremes
    // These are the angles at which the arc reaches its X/Y extremes:
    //   0     → max X (center.x + radius)
    //   pi/2  → max Y (center.y + radius)
    //   pi    → min X (center.x - radius)
    //  -pi/2  → min Y (center.y - radius)
    final cardinalAngles = [0.0, math.pi / 2, math.pi, -math.pi / 2];
    final extremePoints = [
      vm.Vector3(center.x + radius, center.y, 0), // 0
      vm.Vector3(center.x, center.y + radius, 0), // pi/2
      vm.Vector3(center.x - radius, center.y, 0), // pi
      vm.Vector3(center.x, center.y - radius, 0), // -pi/2
    ];

    for (int i = 0; i < cardinalAngles.length; i++) {
      if (_angleInArcSweep(
        startAngle,
        endAngle,
        cardinalAngles[i],
        clockwise,
      )) {
        final ep = extremePoints[i];
        minX = math.min(minX, ep.x);
        maxX = math.max(maxX, ep.x);
        minY = math.min(minY, ep.y);
        maxY = math.max(maxY, ep.y);
      }
    }

    // Z range is linear interpolation between start and end
    final minZ = math.min(start.z, end.z);
    final maxZ = math.max(start.z, end.z);

    return BoundingBox(
      minBounds: vm.Vector3(minX, minY, minZ),
      maxBounds: vm.Vector3(maxX, maxY, maxZ),
    );
  }

  /// Check if a given angle lies within the arc sweep from [startAngle] to
  /// [endAngle] in the specified direction.
  bool _angleInArcSweep(
    double startAngle,
    double endAngle,
    double testAngle,
    bool clockwise,
  ) {
    // Normalize all angles to [0, 2*pi)
    const twoPi = 2 * math.pi;
    double normStart = startAngle % twoPi;
    if (normStart < 0) normStart += twoPi;
    double normEnd = endAngle % twoPi;
    if (normEnd < 0) normEnd += twoPi;
    double normTest = testAngle % twoPi;
    if (normTest < 0) normTest += twoPi;

    if (clockwise) {
      // CW: angles decrease from start to end
      // Sweep goes from start, decreasing, to end
      if (normStart >= normEnd) {
        // No wraparound: test must be in [normEnd, normStart]
        return normTest <= normStart && normTest >= normEnd;
      } else {
        // Wraparound: test is NOT in (normStart, normEnd)
        return normTest >= normEnd || normTest <= normStart;
      }
    } else {
      // CCW: angles increase from start to end
      if (normStart <= normEnd) {
        // No wraparound: test must be in [normStart, normEnd]
        return normTest >= normStart && normTest <= normEnd;
      } else {
        // Wraparound: test is NOT in (normEnd, normStart)
        return normTest >= normStart || normTest <= normEnd;
      }
    }
  }
}

/// Where each frame sits in machine coordinates for one check.
final class _Placement {
  _Placement({required Point wco, Point? start})
    : _wco = vm.Vector3(wco.x, wco.y, wco.z),
      _start = start == null ? null : vm.Vector3(start.x, start.y, start.z);

  final vm.Vector3 _wco;
  final vm.Vector3? _start;

  static const _axes = [Axis.x, Axis.y, Axis.z];

  /// The offset that moves each axis of [command] into machine
  /// coordinates. An axis [unplacedAxes] names gets none.
  vm.Vector3 offsetOf(GCodeParserCommand command) {
    final offset = vm.Vector3.zero();
    for (final (i, axis) in _axes.indexed) {
      offset[i] = switch (command.frameOf(axis)) {
        .work => _wco[i],
        .startRelative => _start?[i] ?? 0,
        .machine || .unknown => 0,
      };
    }
    return offset;
  }

  /// The axes of [command] this placement cannot put in machine
  /// coordinates: unknown ones, and start-relative ones without a start.
  Set<Axis> unplacedAxes(GCodeParserCommand command) => {
    for (final axis in _axes)
      if (!_places(command.frameOf(axis))) axis,
  };

  /// Whether an arc from the end of [previous], or from the start when it
  /// is null, to the end of [command] lies in one placed frame per axis.
  bool placesArc(GCodeParserCommand? previous, GCodeParserCommand command) =>
      _axes.every((axis) {
        final frame = command.frameOf(axis);
        final from = previous?.frameOf(axis) ?? AxisFrame.startRelative;
        return frame == from && _places(frame);
      });

  bool _places(AxisFrame frame) => switch (frame) {
    .work || .machine => true,
    .startRelative => _start != null,
    .unknown => false,
  };
}
