import 'dart:math' as math;

import 'package:camera_rig/camera_rig.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart';

void main() {
  const tolerance = 1e-6;
  const style = CinematographerStyle(minimumExtent: 100);

  /// A distance step a frame can take without reading as a jump.
  const maxDistanceStep = 3.0;

  late DateTime now;
  DateTime clock() => now;

  late CameraRig rig;

  setUp(() {
    now = DateTime(2026);
    rig = CameraRig(clock: clock);
  });

  Cinematographer cinematographer({int seed = 1}) => Cinematographer(
    rig: rig,
    clock: clock,
    style: style,
    random: math.Random(seed),
  );

  /// The poses of one frame a second for [seconds].
  List<CameraPose> film(Cinematographer camera, int seconds) => [
    for (var t = 0; t <= seconds; t++)
      () {
        if (t > 0) now = now.add(const Duration(seconds: 1));
        return camera.frame();
      }(),
  ];

  group('Cinematographer auto orbit', () {
    const seconds = 600;

    test('films from the preferred side', () {
      for (final azimuth in [math.pi / 2, -math.pi / 2, 0.0]) {
        final camera = cinematographer()..preferredAzimuth = azimuth;
        final preferred = Vector3(math.cos(azimuth), math.sin(azimuth), 0);

        for (final pose in film(camera, seconds)) {
          final offset = pose.eye - pose.target;
          expect(
            offset.dot(preferred),
            greaterThanOrEqualTo(-tolerance),
            reason: 'swung behind the subject from azimuth $azimuth',
          );
        }
      }
    });

    test('looks down on the target', () {
      final camera = cinematographer();

      for (final pose in film(camera, seconds)) {
        expect(pose.pitch, greaterThan(0));
      }
    });

    test('orbits the point it aims at', () {
      final camera = cinematographer()
        ..shot = Shot(subject: Subject(position: Vector3(50, 60, 70)));

      final pose = film(camera, 5).last;

      expect((pose.target - Vector3(50, 60, 70)).length, lessThan(tolerance));
    });
  });

  group('Cinematographer handover', () {
    test('holds still while the user has the camera', () {
      final camera = cinematographer();
      film(camera, 3);
      camera.yieldToUser();
      rig.orbit(yaw: 0.3);
      final held = camera.frame();

      final later = film(camera, 7).last;

      expect(camera.isFilming, isFalse);
      expect(later.yaw, closeTo(held.yaw, tolerance));
      expect(later.pitch, closeTo(held.pitch, tolerance));
      expect(later.distance, closeTo(held.distance, tolerance));
    });

    test('takes the camera back after the idle timeout', () {
      final camera = cinematographer()..yieldToUser();

      now = now.add(const Duration(seconds: 7));
      camera.frame();
      expect(camera.isFilming, isFalse);

      now = now.add(const Duration(seconds: 1));
      camera.frame();
      expect(camera.isFilming, isTrue);
    });

    test('each user move restarts the idle timeout', () {
      final camera = cinematographer()..yieldToUser();

      now = now.add(const Duration(seconds: 5));
      camera.yieldToUser();
      now = now.add(const Duration(seconds: 5));
      camera.frame();

      expect(camera.isFilming, isFalse);
    });

    test('eases back from where the user left the camera', () {
      final camera = cinematographer()..yieldToUser();
      rig.place(yaw: 1, pitch: 0.5, distance: 250);
      now = now.add(style.idleTimeout);

      final resumed = camera.frame();

      expect(resumed.yaw, closeTo(1, tolerance));
      expect(resumed.pitch, closeTo(0.5, tolerance));
      expect(resumed.distance, closeTo(250, tolerance));
    });

    test('resumes without a jump', () {
      final camera = cinematographer()..yieldToUser();
      rig.place(yaw: 2, pitch: 0.6, distance: 380);
      now = now.add(style.idleTimeout);
      var previous = camera.frame();

      const frame = Duration(milliseconds: 16);
      const maxStep = 0.01;
      for (var i = 0; i < 300; i++) {
        now = now.add(frame);
        final pose = camera.frame();
        expect((pose.yaw - previous.yaw).abs(), lessThan(maxStep));
        expect((pose.pitch - previous.pitch).abs(), lessThan(maxStep));
        expect(
          (pose.distance - previous.distance).abs(),
          lessThan(maxDistanceStep),
        );
        previous = pose;
      }
    });
  });
}
