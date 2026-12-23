import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart';

import 'angles.dart';
import 'camera_pose.dart';
import 'lens.dart';

/// The bounds the rig holds its pitch and distance within.
class RigLimits {
  const RigLimits({
    this.minPitch = -_defaultPitchLimit,
    this.maxPitch = _defaultPitchLimit,
    this.minDistance = 0,
    this.maxDistance = double.infinity,
  });

  /// Pitch short of straight up or down, so the camera's up stays defined.
  static const _defaultPitchLimit = math.pi * 0.49;

  /// Lowest pitch, in radians.
  final double minPitch;

  /// Highest pitch, in radians.
  final double maxPitch;

  /// Nearest distance from the target.
  final double minDistance;

  /// Farthest distance from the target.
  final double maxDistance;
}

/// How fast each part of the pose converges on its setpoint.
///
/// Each is a time constant: in t the part closes 1 − e^(−t/τ) of its gap
/// to the setpoint, so it covers 95 % of a jump in three time constants
/// and trails a steadily moving setpoint by its speed times τ. A zero time
/// constant reaches the setpoint at once.
class RigFollow {
  const RigFollow({
    this.target = Duration.zero,
    this.orientation = Duration.zero,
    this.distance = Duration.zero,
    this.snap = _defaultSnap,
  });

  static const _defaultSnap = 1e-3;

  /// Time constant of the orbit target.
  final Duration target;

  /// Time constant of the yaw and the pitch.
  final Duration orientation;

  /// Time constant of the distance.
  final Duration distance;

  /// Gap, in scene units, below which the target and the distance reach
  /// their setpoints outright.
  final double snap;
}

/// The center and distance that frame a box through a lens.
class Framing {
  const Framing({required this.center, required this.distance});

  /// The point to orbit.
  final Vector3 center;

  /// The distance from [center] at which the box fits the view.
  final double distance;
}

/// A camera on a sphere about an orbit target.
///
/// The pose is a target, a yaw, a pitch and a distance. Yaw turns about +Z
/// from +X toward +Y, and pitch rises toward +Z. Each part follows a
/// setpoint with its own time constant ([RigFollow]), so a setpoint may
/// move every frame and the camera keeps converging on it. Direct moves
/// ([orbit], [truck], [dolly], [place]) set the pose and its setpoint
/// together, so the follow does not pull them back.
class CameraRig {
  CameraRig({
    required DateTime Function() clock,
    this.limits = const RigLimits(),
    this.follow = const RigFollow(),
    this.lens = Lens.standard,
    Vector2? viewport,
  }) : _clock = clock,
       viewport = viewport ?? Vector2.all(1),
       _lastAdvance = clock();

  /// Distance of a newly built rig from its target.
  static const _initialDistance = 1.0;

  /// The bounds of the pitch and the distance.
  final RigLimits limits;

  /// The time constants of the follow.
  final RigFollow follow;

  /// The lens the camera films through.
  Lens lens;

  /// The size of the view the camera fills, in pixels.
  Vector2 viewport;

  final DateTime Function() _clock;
  DateTime _lastAdvance;

  Vector3 _target = Vector3.zero();
  double _yaw = 0;
  double _pitch = 0;
  double _distance = _initialDistance;

  Vector3 _targetSetpoint = Vector3.zero();
  double _yawSetpoint = 0;
  double _pitchSetpoint = 0;
  double _distanceSetpoint = _initialDistance;

  /// The current pose, without advancing the follow.
  CameraPose get pose => CameraPose.orbiting(
    target: _target,
    yaw: _yaw,
    pitch: _pitch,
    distance: _distance,
  );

  /// Set any part of the pose at once, with its setpoint.
  void place({Vector3? target, double? yaw, double? pitch, double? distance}) {
    if (target != null) {
      _target = target.clone();
      _targetSetpoint = target.clone();
    }
    if (yaw != null) {
      _yaw = yaw;
      _yawSetpoint = yaw;
    }
    if (pitch != null) {
      _pitch = _clampPitch(pitch);
      _pitchSetpoint = _pitch;
    }
    if (distance != null) {
      _distance = _clampDistance(distance);
      _distanceSetpoint = _distance;
    }
  }

  /// Move the setpoint of any part of the pose. The part converges on it
  /// over the following frames.
  void aim({Vector3? target, double? yaw, double? pitch, double? distance}) {
    if (target != null) _targetSetpoint = target.clone();
    if (yaw != null) _yawSetpoint = yaw;
    if (pitch != null) _pitchSetpoint = _clampPitch(pitch);
    if (distance != null) _distanceSetpoint = _clampDistance(distance);
  }

  /// Turn the camera about the target by [yaw] and [pitch] radians.
  ///
  /// The yaw wraps into one turn, and the pitch stays within [limits].
  void orbit({double yaw = 0, double pitch = 0}) =>
      place(yaw: wrapAngle(_yaw + yaw), pitch: _pitch + pitch);

  /// Translate the target along the camera's [right] and [up], keeping the
  /// distance and the angles.
  void truck({double right = 0, double up = 0}) {
    final current = pose;
    place(target: _target + current.right * right + current.up * up);
  }

  /// Multiply the distance by [scale], within [limits].
  void dolly(double scale) => place(distance: _distance * scale);

  /// Move each part of the pose toward its setpoint by the time since the
  /// last advance, and return the pose.
  ///
  /// The fraction closed depends on elapsed time alone, so the follow
  /// converges at the same rate at any frame rate.
  CameraPose advance() {
    final now = _clock();
    final elapsed = now.difference(_lastAdvance);
    if (elapsed > Duration.zero) {
      _lastAdvance = now;
      _advanceTarget(elapsed);
      _advanceOrientation(elapsed);
      _advanceDistance(elapsed);
    }

    return pose;
  }

  /// The scene units one viewport pixel spans at the target's depth.
  double get unitsPerPixel => viewport.y > 0
      ? 2 * _distance * math.tan(lens.verticalFieldOfView / 2) / viewport.y
      : 0;

  /// The center and distance that fit [box] within the lens and viewport.
  ///
  /// The box's bounding sphere fits within the narrower of the vertical
  /// and horizontal fields of view, so the box stays in frame at every
  /// angle the orbit visits.
  Framing fit(Aabb3 box) {
    final radius = (box.max - box.min).length / 2;
    final halfVertical = lens.verticalFieldOfView / 2;
    final halfHorizontal = math.atan(math.tan(halfVertical) * _aspect);
    final halfNarrower = math.min(halfVertical, halfHorizontal);

    return Framing(
      center: box.center,
      distance: radius / math.sin(halfNarrower),
    );
  }

  /// The viewport's width over its height; square while it lacks either,
  /// so a collapsed view still fits to a finite distance.
  double get _aspect =>
      viewport.x > 0 && viewport.y > 0 ? viewport.x / viewport.y : 1;

  void _advanceTarget(Duration elapsed) {
    final gap = _targetSetpoint - _target;
    _target = gap.length < follow.snap
        ? _targetSetpoint.clone()
        : _target + gap * _closed(elapsed, follow.target);
  }

  void _advanceOrientation(Duration elapsed) {
    final fraction = _closed(elapsed, follow.orientation);
    _yaw += signedAngle(_yawSetpoint - _yaw) * fraction;
    _pitch += (_pitchSetpoint - _pitch) * fraction;
  }

  void _advanceDistance(Duration elapsed) {
    final gap = _distanceSetpoint - _distance;
    _distance = gap.abs() < follow.snap
        ? _distanceSetpoint
        : _distance + gap * _closed(elapsed, follow.distance);
  }

  /// The fraction of a gap a follow with [timeConstant] closes in
  /// [elapsed].
  static double _closed(Duration elapsed, Duration timeConstant) {
    if (timeConstant <= Duration.zero) return 1;

    return 1 - math.exp(-elapsed.inMicroseconds / timeConstant.inMicroseconds);
  }

  double _clampPitch(double pitch) =>
      pitch.clamp(limits.minPitch, limits.maxPitch);

  double _clampDistance(double distance) =>
      distance.clamp(limits.minDistance, limits.maxDistance);
}
