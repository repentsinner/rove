import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart';

import 'camera_pose.dart';
import 'camera_rig.dart';
import 'cinematographer.dart';
import 'lens.dart';

/// Turns the user's gestures into camera moves, and hands the camera
/// between the user and the cinematographer.
///
/// Each gesture arrives as an intent measured in viewport pixels. Any
/// intent takes the camera from the cinematographer, which takes it back
/// once the user leaves it alone for its idle timeout.
class CameraDirector {
  CameraDirector({
    required CameraRig rig,
    required Cinematographer cinematographer,
  }) : _rig = rig,
       _cinematographer = cinematographer;

  /// Radians the camera turns per pixel of an orbit drag.
  static const _orbitRadiansPerPixel = 0.01;

  /// Exponent of a pinch's scale in the dolly it makes: a pinch that
  /// doubles the fingers' spread brings the camera four times closer.
  static const _pinchExponent = 2;

  /// Natural log of the dolly per pixel of scroll. A scroll of 3000
  /// pixels away from the user brings the camera e times closer.
  static const _scrollDollyPerPixel = 1 / 3000;

  final CameraRig _rig;
  final Cinematographer _cinematographer;

  /// Whether the user, not the cinematographer, holds the camera.
  bool get userHasCamera => !_cinematographer.isFilming;

  /// The lens the camera films through.
  set lens(Lens lens) => _rig.lens = lens;

  /// The size of the view the camera fills, in pixels.
  set viewport(Vector2 size) => _rig.viewport = size;

  /// Turn the camera about its target by a drag of [pixels].
  ///
  /// A drag to the right turns the camera clockwise seen from above, so the
  /// scene follows the pointer. A drag down raises the camera.
  void orbit(Vector2 pixels) => _take(
    () => _rig.orbit(
      yaw: -pixels.x * _orbitRadiansPerPixel,
      pitch: pixels.y * _orbitRadiansPerPixel,
    ),
  );

  /// Slide the target across the view by a drag of [pixels].
  ///
  /// The point under the pointer at the target's depth stays under the
  /// pointer, so the scene moves with the drag.
  void pan(Vector2 pixels) => _take(() {
    final unitsPerPixel = _rig.unitsPerPixel;
    _rig.truck(right: -pixels.x * unitsPerPixel, up: pixels.y * unitsPerPixel);
  });

  /// Bring the camera closer by a pinch that spread the fingers by
  /// [scale].
  void zoom(double scale) =>
      _take(() => _rig.dolly(1 / math.pow(scale, _pinchExponent)));

  /// Move the camera by a scroll of [pixels]; positive scrolls bring it
  /// closer.
  void scroll(double pixels) =>
      _take(() => _rig.dolly(math.exp(-pixels * _scrollDollyPerPixel)));

  /// The pose of this frame.
  CameraPose frame() => _cinematographer.frame();

  /// Take the camera from the cinematographer, then make the user's
  /// [move]. Every intent comes through here, so none leaves the
  /// cinematographer filming.
  void _take(void Function() move) {
    _cinematographer.yieldToUser();
    move();
  }
}
