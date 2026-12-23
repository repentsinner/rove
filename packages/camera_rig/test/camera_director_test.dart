import 'dart:math' as math;

import 'package:camera_rig/camera_rig.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart';

void main() {
  const tolerance = 1e-6;
  const frameInterval = Duration(milliseconds: 16);

  late DateTime now;
  DateTime clock() => now;

  late CameraRig rig;
  late Cinematographer cinematographer;
  late CameraDirector director;

  setUp(() {
    now = DateTime(2026);
    rig = CameraRig(
      clock: clock,
      follow: const RigFollow(target: Duration(milliseconds: 400)),
    );
    cinematographer = Cinematographer(
      rig: rig,
      clock: clock,
      random: math.Random(1),
    );
    director = CameraDirector(rig: rig, cinematographer: cinematographer)
      ..lens = Lens(verticalFieldOfView: 2 * math.atan(0.5))
      ..viewport = Vector2(800, 600);
  });

  /// Draw frames for [duration] and return the last pose.
  CameraPose drawFrames(Duration duration) {
    var pose = director.frame();
    final frames = duration.inMicroseconds ~/ frameInterval.inMicroseconds;
    for (var i = 0; i < frames; i++) {
      now = now.add(frameInterval);
      pose = director.frame();
    }
    return pose;
  }

  group('CameraDirector orbit', () {
    test('a drag to the right turns the camera clockwise seen from above', () {
      final before = director.frame().yaw;

      director.orbit(Vector2(10, 0));

      final after = director.frame().yaw;
      final step = math.atan2(
        math.sin(after - before),
        math.cos(after - before),
      );
      expect(step, lessThan(0));
    });

    test('a drag down raises the camera', () {
      final before = director.frame().pitch;

      director.orbit(Vector2(0, 10));

      expect(director.frame().pitch, greaterThan(before));
    });

    test('takes the camera from the cinematographer', () {
      director.orbit(Vector2(10, 0));

      expect(director.userHasCamera, isTrue);
    });
  });

  group('CameraDirector pan', () {
    test('moves the look-at point with the pointer', () {
      final before = director.frame();

      director.pan(Vector2(100, 0));

      final after = director.frame();
      // The scene follows the pointer to the right, so the target moves
      // to the camera's left by the width 100 pixels span at its depth.
      final unitsPerPixel =
          2 * before.distance * 0.5 / 600; // tan(fov / 2) is 0.5
      final moved = after.target - before.target;
      expect(moved.dot(before.right), closeTo(-100 * unitsPerPixel, 1e-6));
      expect(moved.dot(before.up), closeTo(0, 1e-6));
    });

    test('a drag down moves the look-at point up', () {
      final before = director.frame();

      director.pan(Vector2(0, 50));

      final moved = director.frame().target - before.target;
      expect(moved.dot(before.up), greaterThan(0));
    });

    test('holds the target off the shot until the idle timeout', () {
      cinematographer.shot = Shot(subject: Subject(position: Vector3.zero()));
      drawFrames(const Duration(seconds: 1));
      director.pan(Vector2(200, 0));
      final panned = director.frame().target;

      // The shot moves on while the user holds the camera.
      cinematographer.shot = Shot(
        subject: Subject(position: Vector3(0, 0, 40)),
      );
      final held = drawFrames(const Duration(seconds: 7)).target;

      expect((held - panned).length, lessThan(tolerance));
    });

    test('drifts back onto the shot after the idle timeout', () {
      cinematographer.shot = Shot(subject: Subject(position: Vector3.zero()));
      drawFrames(const Duration(seconds: 1));
      director.pan(Vector2(200, 0));
      final panned = director.frame().target;
      cinematographer.shot = Shot(
        subject: Subject(position: Vector3(0, 0, 40)),
      );
      drawFrames(const Duration(seconds: 8));

      // Converging rather than jumping: one frame after the timeout the
      // target has left the pan but not yet reached the shot.
      now = now.add(frameInterval);
      final resuming = director.frame().target;
      expect((resuming - panned).length, greaterThan(0));
      expect((resuming - Vector3(0, 0, 40)).length, greaterThan(1));

      final settled = drawFrames(const Duration(seconds: 3)).target;
      expect((settled - Vector3(0, 0, 40)).length, lessThan(0.1));
    });
  });

  group('CameraDirector zoom', () {
    test('a spreading pinch brings the camera closer', () {
      final before = director.frame().distance;

      director.zoom(2);

      expect(director.frame().distance, closeTo(before / 4, tolerance));
    });

    test('a positive scroll brings the camera closer', () {
      final before = director.frame().distance;

      director.scroll(100);

      expect(director.frame().distance, lessThan(before));
    });

    test('a negative scroll moves the camera away', () {
      final before = director.frame().distance;

      director.scroll(-100);

      expect(director.frame().distance, greaterThan(before));
    });
  });
}
