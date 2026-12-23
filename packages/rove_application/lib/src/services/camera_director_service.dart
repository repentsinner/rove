import 'dart:math' as math;

import 'package:camera_rig/camera_rig.dart';
import 'package:rove_domain/rove_domain.dart' show FramingTarget;
import 'package:vector_math/vector_math_64.dart' as vm;

import 'subject_lookahead.dart';

/// The camera's shot adapter: it films the machine scene with the camera
/// rig, and forwards the operator's gestures to the rig's director.
///
/// Each frame it films the framing target the scene publishes
/// (§spec:framing-target). The scene tells it which side the operator
/// stands on; the presentation layer tells it the gestures and the
/// viewport the 3D view lays out. It chooses the lens, and the renderer
/// draws each frame with that lens and viewport (§spec:camera-lens). The
/// orbit target stays in CNC coordinates. Each renderer's `setCameraState`
/// converts it to its own display coordinates.
class CameraDirectorService {
  CameraDirectorService({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  /// Time constant of the orbit target's follow
  /// (§spec:camera-target-responsiveness).
  static const _targetFollow = Duration(milliseconds: 400);

  /// Gap, in mm, below which the orbit target snaps to its setpoint.
  static const _targetSnapMm = 0.1;

  /// Pitch the operator can orbit to, either side of level.
  static const _pitchLimit = math.pi * 0.4;

  /// Nearest and farthest the operator can zoom, in mm.
  static const _minDistanceMm = 50.0;
  static const _maxDistanceMm = 1000.0;

  /// Time constant of the distance's follow, three of the target's, so the
  /// view does not pulse when the tool changes pace
  /// (§spec:subject-framing).
  static const _distanceFollow = Duration(milliseconds: 1200);

  /// Time constant of the orbit's turn to face the work side on, three of
  /// the distance's, so a short change of direction does not turn the
  /// camera (§spec:reach-orientation).
  static const _orientationTurn = Duration(milliseconds: 3600);

  /// Azimuth of the default front, −Y (`MachineFront.standard`).
  static const _defaultFrontAzimuth = -math.pi / 2;

  /// Smallest edge of a frame, in mm. Through [_lens] and a landscape view
  /// it fits at about 90 mm, so the auto orbit sways between about 60 and
  /// 120 mm about a still tool or fine work. Fine work at a typical feed
  /// covers a few tens of mm within the framing horizon, so a floor much
  /// above that holds the camera out and the reach never sets the frame.
  static const _minimumFramingExtentMm = 40.0;

  /// Focal length and sensor height of the lens, in mm: a moderate wide
  /// angle that holds a whole work area without bending its edges.
  static const _focalLengthMm = 28.0;
  static const _sensorHeightMm = 24.0;

  /// The lens the camera films through, and the renderer draws with.
  static final _lens = Lens(
    verticalFieldOfView: 2 * math.atan(_sensorHeightMm / (2 * _focalLengthMm)),
  );

  final DateTime Function() _clock;

  late final _rig = CameraRig(
    clock: _clock,
    lens: _lens,
    limits: const RigLimits(
      minPitch: -_pitchLimit,
      maxPitch: _pitchLimit,
      minDistance: _minDistanceMm,
      maxDistance: _maxDistanceMm,
    ),
    follow: const RigFollow(
      target: _targetFollow,
      distance: _distanceFollow,
      snap: _targetSnapMm,
    ),
  );

  late final _cinematographer = Cinematographer(
    rig: _rig,
    clock: _clock,
    style: const CinematographerStyle(
      minimumExtent: _minimumFramingExtentMm,
      // The horizons are the scene's own, so the scene supplies every
      // position each reads. They are named here even while they equal
      // the rig's defaults, so the two cannot drift.
      // ignore: avoid_redundant_argument_values
      framingHorizon: subjectFramingHorizon,
      orientation: OrientationStyle(
        // ignore: avoid_redundant_argument_values
        horizon: subjectOrientationHorizon,
        timeConstant: _orientationTurn,
      ),
    ),
  )..preferredAzimuth = _defaultFrontAzimuth;

  late final _director = CameraDirector(
    rig: _rig,
    cinematographer: _cinematographer,
  );

  /// The framing target the cinematographer films.
  FramingTarget? _filmed;

  /// Look at the scene from the operator's side, the horizontal [front]
  /// direction from the work area toward them (§spec:camera-front-bias).
  void setOperatorFront(vm.Vector3 front) =>
      _cinematographer.preferredAzimuth = math.atan2(front.y, front.x);

  /// The lens the camera films through, which each frame hands the
  /// renderer.
  Lens get lens => _rig.lens;

  /// The size of the 3D view the camera fills, in logical pixels, which
  /// each frame hands the renderer.
  vm.Vector2 get viewport => _rig.viewport;

  /// Fill a 3D view [width] by [height] logical pixels, as its layout
  /// sizes it.
  ///
  /// A size without area, such as a collapsed pane, or an unbounded one
  /// leaves the last viewport in place, since no lens frames into it.
  void setViewport(double width, double height) {
    if (!_fillable(width) || !_fillable(height)) return;
    _director.viewport = vm.Vector2(width, height);
  }

  /// Whether a viewport side of [extent] pixels has a size to frame for.
  static bool _fillable(double extent) => extent.isFinite && extent > 0;

  /// Turn the camera by a drag of [dx] and [dy] pixels.
  void orbit(double dx, double dy) => _director.orbit(vm.Vector2(dx, dy));

  /// Slide the look-at point with a drag of [dx] and [dy] pixels.
  void pan(double dx, double dy) => _director.pan(vm.Vector2(dx, dy));

  /// Zoom by a pinch that spread the fingers by [scale].
  void zoom(double scale) => _director.zoom(scale);

  /// Zoom by a scroll of [dy] pixels.
  void scroll(double dy) => _director.scroll(dy);

  /// The camera pose of this frame, filming [target].
  ///
  /// The scene holds its target until a fact changes, so a target
  /// identical to the last one is already the cinematographer's shot.
  CameraPose frame(FramingTarget target) {
    if (!identical(target, _filmed)) {
      _filmed = target;
      _cinematographer.shot = _shotOf(target);
    }

    return _director.frame();
  }

  /// The shot of [target]: its region, and the tool as the subject with
  /// its lookahead, so the tool's reach covers the path it runs next
  /// (§spec:subject-framing).
  static Shot _shotOf(FramingTarget target) {
    final region = target.region;
    final subject = target.subject;

    return Shot(
      region: region == null
          ? null
          : vm.Aabb3.minMax(region.minBounds.clone(), region.maxBounds.clone()),
      subject: subject == null
          ? null
          : Subject(
              position: subject.clone(),
              lookahead: [
                for (final waypoint in target.lookahead)
                  Waypoint(
                    position: waypoint.position.clone(),
                    after: waypoint.after,
                  ),
              ],
            ),
    );
  }
}
