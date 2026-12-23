import 'dart:math' as math;

import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:meta/meta.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'work_envelope.dart';
import 'workpiece_geometry.dart';

/// Overall status of a toolpath's fit within the machine envelope.
///
/// Ordered by severity: valid < warning < violation.
enum EnvelopeStatus {
  /// Toolpath fits within machine envelope, above spoilboard.
  valid,

  /// Toolpath approaches a boundary within the warning margin.
  warning,

  /// Toolpath exceeds machine envelope or crosses spoilboard surface.
  violation,
}

/// Classification of a parsed toolpath against machine envelope limits
/// and optional workpiece geometry.
///
/// Pure value object — no BLoC or Flutter dependency. Computed once from
/// toolpath AABB + machine envelope + optional spoilboard Z, consumed by
/// multiple subsystems (visualizer AABB styling, per-segment tinting,
/// execution gate, session readiness).
///
/// See §spec:work-envelope-protection boundary table for classification rules.
@immutable
class ToolpathEnvelopeClassification extends Equatable {
  /// Bounding box of the parsed toolpath (in WCS).
  final BoundingBox toolpathBounds;

  /// Machine work envelope (from $130–$132 travel limits).
  final WorkEnvelope machineEnvelope;

  /// Optional workpiece geometry providing spoilboard surface Z.
  final WorkpieceGeometry? workpiece;

  /// Distance from boundary that triggers a warning (mm).
  final double warningMargin;

  /// Per-axis overage beyond machine envelope (positive = violation amount).
  final double xOverage;
  final double yOverage;
  final double zOverage;

  /// Whether the toolpath exceeds the machine envelope on any axis.
  final bool machineEnvelopeViolation;

  /// Whether the toolpath crosses below the spoilboard surface Z.
  final bool spoilboardViolation;

  /// Whether the toolpath is within the warning margin of any boundary.
  final bool _withinWarningMargin;

  /// Overall classification status (worst of all checks).
  EnvelopeStatus get status {
    if (machineEnvelopeViolation || spoilboardViolation) {
      return EnvelopeStatus.violation;
    }
    if (_withinWarningMargin) {
      return EnvelopeStatus.warning;
    }
    return EnvelopeStatus.valid;
  }

  /// Whether there are any blocking violations.
  bool get hasBlockingViolations =>
      machineEnvelopeViolation || spoilboardViolation;

  ToolpathEnvelopeClassification({
    required this.toolpathBounds,
    required this.machineEnvelope,
    this.workpiece,
    this.warningMargin = 0.0,
  }) : xOverage = _computeOverage(
         toolpathBounds.minBounds.x,
         toolpathBounds.maxBounds.x,
         machineEnvelope.bounds.minBounds.x,
         machineEnvelope.bounds.maxBounds.x,
       ),
       yOverage = _computeOverage(
         toolpathBounds.minBounds.y,
         toolpathBounds.maxBounds.y,
         machineEnvelope.bounds.minBounds.y,
         machineEnvelope.bounds.maxBounds.y,
       ),
       zOverage = _computeOverage(
         toolpathBounds.minBounds.z,
         toolpathBounds.maxBounds.z,
         machineEnvelope.bounds.minBounds.z,
         machineEnvelope.bounds.maxBounds.z,
       ),
       machineEnvelopeViolation = _hasOverage(toolpathBounds, machineEnvelope),
       spoilboardViolation = _checkSpoilboard(toolpathBounds, workpiece),
       _withinWarningMargin =
           warningMargin > 0 &&
           !_hasOverage(toolpathBounds, machineEnvelope) &&
           _isWithinWarningMargin(
             toolpathBounds,
             machineEnvelope,
             warningMargin,
           );

  /// Classifies [path] with each frame's bounds offset by its transform
  /// (§spec:pre-run-validation): the work ranges by [wco], the
  /// start-relative ones by [start], and the machine ones by none. The
  /// union is compared with [machineEnvelope], in constant time.
  ///
  /// Without a start, a start-relative range is placed by [wco], where the
  /// scene draws it. A path with no frame ranges is placed by [wco].
  factory ToolpathEnvelopeClassification.placed({
    required GCodePath path,
    required WorkEnvelope machineEnvelope,
    required Point wco,
    Point? start,
    WorkpieceGeometry? workpiece,
    double warningMargin = 0.0,
  }) => ToolpathEnvelopeClassification(
    toolpathBounds: placedBounds(path, wco: wco, start: start),
    machineEnvelope: machineEnvelope,
    workpiece: workpiece,
    warningMargin: warningMargin,
  );

  /// Returns the bounds of [path] in machine coordinates, each frame's
  /// ranges offset by its transform as [ToolpathEnvelopeClassification.placed]
  /// offsets them.
  static BoundingBox placedBounds(
    GCodePath path, {
    required Point wco,
    Point? start,
  }) {
    final work = vm.Vector3(wco.x, wco.y, wco.z);
    if (path.frameBounds.isEmpty) {
      return BoundingBox(
        minBounds: path.bounds.minBounds + work,
        maxBounds: path.bounds.maxBounds + work,
      );
    }
    final offsets = {
      AxisFrame.work: work,
      AxisFrame.startRelative: start == null
          ? work
          : vm.Vector3(start.x, start.y, start.z),
      AxisFrame.machine: vm.Vector3.zero(),
    };
    final minBounds = vm.Vector3.zero();
    final maxBounds = vm.Vector3.zero();
    for (final (i, axis) in const [Axis.x, Axis.y, Axis.z].indexed) {
      double? low;
      double? high;
      for (final MapEntry(key: frame, value: ranges)
          in path.frameBounds.entries) {
        final range = ranges[axis];
        final offset = offsets[frame];
        if (range == null || offset == null) continue;
        low = math.min(low ?? double.infinity, range.min + offset[i]);
        high = math.max(high ?? double.negativeInfinity, range.max + offset[i]);
      }
      minBounds[i] = low ?? work[i];
      maxBounds[i] = high ?? work[i];
    }
    return BoundingBox(minBounds: minBounds, maxBounds: maxBounds);
  }

  /// Compute the worst overage on a single axis.
  /// Returns 0.0 if within bounds.
  static double _computeOverage(
    double toolMin,
    double toolMax,
    double envMin,
    double envMax,
  ) {
    double overage = 0.0;
    if (toolMin < envMin - WorkEnvelope.limitTolerance) {
      overage = math.max(overage, envMin - toolMin);
    }
    if (toolMax > envMax + WorkEnvelope.limitTolerance) {
      overage = math.max(overage, toolMax - envMax);
    }
    return overage;
  }

  /// Whether any axis exceeds the machine envelope.
  static bool _hasOverage(BoundingBox bounds, WorkEnvelope envelope) {
    const tolerance = WorkEnvelope.limitTolerance;
    return bounds.minBounds.x < envelope.bounds.minBounds.x - tolerance ||
        bounds.maxBounds.x > envelope.bounds.maxBounds.x + tolerance ||
        bounds.minBounds.y < envelope.bounds.minBounds.y - tolerance ||
        bounds.maxBounds.y > envelope.bounds.maxBounds.y + tolerance ||
        bounds.minBounds.z < envelope.bounds.minBounds.z - tolerance ||
        bounds.maxBounds.z > envelope.bounds.maxBounds.z + tolerance;
  }

  /// Whether the toolpath zMin is below the spoilboard surface.
  static bool _checkSpoilboard(
    BoundingBox bounds,
    WorkpieceGeometry? workpiece,
  ) {
    if (workpiece == null) return false;
    return bounds.minBounds.z < workpiece.spoilboardSurfaceZ;
  }

  /// Whether any toolpath boundary is within [margin] of the envelope edge.
  static bool _isWithinWarningMargin(
    BoundingBox bounds,
    WorkEnvelope envelope,
    double margin,
  ) {
    return _axisNearBoundary(
          bounds.minBounds.x,
          bounds.maxBounds.x,
          envelope.bounds.minBounds.x,
          envelope.bounds.maxBounds.x,
          margin,
        ) ||
        _axisNearBoundary(
          bounds.minBounds.y,
          bounds.maxBounds.y,
          envelope.bounds.minBounds.y,
          envelope.bounds.maxBounds.y,
          margin,
        ) ||
        _axisNearBoundary(
          bounds.minBounds.z,
          bounds.maxBounds.z,
          envelope.bounds.minBounds.z,
          envelope.bounds.maxBounds.z,
          margin,
        );
  }

  /// Whether either end of [toolMin, toolMax] is within [margin] of the
  /// corresponding envelope boundary, without exceeding it.
  static bool _axisNearBoundary(
    double toolMin,
    double toolMax,
    double envMin,
    double envMax,
    double margin,
  ) {
    // Near the min boundary: toolMin is within [envMin, envMin + margin].
    if (toolMin >= envMin && (toolMin - envMin) < margin) return true;
    // Near the max boundary: toolMax is within [envMax - margin, envMax].
    if (toolMax <= envMax && (envMax - toolMax) < margin) return true;
    return false;
  }

  @override
  List<Object?> get props => [
    toolpathBounds,
    machineEnvelope,
    workpiece,
    warningMargin,
  ];

  @override
  String toString() => 'ToolpathEnvelopeClassification($status)';
}
