import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('RapidTestPattern', () {
    final origin = Point.xyz(-100.0, -200.0, -10.0);

    /// @spec §spec:motionplan-hierarchy — RapidTestPattern generates 2×repetitions segments
    test('generates correct segment count', () {
      final pattern = RapidTestPattern(
        origin: origin,
        axis: Axis.x,
        travelDistance: 50.0,
        repetitions: 3,
      );

      // 3 reps × 2 moves (forward + return) = 6 segments
      expect(pattern.segments, hasLength(6));
    });

    /// @spec §spec:motionplan-hierarchy — RapidTestPattern segments are all rapid moves
    test('all segments are rapid', () {
      final pattern = RapidTestPattern(
        origin: origin,
        axis: Axis.y,
        travelDistance: 25.0,
        repetitions: 2,
      );

      for (final segment in pattern.segments) {
        expect(segment, isA<RapidSegment>());
      }
    });

    /// @spec §spec:motionplan-hierarchy — RapidTestPattern reciprocates along specified axis
    test('reciprocates along X axis', () {
      final pattern = RapidTestPattern(
        origin: origin,
        axis: Axis.x,
        travelDistance: 50.0,
        repetitions: 1,
      );

      // Forward: origin → origin + 50 on X
      final forward = pattern.segments[0];
      expect(forward.start, equals(origin));
      expect(forward.end.x, closeTo(origin.x + 50.0, 0.001));
      expect(forward.end.y, equals(origin.y));
      expect(forward.end.z, equals(origin.z));

      // Return: far → origin
      final returnSeg = pattern.segments[1];
      expect(returnSeg.end, equals(origin));
    });

    test('reciprocates along Z axis', () {
      final pattern = RapidTestPattern(
        origin: origin,
        axis: Axis.z,
        travelDistance: 10.0,
        repetitions: 1,
      );

      final forward = pattern.segments[0];
      expect(forward.end.z, closeTo(origin.z + 10.0, 0.001));
      expect(forward.end.x, equals(origin.x));
      expect(forward.end.y, equals(origin.y));
    });

    group('toGCode', () {
      /// @spec §spec:motionplan-hierarchy — RapidTestPattern.toGCode emits G53 G0 commands
      test('emits G53 G0 commands', () {
        final pattern = RapidTestPattern(
          origin: origin,
          axis: Axis.x,
          travelDistance: 50.0,
          repetitions: 2,
        );

        final gcode = pattern.toGCode();

        expect(gcode, hasLength(4)); // 2 reps × 2 moves
        for (final cmd in gcode) {
          expect(cmd, startsWith('G21 G53 G0'));
        }
      });

      test('gcode coordinates match segment endpoints', () {
        final pattern = RapidTestPattern(
          origin: Point.xyz(0.0, 0.0, 0.0),
          axis: Axis.x,
          travelDistance: 100.0,
          repetitions: 1,
        );

        final gcode = pattern.toGCode();
        // Forward move should target X100
        expect(gcode[0], contains('X100'));
        // Return move should target X0
        expect(gcode[1], contains('X0'));
      });
    });

    test('is a MotionPlan', () {
      final pattern = RapidTestPattern(
        origin: origin,
        axis: Axis.x,
        travelDistance: 50.0,
        repetitions: 1,
      );

      expect(pattern, isA<MotionPlan>());
    });

    test('distance is non-zero', () {
      final pattern = RapidTestPattern(
        origin: origin,
        axis: Axis.x,
        travelDistance: 50.0,
        repetitions: 2,
      );

      // 4 moves × 50mm = 200mm total
      expect(pattern.distance.mm, closeTo(200.0, 0.001));
    });
  });
}
