import 'dart:math' as math;

import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart'
    show FramingTarget, FramingWaypoint;
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

void main() {
  const tolerance = 1e-6;
  const animationSeconds = 600;

  late DateTime now;
  late CameraDirectorService service;

  /// The target the scene publishes, which every frame films.
  late FramingTarget published;

  setUp(() {
    now = DateTime(2026);
    service = CameraDirectorService(clock: () => now)..setViewport(800, 600);
    published = FramingTarget(region: _point(vm.Vector3.zero()));
  });

  /// The camera pose of a frame that films the published target.
  CameraPose frame() => service.frame(published);

  /// The scene publishes a target that follows the tool at [position].
  void followTool(vm.Vector3 position) =>
      published = FramingTarget(subject: position);

  /// Orbit offsets of the auto camera over [seconds] of animation.
  List<vm.Vector3> autoOffsets(int seconds) => [
    for (var t = 0; t <= seconds; t++)
      () {
        if (t > 0) now = now.add(const Duration(seconds: 1));
        final pose = frame();
        return pose.eye - pose.target;
      }(),
  ];

  /// @spec §spec:camera-front-bias — the default views look from the operator's side
  group('CameraDirectorService operator front', () {
    test('an operator on the +Y side sees the auto orbit from +Y', () {
      service.setOperatorFront(vm.Vector3(0, 1, 0));

      for (final offset in autoOffsets(animationSeconds)) {
        expect(offset.y, greaterThanOrEqualTo(-tolerance));
      }
    });

    test('the default operator, on the -Y side, sees the auto orbit from '
        '-Y', () {
      for (final offset in autoOffsets(animationSeconds)) {
        expect(offset.y, lessThanOrEqualTo(tolerance));
      }
    });

    test('an operator on the +X side sees the auto orbit from +X', () {
      service.setOperatorFront(vm.Vector3(1, 0, 0));

      for (final offset in autoOffsets(animationSeconds)) {
        expect(offset.x, greaterThanOrEqualTo(-tolerance));
      }
    });
  });

  /// @spec §spec:camera-target-responsiveness — the camera converges on a
  /// moving target instead of stalling until motion stops
  group('CameraDirectorService target follow', () {
    const reportInterval = Duration(milliseconds: 20);
    const frameInterval = Duration(milliseconds: 16);
    const feedMmPerSecond = 100.0;

    /// Report a position every [reportInterval] for [duration] while the
    /// tool moves along +X at [feedMmPerSecond], drawing a frame after
    /// each report. Returns the last reported position.
    vm.Vector3 moveContinuously(Duration duration) {
      final ticks = duration.inMicroseconds ~/ reportInterval.inMicroseconds;
      var position = vm.Vector3.zero();
      for (var tick = 1; tick <= ticks; tick++) {
        now = now.add(reportInterval);
        final seconds = tick * reportInterval.inMicroseconds / 1e6;
        position = vm.Vector3(feedMmPerSecond * seconds, 0, 0);
        followTool(position);
        frame();
      }
      return position;
    }

    /// Draw frames every [frameInterval] for [duration] and return the
    /// last frame's target.
    vm.Vector3 drawFrames(Duration duration) {
      final frames = duration.inMicroseconds ~/ frameInterval.inMicroseconds;
      late vm.Vector3 target;
      for (var drawn = 0; drawn < frames; drawn++) {
        now = now.add(frameInterval);
        target = frame().target;
      }
      return target;
    }

    test('the target keeps up with a tool in continuous motion', () {
      final reported = moveContinuously(const Duration(seconds: 3));

      final target = frame().target;
      // A damped follow trails a moving setpoint by a bounded lag; a
      // stalled one stays near where the motion began.
      expect(target.x, greaterThan(reported.x * 0.75));
    });

    test('the target settles on the tool once it stops', () {
      final reported = moveContinuously(const Duration(seconds: 1));

      final target = drawFrames(const Duration(seconds: 3));

      expect((target - reported).length, lessThan(0.1));
    });

    test('a distant target eases in rather than snapping', () {
      frame();
      published = FramingTarget(region: _point(vm.Vector3(300, 0, 0)));

      final target = drawFrames(frameInterval);

      expect(target.x, greaterThan(0));
      expect(target.x, lessThan(150));
    });
  });

  /// @spec §spec:camera-front-bias — dragging turns the scene with the pointer
  group('CameraDirectorService drag', () {
    test('a drag to the right turns the camera clockwise seen from above', () {
      final before = frame().yaw;

      service.orbit(10, 0);

      final after = frame().yaw;
      // The azimuth wraps at a full turn, so compare the signed step.
      final step = math.atan2(
        math.sin(after - before),
        math.cos(after - before),
      );
      expect(step, lessThan(0));
    });
  });

  /// @spec §spec:camera-control — a pan holds the look-at point until the
  /// idle timeout, then the camera drifts back to the tool
  group('CameraDirectorService pan', () {
    const frameInterval = Duration(milliseconds: 16);

    /// Draw frames for [duration] and return the last frame's target.
    vm.Vector3 drawFrames(Duration duration) {
      var target = frame().target;
      final frames = duration.inMicroseconds ~/ frameInterval.inMicroseconds;
      for (var drawn = 0; drawn < frames; drawn++) {
        now = now.add(frameInterval);
        target = frame().target;
      }
      return target;
    }

    test('the look-at point moves with the pointer', () {
      final before = frame();

      service.pan(100, 0);

      final moved = frame().target - before.target;
      expect(moved.dot(before.right), lessThan(0));
    });

    test('the look-at point stays put while the tool moves on', () {
      followTool(vm.Vector3(10, 0, 0));
      drawFrames(const Duration(seconds: 3));
      service.pan(150, 0);
      final panned = frame().target;

      followTool(vm.Vector3(90, 40, 0));
      final held = drawFrames(const Duration(seconds: 7));

      expect((held - panned).length, lessThan(1e-6));
    });

    test('after the idle timeout the view drifts back to the tool', () {
      followTool(vm.Vector3(10, 0, 0));
      drawFrames(const Duration(seconds: 3));
      service.pan(150, 0);
      followTool(vm.Vector3(90, 40, 0));

      final settled = drawFrames(const Duration(seconds: 11));

      expect((settled - vm.Vector3(90, 40, 0)).length, lessThan(0.1));
    });
  });

  /// @spec §spec:camera-lens — the camera system owns the lens, and reads
  /// the viewport from the 3D view's layout
  group('CameraDirectorService lens and viewport', () {
    test('films through a 28 mm lens on a 24 mm sensor', () {
      expect(
        service.lens.verticalFieldOfView,
        closeTo(2 * math.atan(24 / (2 * 28)), tolerance),
      );
    });

    test('reports the viewport the 3D view lays out', () {
      service.setViewport(640, 480);

      expect(service.viewport, vm.Vector2(640, 480));
    });
  });

  /// @spec §spec:subject-framing — the tool and the idle model frame at the
  /// distances the views have always shown
  group('CameraDirectorService framing', () {
    /// Distances of one frame a second for [seconds] of auto orbit.
    List<double> distances(int seconds) => [
      for (var t = 0; t < seconds; t++)
        () {
          now = now.add(const Duration(seconds: 1));
          return frame().distance;
        }(),
    ];

    /// Seconds the distance takes to ease onto a new frame.
    const settleSeconds = 10;

    /// How much farther than a point the idle model's mean distance is.
    const widerFrameRatio = 1.3;

    double mean(List<double> values) =>
        values.reduce((a, b) => a + b) / values.length;

    setUp(() => service.setViewport(1600, 900));

    test('a still tool frames between about 60 and 120 mm', () {
      followTool(vm.Vector3(100, 200, -50));

      final swing = distances(animationSeconds);

      expect(swing.reduce(math.min), greaterThan(55));
      expect(swing.reduce(math.max), lessThan(125));
      expect(frame().target, vm.Vector3(100, 200, -50));
    });

    test('a point region frames about it at the same distances', () {
      published = FramingTarget(region: _point(vm.Vector3(0, 0, 400)));

      final swing = distances(animationSeconds);

      expect(swing.reduce(math.min), greaterThan(55));
      expect(swing.reduce(math.max), lessThan(125));
      expect(frame().target, vm.Vector3(0, 0, 400));
    });

    test('the idle model frames its whole bounds about their center', () {
      final model = BoundingBox(
        minBounds: vm.Vector3(-35, -59, -2),
        maxBounds: vm.Vector3(53, 190, 264),
      );
      published = FramingTarget(region: _point(vm.Vector3(0, 0, 400)));
      final pointSwing = distances(animationSeconds);

      published = FramingTarget(region: model);
      // The distance eases onto the new frame before the swing is read.
      distances(settleSeconds);
      final modelSwing = distances(animationSeconds);

      expect(frame().target, model.center);
      // The model's bounding sphere is about half again as wide as the
      // minimum frame's, so the orbit stands that much farther out.
      expect(mean(modelSwing) / mean(pointSwing), greaterThan(widerFrameRatio));
    });

    /// @spec §spec:subject-framing — the tool's reach holds the lookahead
    /// due within the framing horizon
    test('a running tool frames the path it covers within the horizon', () {
      final tool = vm.Vector3(100, 200, -50);
      final reach = vm.Vector3(300, 200, -50);
      published = FramingTarget(
        subject: tool,
        lookahead: [
          FramingWaypoint(position: reach, after: const Duration(seconds: 1)),
          // Due past the horizon, so it stays out of the frame.
          FramingWaypoint(
            position: vm.Vector3(3000, 200, -50),
            after: subjectFramingHorizon + const Duration(seconds: 1),
          ),
        ],
      );

      distances(settleSeconds);

      expect(frame().target, (tool + reach) / 2);
    });

    /// @spec §spec:camera-lens — fit-to-bounds fits the narrower field of
    /// view, which a tall narrow view makes the horizontal one
    test('a tall narrow view frames by its horizontal field of view', () {
      const tallWidth = 450.0;
      const tallHeight = 900.0;
      published = FramingTarget(region: _point(vm.Vector3(0, 0, 400)));
      final wide = distances(animationSeconds).reduce(math.min);

      service.setViewport(tallWidth, tallHeight);
      distances(settleSeconds);
      final tall = distances(animationSeconds).reduce(math.min);

      // The wide view fits by its vertical field of view, and the tall one
      // by its narrower horizontal field of view.
      final halfVertical = service.lens.verticalFieldOfView / 2;
      final halfHorizontal = math.atan(
        math.tan(halfVertical) * tallWidth / tallHeight,
      );
      final expected = math.sin(halfVertical) / math.sin(halfHorizontal);
      // The orbit's random periods move each window's nearest swing a
      // little.
      const relativeTolerance = 0.05;
      expect(tall / wide, closeTo(expected, expected * relativeTolerance));
    });

    /// @spec §spec:camera-lens — the camera frames for the last view it
    /// could fill while the pane has no area
    test('a collapsed pane keeps the last viewport, and frames as before '
        'once it opens again', () {
      published = FramingTarget(region: _point(vm.Vector3(0, 0, 400)));
      distances(settleSeconds);

      service
        ..setViewport(0, 500)
        ..setViewport(800, 0)
        ..setViewport(double.infinity, 500)
        ..setViewport(800, double.nan);
      expect(service.viewport, vm.Vector2(1600, 900));
      final collapsed = distances(animationSeconds);
      expect(collapsed.every((d) => d.isFinite), isTrue);
      final eye = frame().eye;
      expect(eye.isNaN || eye.isInfinite, isFalse);

      service.setViewport(1600, 900);
      final reopened = distances(animationSeconds);
      expect(reopened.reduce(math.min), greaterThan(55));
      expect(reopened.reduce(math.max), lessThan(125));
    });

    test('a target the scene publishes again changes nothing, and a new '
        'one moves the camera', () {
      final first = FramingTarget(region: _point(vm.Vector3(0, 0, 400)));
      published = first;
      distances(animationSeconds);
      final settled = frame().target;

      published = FramingTarget(region: _point(vm.Vector3(0, 0, 400)));
      now = now.add(const Duration(seconds: 1));
      expect(frame().target, settled);

      published = FramingTarget(subject: vm.Vector3(100, 0, 400));
      distances(animationSeconds);
      expect(frame().target, vm.Vector3(100, 0, 400));
    });
  });
}

/// The point box at [point].
BoundingBox _point(vm.Vector3 point) =>
    BoundingBox(minBounds: point.clone(), maxBounds: point.clone());
