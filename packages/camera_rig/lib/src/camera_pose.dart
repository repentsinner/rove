import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart';

/// Where the camera is and where it looks, for one frame.
class CameraPose {
  const CameraPose({
    required this.eye,
    required this.target,
    required this.yaw,
    required this.pitch,
    required this.distance,
    required this.right,
    required this.up,
  });

  /// The pose [distance] from [target] at [yaw] and [pitch].
  ///
  /// Yaw turns about +Z from +X toward +Y, and pitch rises toward +Z.
  factory CameraPose.orbiting({
    required Vector3 target,
    required double yaw,
    required double pitch,
    required double distance,
  }) {
    final cosPitch = math.cos(pitch);
    final outward = Vector3(
      cosPitch * math.cos(yaw),
      cosPitch * math.sin(yaw),
      math.sin(pitch),
    );
    // The camera looks inward, so its right is the view axis crossed with
    // +Z, which stays horizontal, and its up completes the frame.
    final right = Vector3(-math.sin(yaw), math.cos(yaw), 0);
    final up = outward.cross(right);

    return CameraPose(
      eye: target + outward * distance,
      target: target.clone(),
      yaw: yaw,
      pitch: pitch,
      distance: distance,
      right: right,
      up: up,
    );
  }

  /// The camera's position.
  final Vector3 eye;

  /// The point the camera orbits and looks at.
  final Vector3 target;

  /// Turn about +Z from +X toward +Y, in radians.
  final double yaw;

  /// Rise toward +Z above the horizontal, in radians.
  final double pitch;

  /// Distance from [eye] to [target].
  final double distance;

  /// The camera's right: a horizontal unit vector.
  final Vector3 right;

  /// The camera's up: a unit vector square to the view axis and [right].
  final Vector3 up;
}
