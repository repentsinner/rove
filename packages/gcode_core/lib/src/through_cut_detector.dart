import 'package:meta/meta.dart';

import 'gcode_parser.dart';

/// Result of through-cut plane detection.
///
/// Contains the detected Z plane and the indices of commands whose endpoint
/// Z coordinate falls within the tolerance band of that plane.
@immutable
class ThroughCutResult {
  /// The detected through-cut Z plane (AABB zMin of the parsed path).
  final double zPlane;

  /// Indices into [GCodePath.motionCommands] for commands at the
  /// through-cut depth. Sorted ascending.
  final List<int> commandIndices;

  /// Tolerance band used for detection (mm).
  final double tolerance;

  const ThroughCutResult({
    required this.zPlane,
    required this.commandIndices,
    required this.tolerance,
  });

  /// Number of commands in the through-cut band.
  int get commandCount => commandIndices.length;

  /// Whether the given command index is in the through-cut band.
  bool containsCommand(int index) => commandIndices.contains(index);
}

/// Identifies through-cut toolpaths from a parsed G-code program.
///
/// Through cuts are moves whose Z coordinate equals or is within a tolerance
/// band of the parsed AABB's zMin. A pocket at the same depth as through cuts
/// is functionally equivalent — it also reaches the material bottom — and
/// receives the same treatment.
///
/// See SPEC §spec:through-cut-depth-correction for design rationale.
abstract final class ThroughCutDetector {
  /// Default tolerance for floating-point imprecision in G-code
  /// coordinates (mm).
  static const double defaultTolerance = 0.01;

  /// Detect the through-cut Z plane and cluster commands near it.
  ///
  /// Returns null when:
  /// - The path is empty
  /// - The path has no Z extent (zMin == zMax)
  /// - No commands fall within the tolerance band of zMin
  ///
  /// [tolerance] controls the band width above zMin (mm). Commands whose
  /// endpoint Z is within `[zMin, zMin + tolerance]` are included.
  static ThroughCutResult? detect(
    GCodePath path, {
    double tolerance = defaultTolerance,
  }) {
    if (path.motionCommands.isEmpty || path.bounds.isEmpty) return null;

    final zMin = path.bounds.minBounds.z;
    final zMax = path.bounds.maxBounds.z;

    // No Z extent means no through-cut plane to detect.
    if ((zMax - zMin).abs() < 1e-9) return null;

    final indices = <int>[];

    for (int i = 0; i < path.motionCommands.length; i++) {
      final z = path.motionCommands[i].position.z;
      if (z >= zMin && z <= zMin + tolerance) {
        indices.add(i);
      }
    }

    if (indices.isEmpty) return null;

    return ThroughCutResult(
      zPlane: zMin,
      commandIndices: indices,
      tolerance: tolerance,
    );
  }
}
