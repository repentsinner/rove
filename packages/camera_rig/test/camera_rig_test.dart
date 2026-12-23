import 'dart:math' as math;

import 'package:camera_rig/camera_rig.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart';

void main() {
  const tolerance = 1e-9;

  late DateTime now;
  DateTime clock() => now;

  setUp(() => now = DateTime(2026));

  group('CameraRig orbit', () {
    test('places the eye on a sphere about the target', () {
      final rig = CameraRig(clock: clock)
        ..place(target: Vector3(10, 20, 30), yaw: 0, pitch: 0, distance: 100);

      final pose = rig.advance();

      expect(pose.eye.x, closeTo(110, tolerance));
      expect(pose.eye.y, closeTo(20, tolerance));
      expect(pose.eye.z, closeTo(30, tolerance));
      expect(pose.target, Vector3(10, 20, 30));
    });

    test('measures yaw from +X toward +Y and pitch up toward +Z', () {
      final rig = CameraRig(clock: clock)
        ..place(yaw: math.pi / 2, pitch: math.pi / 4, distance: 10);

      final eye = rig.advance().eye;

      expect(eye.x, closeTo(0, tolerance));
      expect(eye.y, closeTo(10 * math.cos(math.pi / 4), tolerance));
      expect(eye.z, closeTo(10 * math.sin(math.pi / 4), tolerance));
    });

    test('an orbit turns the camera about its target', () {
      final rig = CameraRig(clock: clock)..place(yaw: 0, pitch: 0);

      rig.orbit(yaw: 0.5, pitch: 0.25);

      expect(rig.pose.yaw, closeTo(0.5, tolerance));
      expect(rig.pose.pitch, closeTo(0.25, tolerance));
    });

    test('an orbit wraps the yaw into one turn', () {
      final rig = CameraRig(clock: clock)..place(yaw: 0);

      rig.orbit(yaw: -0.5);

      expect(rig.pose.yaw, closeTo(2 * math.pi - 0.5, tolerance));
    });

    test('an orbit holds the pitch within the limits', () {
      final rig = CameraRig(
        clock: clock,
        limits: const RigLimits(minPitch: -1, maxPitch: 1),
      )..place(pitch: 0);

      rig.orbit(pitch: 5);

      expect(rig.pose.pitch, 1);
    });
  });

  group('CameraRig truck', () {
    test('moves the target along the camera right and up', () {
      // Looking along +Y from the -Y side: right is +X and up is +Z.
      final rig = CameraRig(clock: clock)
        ..place(target: Vector3.zero(), yaw: -math.pi / 2, pitch: 0);

      rig.truck(right: 5, up: 3);

      final pose = rig.advance();
      expect(pose.target.x, closeTo(5, tolerance));
      expect(pose.target.y, closeTo(0, tolerance));
      expect(pose.target.z, closeTo(3, tolerance));
    });

    test('keeps the distance and the angles', () {
      final rig = CameraRig(clock: clock)
        ..place(yaw: 1, pitch: 0.5, distance: 200);

      rig.truck(right: 40, up: -20);

      final pose = rig.advance();
      expect(pose.yaw, 1);
      expect(pose.pitch, 0.5);
      expect(pose.distance, 200);
      expect((pose.eye - pose.target).length, closeTo(200, 1e-6));
    });

    test('stays where it moved the target rather than easing back', () {
      final rig = CameraRig(clock: clock)
        ..place(target: Vector3.zero(), yaw: -math.pi / 2, pitch: 0);

      rig.truck(right: 50);
      now = now.add(const Duration(seconds: 5));

      expect(rig.advance().target.x, closeTo(50, tolerance));
    });
  });

  group('CameraRig dolly', () {
    test('scales the distance', () {
      final rig = CameraRig(clock: clock)..place(distance: 200);

      rig.dolly(0.5);

      expect(rig.advance().distance, 100);
    });

    test('holds the distance within the limits', () {
      final rig = CameraRig(
        clock: clock,
        limits: const RigLimits(minDistance: 50, maxDistance: 1000),
      )..place(distance: 200);

      rig.dolly(100);
      expect(rig.pose.distance, 1000);

      rig.dolly(0.001);
      expect(rig.pose.distance, 50);
    });
  });

  group('CameraRig damped follow', () {
    const frameInterval = Duration(milliseconds: 16);
    const follow = RigFollow(
      target: Duration(milliseconds: 400),
      distance: Duration(milliseconds: 1200),
    );

    late CameraRig rig;

    setUp(() => rig = CameraRig(clock: clock, follow: follow));

    /// Advance frames every [interval] for [duration] and return the last
    /// pose.
    CameraPose drawFrames(Duration duration, {Duration? interval}) {
      final step = interval ?? frameInterval;
      final frames = duration.inMicroseconds ~/ step.inMicroseconds;
      late CameraPose pose;
      for (var frame = 0; frame < frames; frame++) {
        now = now.add(step);
        pose = rig.advance();
      }
      return pose;
    }

    test('a distant setpoint eases in rather than snapping', () {
      rig.aim(target: Vector3(300, 0, 0));

      final target = drawFrames(frameInterval).target;

      expect(target.x, greaterThan(0));
      expect(target.x, lessThan(150));
    });

    test('the target keeps up with a setpoint in continuous motion', () {
      const speed = 100.0;
      const reportInterval = Duration(milliseconds: 20);
      var setpoint = Vector3.zero();
      for (var tick = 1; tick <= 150; tick++) {
        now = now.add(reportInterval);
        setpoint = Vector3(
          speed * tick * reportInterval.inMilliseconds / 1e3,
          0,
          0,
        );
        rig
          ..aim(target: setpoint)
          ..advance();
      }

      // A damped follow trails a moving setpoint by a bounded lag; a
      // stalled one stays near where the motion began.
      expect(rig.pose.target.x, greaterThan(setpoint.x * 0.75));
    });

    test('the target settles on a setpoint that stops', () {
      rig.aim(target: Vector3(80, -40, 10));

      final target = drawFrames(const Duration(seconds: 3)).target;

      expect((target - Vector3(80, -40, 10)).length, lessThan(0.1));
    });

    test('the follow converges at the same rate at any frame rate', () {
      const elapsed = Duration(milliseconds: 500);
      final start = now;
      final slow = CameraRig(clock: clock, follow: follow)
        ..aim(target: Vector3(300, 0, 0));
      rig.aim(target: Vector3(300, 0, 0));

      final fast = drawFrames(
        elapsed,
        interval: const Duration(milliseconds: 5),
      ).target;
      now = start.add(elapsed);
      final slowTarget = slow.advance().target;

      expect(slowTarget.x, closeTo(fast.x, 1.0));
    });

    test('the distance converges with its own time constant', () {
      rig
        ..place(distance: 100)
        ..aim(target: Vector3(100, 0, 0), distance: 200);

      final pose = drawFrames(const Duration(milliseconds: 400));

      // One target time constant closes 63 % of the target's gap and
      // a third of a distance time constant closes 28 % of the distance's.
      expect(pose.target.x, closeTo(63.2, 1));
      expect(pose.distance, closeTo(128.3, 1));
    });

    test('the orientation takes the short way round', () {
      rig
        ..place(yaw: 0.1)
        ..aim(yaw: 2 * math.pi - 0.1);

      final pose = drawFrames(const Duration(seconds: 1));

      // With no orientation time constant the yaw arrives at once, and it
      // arrives by the short way: never through a half turn.
      final step = math.atan2(
        math.sin(pose.yaw - 0.1),
        math.cos(pose.yaw - 0.1),
      );
      expect(step, closeTo(-0.2, 1e-6));
    });
  });

  group('CameraRig fit', () {
    final verticalFov = 2 * math.atan(0.5);
    final box = Aabb3.minMax(Vector3(-30, -40, 0), Vector3(30, 40, 120));

    test('centers on the box', () {
      final rig = CameraRig(clock: clock)
        ..lens = Lens(verticalFieldOfView: verticalFov)
        ..viewport = Vector2(1600, 900);

      expect(rig.fit(box).center, Vector3(0, 0, 60));
    });

    test('fits the bounding sphere within the vertical field of a wide '
        'viewport', () {
      final rig = CameraRig(clock: clock)
        ..lens = Lens(verticalFieldOfView: verticalFov)
        ..viewport = Vector2(1600, 900);
      final radius = (box.max - box.min).length / 2;

      final distance = rig.fit(box).distance;

      expect(distance * math.sin(verticalFov / 2), closeTo(radius, 1e-6));
    });

    test('fits the bounding sphere within the horizontal field of a tall '
        'viewport', () {
      final rig = CameraRig(clock: clock)
        ..lens = Lens(verticalFieldOfView: verticalFov)
        ..viewport = Vector2(500, 1000);
      final radius = (box.max - box.min).length / 2;
      final horizontalFov = 2 * math.atan(math.tan(verticalFov / 2) * 0.5);

      final distance = rig.fit(box).distance;

      expect(distance * math.sin(horizontalFov / 2), closeTo(radius, 1e-6));
    });

    test('fits a viewport with no width as a square one', () {
      final rig = CameraRig(clock: clock)
        ..lens = Lens(verticalFieldOfView: verticalFov)
        ..viewport = Vector2(0, 1000);
      final radius = (box.max - box.min).length / 2;

      final distance = rig.fit(box).distance;

      expect(distance.isFinite, isTrue);
      expect(distance * math.sin(verticalFov / 2), closeTo(radius, 1e-6));
    });

    test('keeps every corner in frame at every yaw', () {
      final rig = CameraRig(clock: clock)
        ..lens = Lens(verticalFieldOfView: verticalFov)
        ..viewport = Vector2(1600, 900);
      final framing = rig.fit(box);
      final halfVertical = verticalFov / 2;
      final halfHorizontal = math.atan(math.tan(halfVertical) * 1600 / 900);

      for (var degrees = 0; degrees < 360; degrees += 15) {
        rig.place(
          target: framing.center,
          yaw: degrees * math.pi / 180,
          pitch: 0.4,
          distance: framing.distance,
        );
        final pose = rig.advance();
        final forward = (pose.target - pose.eye).normalized();
        for (final corner in _corners(box)) {
          final toCorner = corner - pose.eye;
          final depth = toCorner.dot(forward);
          final across = toCorner.dot(pose.right).abs() / depth;
          final upward = toCorner.dot(pose.up).abs() / depth;
          expect(across, lessThanOrEqualTo(math.tan(halfHorizontal) + 1e-9));
          expect(upward, lessThanOrEqualTo(math.tan(halfVertical) + 1e-9));
        }
      }
    });
  });
}

Iterable<Vector3> _corners(Aabb3 box) sync* {
  for (final x in [box.min.x, box.max.x]) {
    for (final y in [box.min.y, box.max.y]) {
      for (final z in [box.min.z, box.max.z]) {
        yield Vector3(x, y, z);
      }
    }
  }
}
