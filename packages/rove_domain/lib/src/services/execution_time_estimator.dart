import 'dart:math';

import 'package:gcode_core/gcode_core.dart';
import 'package:logging/logging.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

final _log = Logger('ExecutionTimeEstimator');

/// Computes physics-based execution time from G-code segment geometry.
///
/// Each segment's travel time is distance / effective feed rate.
/// G0 (rapid) moves use the machine's max rapid rate.
/// G1/G2/G3 moves use the programmed feed rate.
///
/// The estimate assumes instantaneous feed rate (no acceleration modeling),
/// which underestimates by 5-15% on short-segment programs.
class ExecutionTimeEstimator {
  /// Build a time profile from parsed G-code commands.
  ///
  /// [rapidRateMmPerMin] is the machine's max rapid rate (min of $110-$112).
  /// Used for G0 moves since they have no programmed feed rate.
  ExecutionTimeProfile buildProfile(
    List<GCodeParserCommand> commands, {
    required double rapidRateMmPerMin,
  }) {
    if (commands.isEmpty) {
      return const ExecutionTimeProfile(
        totalTime: Duration.zero,
        cumulativeTimeAtLine: [],
      );
    }

    final cumulativeMicroseconds = <int>[];
    var totalMicroseconds = 0;
    var previousPosition = vm.Vector3.zero();

    for (final command in commands) {
      final travelTimeMicroseconds = _computeTravelTimeMicroseconds(
        previousPosition,
        command,
        rapidRateMmPerMin,
      );
      totalMicroseconds += travelTimeMicroseconds;
      cumulativeMicroseconds.add(totalMicroseconds);
      previousPosition = command.position;
    }

    final cumulativeDurations = cumulativeMicroseconds
        .map((us) => Duration(microseconds: us))
        .toList();

    final totalTime = Duration(microseconds: totalMicroseconds);

    _log.fine(
      'Built time profile: ${commands.length} commands, '
      'total ${totalTime.inSeconds}s',
    );

    return ExecutionTimeProfile(
      totalTime: totalTime,
      cumulativeTimeAtLine: cumulativeDurations,
    );
  }

  /// Compute travel time in microseconds for a single command.
  int _computeTravelTimeMicroseconds(
    vm.Vector3 from,
    GCodeParserCommand command,
    double rapidRateMmPerMin,
  ) {
    final distance = _computeDistance(from, command);
    if (distance <= 0) return 0;

    final rateMmPerMin = switch (command.type) {
      .rapidMove => rapidRateMmPerMin,
      _ => command.feedRate,
    };

    if (rateMmPerMin <= 0) {
      _log.warning(
        'Zero or negative feed rate at line ${command.lineNumber}, '
        'skipping time contribution',
      );

      return 0;
    }

    // time = distance / rate, convert from minutes to microseconds
    final timeMinutes = distance / rateMmPerMin;

    return (timeMinutes * 60 * 1e6).round();
  }

  /// Compute travel distance for a command based on its type.
  double _computeDistance(vm.Vector3 from, GCodeParserCommand command) {
    return switch (command.type) {
      .rapidMove || .linearMove => _euclideanDistance(from, command.position),
      .clockwiseArc ||
      .counterClockwiseArc => _approximateArcLength(from, command),
    };
  }

  /// 3D Euclidean distance between two points.
  double _euclideanDistance(vm.Vector3 a, vm.Vector3 b) {
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final dz = b.z - a.z;

    return sqrt(dx * dx + dy * dy + dz * dz);
  }

  /// Approximate arc length from start/end positions and center offset.
  ///
  /// The center offset (I,J,K) is relative to the start point.
  /// Arc length = radius * sweep angle.
  /// Falls back to chord length if center offset is unavailable.
  double _approximateArcLength(vm.Vector3 from, GCodeParserCommand command) {
    final to = command.position;
    final centerOffset = command.center;

    if (centerOffset == null) {
      // No center info available — fall back to chord length
      return _euclideanDistance(from, to);
    }

    // Center is at from + centerOffset (I,J are relative to start)
    final centerX = from.x + centerOffset.x;
    final centerY = from.y + centerOffset.y;

    // Radius from center to start point (in XY plane)
    final radius = sqrt(pow(from.x - centerX, 2) + pow(from.y - centerY, 2));

    if (radius <= 0) return _euclideanDistance(from, to);

    // Angles from center to start and end points
    final startAngle = atan2(from.y - centerY, from.x - centerX);
    final endAngle = atan2(to.y - centerY, to.x - centerX);

    var sweep = endAngle - startAngle;

    // Adjust sweep based on arc direction
    if (command.type == .clockwiseArc) {
      if (sweep >= 0) sweep -= 2 * pi;
    } else {
      if (sweep <= 0) sweep += 2 * pi;
    }

    final arcLengthXY = radius * sweep.abs();

    // Account for Z movement (helical arc)
    final dz = to.z - from.z;

    return sqrt(arcLengthXY * arcLengthXY + dz * dz);
  }
}

/// Pre-computed time profile for a G-code program.
///
/// Built once when a program starts executing.
/// Provides O(1) lookup for remaining/elapsed time at any command index.
class ExecutionTimeProfile {
  /// Total estimated execution time.
  final Duration totalTime;

  /// Cumulative time at each command index.
  /// `cumulativeTimeAtLine[i]` = time from start to complete command i.
  final List<Duration> cumulativeTimeAtLine;

  const ExecutionTimeProfile({
    required this.totalTime,
    required this.cumulativeTimeAtLine,
  });

  /// Remaining time from a given command index.
  ///
  /// [lineIndex] is the index of the last completed command.
  /// Returns [totalTime] for out-of-bounds indices.
  Duration remainingFromLine(int lineIndex) {
    if (lineIndex < 0 || lineIndex >= cumulativeTimeAtLine.length) {
      return totalTime;
    }

    return totalTime - cumulativeTimeAtLine[lineIndex];
  }

  /// Time already elapsed at a given command index.
  ///
  /// [lineIndex] is the index of the last completed command.
  /// Returns [Duration.zero] for out-of-bounds indices.
  Duration elapsedAtLine(int lineIndex) {
    if (lineIndex < 0 || lineIndex >= cumulativeTimeAtLine.length) {
      return Duration.zero;
    }

    return cumulativeTimeAtLine[lineIndex];
  }
}
