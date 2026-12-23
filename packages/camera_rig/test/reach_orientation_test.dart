import 'dart:math' as math;

import 'package:camera_rig/camera_rig.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart';

/// [angle] wrapped into (−π, π], the short way round.
double signedAngle(double angle) =>
    math.atan2(math.sin(angle), math.cos(angle));

void main() {
  const minimumExtent = 100.0;
  const orientation = OrientationStyle(timeConstant: Duration(seconds: 5));
  const style = CinematographerStyle(
    minimumExtent: minimumExtent,
    orientation: orientation,
  );

  /// The default front, −Y, as the yaw of the camera's side.
  const preferred = -math.pi / 2;

  /// Edges of the front window, in degrees from the preferred azimuth.
  const leftEdge = -90.0;
  const rightEdge = 55.0;

  /// Long enough for any turn here to dwell and settle.
  const settle = Duration(seconds: 60);
  const span = Duration(seconds: 600);
  const frameInterval = Duration(milliseconds: 250);

  const angleTolerance = 1e-9;
  const settledDegrees = 0.5;

  late DateTime now;
  DateTime clock() => now;

  setUp(() => now = DateTime(2026));

  Cinematographer cinematographer() => Cinematographer(
    rig: CameraRig(clock: clock),
    clock: clock,
    style: style,
    random: math.Random(7),
  )..preferredAzimuth = preferred;

  final still = Shot(subject: Subject(position: Vector3.zero()));

  /// A subject at the origin whose path runs [rows] passes of [length]
  /// back and forth along [axisDegrees] from +X, each [stepover] across
  /// from the last, two seconds a pass.
  Shot passes(
    double axisDegrees, {
    double length = 200,
    int rows = 6,
    double stepover = 0,
  }) {
    final along = Vector3(
      math.cos(radians(axisDegrees)),
      math.sin(radians(axisDegrees)),
      0,
    );
    final across = Vector3(-along.y, along.x, 0);
    const pass = Duration(seconds: 2);
    const step = Duration(milliseconds: 200);
    final lookahead = <Waypoint>[];
    var after = Duration.zero;
    for (var row = 0; row < rows; row++) {
      final side = across * (stepover * row);
      if (row > 0) {
        after += step;
        lookahead.add(
          Waypoint(
            position: along * (row.isOdd ? length : 0) + side,
            after: after,
          ),
        );
      }
      after += pass;
      lookahead.add(
        Waypoint(
          position: along * (row.isOdd ? 0 : length) + side,
          after: after,
        ),
      );
    }

    return Shot(
      subject: Subject(position: Vector3.zero(), lookahead: lookahead),
    );
  }

  /// A subject spiralling out from [inner] to [outer] about the origin
  /// at a steady [speed] over the orientation horizon.
  Shot spiral({double inner = 40, double outer = 60, double speed = 16.7}) {
    const step = Duration(milliseconds: 100);
    final steps = orientation.horizon.inMilliseconds ~/ step.inMilliseconds;
    final lookahead = <Waypoint>[];
    var angle = 0.0;
    for (var i = 1; i <= steps; i++) {
      final radius = inner + (outer - inner) * i / steps;
      angle += speed * step.inMilliseconds / 1000 / radius;
      lookahead.add(
        Waypoint(
          position: Vector3(
            radius * math.cos(angle),
            radius * math.sin(angle),
            0,
          ),
          after: step * i,
        ),
      );
    }

    return Shot(
      subject: Subject(position: Vector3(inner, 0, 0), lookahead: lookahead),
    );
  }

  /// The yaws, in degrees from the preferred azimuth, of [camera]
  /// filming for [length] at the frame interval.
  List<double> yawsOver(Cinematographer camera, Duration length) {
    final frames = length.inMilliseconds ~/ frameInterval.inMilliseconds;

    return [
      for (var i = 0; i < frames; i++)
        () {
          now = now.add(frameInterval);
          return degrees(signedAngle(camera.frame().yaw - preferred));
        }(),
    ];
  }

  /// The orbit's center, in degrees from the preferred azimuth.
  double centerOf(Cinematographer camera) =>
      degrees(signedAngle(camera.orbitAzimuth - preferred));

  /// The orbit's center after [camera] films [shot] until it settles.
  double settledCenter(Cinematographer camera, Shot shot) {
    camera.shot = shot;
    yawsOver(camera, settle);

    return centerOf(camera);
  }

  /// The yaws of a fresh camera filming [shot] for the span.
  List<double> yawsOf(Shot shot) {
    now = DateTime(2026);
    final camera = cinematographer()..shot = shot;

    return yawsOver(camera, span);
  }

  group('Cinematographer reach orientation', () {
    test('faces a path along one axis side on', () {
      // An axis at 100° has perpendiculars at 10° and −170°; −170° lies
      // 80° to the preferred side's left, inside the window.
      expect(
        settledCenter(cinematographer(), passes(100)),
        closeTo(-80, settledDegrees),
      );
    });

    test('counts a raster with stepovers by its rows', () {
      expect(
        settledCenter(cinematographer(), passes(100, stepover: 10)),
        closeTo(-80, settledDegrees),
      );
    });

    test('takes the perpendicular nearer the preferred side', () {
      // An axis at 120° has perpendiculars at 30° and −150°; −150° lies
      // 60° from the preferred side, 30° lies 120° from it.
      expect(
        settledCenter(cinematographer(), passes(120)),
        closeTo(-60, settledDegrees),
      );
    });

    test('reads the axis without a sign', () {
      expect(
        settledCenter(cinematographer(), passes(280)),
        closeTo(-80, settledDegrees),
      );
    });

    test('clamps the side on azimuth to the front window', () {
      // An axis at 60° has perpendiculars at −30° and 150°; −30° lies 60°
      // to the preferred side's right, past the window's 55°.
      expect(
        settledCenter(cinematographer(), passes(60)),
        closeTo(rightEdge, settledDegrees),
      );
    });

    test('never sways past the front window while turned', () {
      for (final axis in [60.0, 100.0, 135.0, 45.0, 170.0]) {
        now = DateTime(2026);
        final camera = cinematographer()..shot = passes(axis);

        for (final yaw in yawsOver(camera, span)) {
          expect(yaw, greaterThanOrEqualTo(leftEdge - angleTolerance));
          expect(yaw, lessThanOrEqualTo(rightEdge + angleTolerance));
        }
      }
    });

    test('a path that travels every way keeps the ordinary orbit', () {
      final ordinary = yawsOf(still);
      final square = Shot(
        subject: Subject(
          position: Vector3.zero(),
          lookahead: [
            for (var loop = 0; loop < 3; loop++)
              for (final (i, corner) in [
                Vector3(150, 0, 0),
                Vector3(150, 150, 0),
                Vector3(0, 150, 0),
                Vector3.zero(),
              ].indexed)
                Waypoint(
                  position: corner,
                  after: Duration(seconds: loop * 4 + i + 1),
                ),
          ],
        ),
      );
      final shots = {
        'an outer spiral, whose four seconds read as a line': spiral(),
        'an inner spiral': spiral(inner: 5, outer: 30),
        'a square contour': square,
        'a path shorter than the minimum extent': passes(
          100,
          length: minimumExtent / 8,
        ),
        'a plunge': Shot(
          subject: Subject(
            position: Vector3.zero(),
            lookahead: [
              Waypoint(
                position: Vector3(0, 0, -400),
                after: const Duration(seconds: 1),
              ),
            ],
          ),
        ),
      };

      for (final MapEntry(key: name, value: shot) in shots.entries) {
        expect(yawsOf(shot), ordinary, reason: name);
      }
    });

    test('keeps its side while the other is not clearly nearer', () {
      final camera = cinematographer();
      settledCenter(camera, passes(120));

      // An axis at 85° has perpendiculars 85° right and 95° left of the
      // preferred side: nearer on the right, but within the side margin.
      expect(
        settledCenter(camera, passes(85)),
        closeTo(leftEdge, settledDegrees),
      );
    });

    test('changes side once the other is clearly nearer', () {
      final camera = cinematographer();
      settledCenter(camera, passes(100));

      // An axis at 60° has perpendiculars 60° right and 120° left.
      expect(
        settledCenter(camera, passes(60)),
        closeTo(rightEdge, settledDegrees),
      );
    });

    test('ignores a change within the dead band', () {
      final camera = cinematographer();
      settledCenter(camera, passes(100));

      // An axis at 105° faces side on at 75° left, 5° from the 80° held.
      expect(settledCenter(camera, passes(105)), closeTo(-80, settledDegrees));
    });

    test('ignores a path shorter than the dwell', () {
      final ordinary = yawsOf(still);
      now = DateTime(2026);
      final camera = cinematographer()..shot = passes(100);
      final brief = yawsOver(camera, orientation.dwell ~/ 2);
      camera.shot = still;
      final after = yawsOver(camera, span - orientation.dwell ~/ 2);

      expect([...brief, ...after], ordinary);
    });

    test('turns no faster than the maximum turn rate', () {
      final camera = cinematographer()..shot = passes(100);
      var previous = centerOf(camera);
      final maxStep =
          degrees(orientation.maxTurnRate) *
              frameInterval.inMilliseconds /
              Duration.millisecondsPerSecond +
          angleTolerance;

      final frames = settle.inMilliseconds ~/ frameInterval.inMilliseconds;
      for (var i = 0; i < frames; i++) {
        yawsOver(camera, frameInterval);
        final center = centerOf(camera);
        expect((center - previous).abs(), lessThanOrEqualTo(maxStep));
        previous = center;
      }
      expect(previous, closeTo(-80, settledDegrees));
    });

    test('returns to the ordinary orbit once the path loses its axis', () {
      final ordinaryCenter = centerOf(cinematographer());
      final camera = cinematographer();
      settledCenter(camera, passes(100));

      expect(
        settledCenter(camera, still),
        closeTo(ordinaryCenter, settledDegrees),
      );
    });

    test('turns without a jump', () {
      const displayFrame = Duration(milliseconds: 16);
      final camera = cinematographer();
      yawsOver(camera, settle);
      var previous = camera.frame().yaw;
      camera.shot = passes(100);

      final frames = settle.inMilliseconds ~/ displayFrame.inMilliseconds;
      for (var i = 0; i < frames; i++) {
        now = now.add(displayFrame);
        final yaw = camera.frame().yaw;
        expect(signedAngle(yaw - previous).abs(), lessThan(radians(1)));
        previous = yaw;
      }
    });
  });
}
