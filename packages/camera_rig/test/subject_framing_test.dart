import 'dart:math' as math;

import 'package:camera_rig/camera_rig.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart';

void main() {
  const tolerance = 1e-6;
  const minimumExtent = 100.0;
  const horizon = Duration(seconds: 4);
  const frameInterval = Duration(milliseconds: 16);

  late DateTime now;
  DateTime clock() => now;

  late CameraRig rig;
  late Cinematographer cinematographer;

  setUp(() {
    now = DateTime(2026);
    rig = CameraRig(
      clock: clock,
      follow: const RigFollow(
        target: Duration(milliseconds: 400),
        distance: Duration(milliseconds: 1200),
      ),
      lens: Lens(verticalFieldOfView: 2 * math.atan(0.5)),
      viewport: Vector2(1600, 900),
    );
    cinematographer = Cinematographer(
      rig: rig,
      clock: clock,
      style: const CinematographerStyle(minimumExtent: minimumExtent),
      random: math.Random(1),
    );
  });

  /// The frame the cinematographer fits for [shot].
  Framing framingOf(Shot shot) {
    cinematographer
      ..shot = shot
      ..frame();
    return cinematographer.framing!;
  }

  /// The rig's fit of the box from [min] to [max].
  Framing fitOf(Vector3 min, Vector3 max) => rig.fit(Aabb3.minMax(min, max));

  group('Cinematographer subject framing', () {
    test('a subject with no lookahead frames the minimum extent about its '
        'position', () {
      final framing = framingOf(
        Shot(subject: Subject(position: Vector3(10, 20, 30))),
      );

      final expected = fitOf(Vector3(-40, -30, -20), Vector3(60, 70, 80));
      expect(framing.center, Vector3(10, 20, 30));
      expect(framing.distance, closeTo(expected.distance, tolerance));
    });

    test('the reach takes in the lookahead within the framing horizon', () {
      final framing = framingOf(
        Shot(
          subject: Subject(
            position: Vector3.zero(),
            lookahead: [
              Waypoint(
                position: Vector3(400, 0, 0),
                after: const Duration(seconds: 2),
              ),
              Waypoint(position: Vector3(400, 300, 0), after: horizon),
            ],
          ),
        ),
      );

      final expected = fitOf(
        Vector3(0, 0, -minimumExtent / 2),
        Vector3(400, 300, minimumExtent / 2),
      );
      expect(framing.center, expected.center);
      expect(framing.distance, closeTo(expected.distance, tolerance));
    });

    test('the reach leaves out the lookahead beyond the horizon', () {
      final framing = framingOf(
        Shot(
          subject: Subject(
            position: Vector3.zero(),
            lookahead: [
              Waypoint(
                position: Vector3(900, 900, 0),
                after: horizon + const Duration(milliseconds: 1),
              ),
            ],
          ),
        ),
      );

      expect(framing.center, Vector3.zero());
    });

    test('a slow subject frames closer than a fast one', () {
      Subject moving(double speed) => Subject(
        position: Vector3.zero(),
        lookahead: [
          for (var second = 1; second <= 4; second++)
            Waypoint(
              position: Vector3(speed * second, 0, 0),
              after: Duration(seconds: second),
            ),
        ],
      );

      final slow = framingOf(Shot(subject: moving(5))).distance;
      final fast = framingOf(Shot(subject: moving(200))).distance;

      expect(slow, lessThan(fast));
    });

    test('frames the union of the region and the subject', () {
      final region = Aabb3.minMax(Vector3(-200, -100, 0), Vector3(0, 100, 50));

      final framing = framingOf(
        Shot(
          region: region,
          subject: Subject(position: Vector3(300, 0, 20)),
        ),
      );

      // The union is 50 deep, so its depth grows to the minimum extent.
      final expected = fitOf(Vector3(-200, -100, -25), Vector3(300, 100, 75));
      expect(framing.center, expected.center);
      expect(framing.distance, closeTo(expected.distance, tolerance));
    });

    test('a point region grows to the minimum extent', () {
      final point = Vector3(5, 5, 5);

      final framing = framingOf(Shot(region: Aabb3.minMax(point, point)));

      final expected = fitOf(
        point - Vector3.all(minimumExtent / 2),
        point + Vector3.all(minimumExtent / 2),
      );
      expect(framing.distance, closeTo(expected.distance, tolerance));
    });

    test('a frame wider than the minimum along one axis keeps that width', () {
      final framing = framingOf(
        Shot(region: Aabb3.minMax(Vector3(-300, 0, 0), Vector3(300, 0, 0))),
      );

      final expected = fitOf(
        Vector3(-300, -minimumExtent / 2, -minimumExtent / 2),
        Vector3(300, minimumExtent / 2, minimumExtent / 2),
      );
      expect(framing.distance, closeTo(expected.distance, tolerance));
    });

    test('a tall viewport frames from farther than a wide one', () {
      final shot = Shot(subject: Subject(position: Vector3.zero()));
      final wide = framingOf(shot).distance;

      rig.viewport = Vector2(600, 1200);
      final tall = framingOf(shot).distance;

      expect(tall, greaterThan(wide));
    });

    test('the auto orbit sways the distance about the fit', () {
      cinematographer.shot = Shot(subject: Subject(position: Vector3.zero()));
      final distances = <double>[];
      for (var second = 0; second < 600; second++) {
        now = now.add(const Duration(seconds: 1));
        distances.add(cinematographer.frame().distance);
      }

      final fit = cinematographer.framing!.distance;
      expect(distances.reduce(math.min), greaterThanOrEqualTo(fit * 2 / 3 - 1));
      expect(distances.reduce(math.max), lessThanOrEqualTo(fit * 4 / 3 + 1));
    });

    test('the first frame starts at its distance', () {
      cinematographer.shot = Shot(subject: Subject(position: Vector3.zero()));

      final pose = cinematographer.frame();

      final fit = cinematographer.framing!.distance;
      expect(pose.distance, greaterThanOrEqualTo(fit * 2 / 3 - tolerance));
      expect(pose.distance, lessThanOrEqualTo(fit * 4 / 3 + tolerance));
    });

    test('the distance converges more slowly than the target', () {
      cinematographer
        ..shot = Shot(subject: Subject(position: Vector3.zero()))
        ..frame();
      final startTarget = rig.pose.target.clone();
      final startFit = cinematographer.framing!.distance;
      final startDistance = rig.pose.distance;

      // The subject jumps far away and starts covering much more ground.
      final far = Vector3(500, 0, 0);
      cinematographer.shot = Shot(
        subject: Subject(
          position: far,
          lookahead: [
            Waypoint(
              position: far + Vector3(600, 0, 0),
              after: const Duration(seconds: 2),
            ),
          ],
        ),
      );
      for (var i = 0; i < 25; i++) {
        now = now.add(frameInterval);
        cinematographer.frame();
      }

      final framing = cinematographer.framing!;
      final targetClosed =
          (rig.pose.target - startTarget).length /
          (framing.center - startTarget).length;
      final ratio = rig.pose.distance / startDistance;
      final fitRatio = framing.distance / startFit;
      // The sway moves the distance little within a second, so compare the
      // share of the jump in fit the distance has covered.
      final distanceClosed = (ratio - 1) / (fitRatio - 1);
      expect(targetClosed, greaterThan(distanceClosed));
    });

    test('an empty shot keeps the frame it had', () {
      cinematographer
        ..shot = Shot(subject: Subject(position: Vector3(40, 0, 0)))
        ..frame();

      cinematographer
        ..shot = const Shot()
        ..frame();

      expect(cinematographer.framing!.center, Vector3(40, 0, 0));
    });
  });
}
