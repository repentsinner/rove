import 'dart:math' as math;

import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'axis.dart';
import 'bounding_box.dart';
import 'distance.dart';
import 'feed_rate.dart';
import 'point.dart';
import 'segment.dart';
import 'work_coordinate_system.dart';

part 'center_find.dart';
part 'clearance_route.dart';
part 'corner_find.dart';
part 'cutting_test_pattern.dart';
part 'double_tap_protocol.dart';
part 'edge_find.dart';
part 'probe_approach.dart';
part 'rapid_test_pattern.dart';
part 'spoilboard_probe.dart';
part 'surface_map.dart';
part 'tool_length_measure.dart';
part 'tool_setter_calibrate.dart';
part 'verification_probe.dart';
part 'z_touch_off.dart';

/// The units word that opens every generated line carrying a length.
///
/// A controller reads a line in its current units, and a program can
/// leave them at inches. Every [MotionPlan] computes in millimetres, so
/// each of its lines names them (§spec:motionplan-hierarchy).
const String millimetreUnits = 'G21';

/// The distance-mode word that opens a generated move relative to the
/// current position.
///
/// A controller reads a line in its current distance mode, and a program
/// can leave it at absolute. A probe or retract travel is relative, so its
/// line names the mode (§spec:motionplan-hierarchy).
const String relativeDistance = 'G91';

/// The distance mode a generated sequence leaves the controller in, the
/// mode it ran in before: the sequences run between programs, which set
/// their own.
const String absoluteDistance = 'G90';

/// Sealed base class for all procedurally generated machine motion.
///
/// Every subtype provides geometric segments for visualization and
/// G-code serialization for execution. These concerns have different
/// lifecycles: geometry updates per-frame during preview, G-code is
/// produced only when the user commits to execution.
///
/// COORDINATE INVARIANT: All MotionPlans operate in machine coordinates
/// (MPos). When routing to work coordinate positions, callers convert
/// to MPos before constructing the plan.
@immutable
sealed class MotionPlan extends Equatable {
  const MotionPlan();

  /// Geometric representation of this motion plan.
  /// The renderer consumes `List<Segment>` directly.
  List<Segment> get segments;

  /// Total travel distance (sum of all segment distances).
  Distance get distance =>
      segments.fold(Distance.zero(), (sum, segment) => sum + segment.distance);

  /// Estimated travel time (sum of all segment travel times).
  Duration? get estimatedTravelTime {
    if (segments.isEmpty) return Duration.zero;

    Duration totalTime = Duration.zero;
    for (final segment in segments) {
      final segmentTime = segment.estimatedTravelTime;
      if (segmentTime != null) {
        totalTime += segmentTime;
      }
    }

    return totalTime;
  }

  /// Parametric position along the plan (t in [0.0, 1.0]).
  /// t=0.0 returns first segment start, t=1.0 returns last segment end.
  /// Interpolation follows the segment-based path by distance.
  Point interpolate(double t) {
    if (segments.isEmpty) return Point.xyz(0, 0, 0);
    if (t <= 0.0) return segments.first.start;
    if (t >= 1.0) return segments.last.end;

    final segmentDistances = segments.map((s) => s.distance.mm).toList();
    final totalDistance = segmentDistances.fold(0.0, (sum, dist) => sum + dist);

    if (totalDistance == 0.0) return segments.first.start;

    final targetDistance = totalDistance * t;
    double cumulativeDistance = 0.0;

    for (int i = 0; i < segments.length; i++) {
      final nextCumulativeDistance = cumulativeDistance + segmentDistances[i];

      if (targetDistance <= nextCumulativeDistance) {
        final segmentT = segmentDistances[i] == 0.0
            ? 0.0
            : (targetDistance - cumulativeDistance) / segmentDistances[i];

        return segments[i].interpolate(segmentT);
      }

      cumulativeDistance = nextCumulativeDistance;
    }

    return segments.last.end;
  }

  /// Axis-aligned bounding box enclosing all segment endpoints.
  BoundingBox get bounds {
    if (segments.isEmpty) return BoundingBox.empty();

    double minX = double.infinity;
    double minY = double.infinity;
    double minZ = double.infinity;
    double maxX = double.negativeInfinity;
    double maxY = double.negativeInfinity;
    double maxZ = double.negativeInfinity;

    for (final segment in segments) {
      for (final point in [segment.start, segment.end]) {
        minX = math.min(minX, point.x);
        minY = math.min(minY, point.y);
        minZ = math.min(minZ, point.z);
        maxX = math.max(maxX, point.x);
        maxY = math.max(maxY, point.y);
        maxZ = math.max(maxZ, point.z);
      }
    }

    return BoundingBox(
      minBounds: vm.Vector3(minX, minY, minZ),
      maxBounds: vm.Vector3(maxX, maxY, maxZ),
    );
  }

  /// Serialize this motion plan to G-code command strings.
  /// Produced on-demand for execution, not cached.
  List<String> toGCode();
}
