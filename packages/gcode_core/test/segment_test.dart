import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('Segment', () {
    final startPoint = Point.xyz(0.0, 0.0, 0.0);
    final endPoint = Point.xyz(10.0, 10.0, 5.0);
    final feedRate = FeedRate.mmPerMin(1000.0);

    group('RapidSegment', () {
      test('should create rapid segment correctly', () {
        final segment = Segment.rapid(startPoint, endPoint);

        expect(
          segment,
          isA<RapidSegment>()
              .having((s) => s.start, 'start', equals(startPoint))
              .having((s) => s.end, 'end', equals(endPoint))
              .having((s) => s.hasMovement, 'hasMovement', isTrue),
        );
      });

      test('should calculate distance correctly', () {
        final segment = Segment.rapid(startPoint, endPoint);
        // Distance from (0,0,0) to (10,10,5) = sqrt(10^2 + 10^2 + 5^2) = sqrt(100 + 100 + 25) = sqrt(225) = 15

        expect(segment.distance.mm, closeTo(15.0, 0.001));
      });

      test('should calculate travel time with rapid rate', () {
        final segment = Segment.rapid(startPoint, endPoint);
        final travelTime = segment.estimatedTravelTime;

        expect(travelTime, isNotNull);
        // Distance = 15mm at 10000 mm/min = 0.0015 minutes = 90 milliseconds
        expect(travelTime!.inMilliseconds, closeTo(90, 5));
      });

      test('should interpolate correctly', () {
        final segment = Segment.rapid(startPoint, endPoint);

        final midPoint = segment.interpolate(0.5);
        expect(midPoint.x, closeTo(5.0, 0.001));
        expect(midPoint.y, closeTo(5.0, 0.001));
        expect(midPoint.z, closeTo(2.5, 0.001));

        expect(segment.interpolate(0.0), equals(startPoint));
        expect(segment.interpolate(1.0), equals(endPoint));
      });

      test('should handle zero movement', () {
        final segment = Segment.rapid(startPoint, startPoint);

        expect(segment.hasMovement, isFalse);
        expect(segment.distance.isZero, isTrue);
        expect(segment.estimatedTravelTime, equals(Duration.zero));
      });

      /// @spec §spec:jogging — Distance carries no range policy; multi-metre
      /// segments compose freely without throwing.
      test('should compute distance for multi-metre segment', () {
        final farSegment = Segment.rapid(
          Point.xyz(0.0, 0.0, 0.0),
          Point.xyz(1225.0, 0.0, 0.0),
        );

        expect(farSegment.distance.mm, closeTo(1225.0, 0.001));
      });

      /// @spec §spec:clearance-route-optimization — Per-axis max velocity for RapidSegment time estimates
      test('should use custom maxVelocityMmPerMin when provided', () {
        final segment = Segment.rapid(
          startPoint,
          endPoint,
          maxVelocityMmPerMin: 3000.0,
        );

        final travelTime = segment.estimatedTravelTime;
        expect(travelTime, isNotNull);
        // Distance = 15mm at 3000 mm/min = 0.005 min = 300ms
        expect(travelTime!.inMilliseconds, closeTo(300, 5));
      });

      test(
        'should default to 10000 mm/min when maxVelocityMmPerMin not set',
        () {
          final segment = Segment.rapid(startPoint, endPoint);

          final travelTime = segment.estimatedTravelTime;
          expect(travelTime, isNotNull);
          // Distance = 15mm at 10000 mm/min = 0.0015 min = 90ms
          expect(travelTime!.inMilliseconds, closeTo(90, 5));
        },
      );
    });

    group('LinearSegment', () {
      test('should create linear segment correctly', () {
        final segment = Segment.linear(startPoint, endPoint, feedRate);

        expect(
          segment,
          isA<LinearSegment>()
              .having((s) => s.start, 'start', equals(startPoint))
              .having((s) => s.end, 'end', equals(endPoint))
              .having((s) => s.feedRate, 'feedRate', equals(feedRate))
              .having((s) => s.hasMovement, 'hasMovement', isTrue),
        );
      });

      test('should calculate travel time with feed rate', () {
        final segment = Segment.linear(startPoint, endPoint, feedRate);
        final travelTime = segment.estimatedTravelTime;

        expect(travelTime, isNotNull);
        // Distance = 15mm at 1000 mm/min = 0.015 minutes = 900 milliseconds
        expect(travelTime!.inMilliseconds, closeTo(900, 10));
      });

      test('should handle very low feed rate', () {
        final lowFeedRate = FeedRate.mmPerMin(1.0); // Minimum allowed
        final segment = Segment.linear(startPoint, endPoint, lowFeedRate);

        final travelTime = segment.estimatedTravelTime;
        expect(travelTime, isNotNull);
        // Distance = 15mm at 1 mm/min = 15 minutes = 900000 milliseconds
        expect(travelTime!.inMilliseconds, equals(900000));
      });
    });

    group('ArcSegment', () {
      final center = Point.xyz(5.0, 0.0, 0.0);
      final arcStart = Point.xyz(0.0, 0.0, 0.0);
      final arcEnd = Point.xyz(10.0, 0.0, 0.0);

      test('should create arc segment correctly', () {
        final segment = Segment.arc(arcStart, arcEnd, center, true, feedRate);

        expect(
          segment,
          isA<ArcSegment>()
              .having((s) => s.start, 'start', equals(arcStart))
              .having((s) => s.end, 'end', equals(arcEnd))
              .having((s) => s.center, 'center', equals(center))
              .having((s) => s.clockwise, 'clockwise', isTrue)
              .having((s) => s.feedRate, 'feedRate', equals(feedRate)),
        );
      });

      test('should calculate arc distance correctly', () {
        final segment = Segment.arc(arcStart, arcEnd, center, true, feedRate);
        final arcLength = segment.distance.mm;

        // Half circle with radius 5: pi * 5 = 15.708
        expect(arcLength, closeTo(15.708, 0.1));
      });

      test('should interpolate along arc correctly', () {
        final segment = Segment.arc(arcStart, arcEnd, center, true, feedRate);

        final quarterPoint = segment.interpolate(0.5);
        // At midpoint of semicircle, should be at bottom of arc
        expect(quarterPoint.x, closeTo(5.0, 0.1));
        expect(
          quarterPoint.y,
          closeTo(5.0, 0.1),
        ); // Corrected: Y should be positive for this arc

        expect(segment.interpolate(0.0), equals(arcStart));
        expect(segment.interpolate(1.0), equals(arcEnd));
      });

      test('should handle counter-clockwise arcs', () {
        final segment = Segment.arc(arcStart, arcEnd, center, false, feedRate);

        expect((segment as ArcSegment).clockwise, isFalse);

        final midPoint = segment.interpolate(0.5);
        // Counter-clockwise should go in opposite direction
        expect(midPoint.y, lessThan(0.0));
      });
    });

    group('Common Segment Properties', () {
      test('should calculate direction vector correctly', () {
        final segment = Segment.rapid(startPoint, endPoint);
        final direction = segment.directionVector;

        // Normalized direction vector (10,10,5) / 15 = (0.667, 0.667, 0.333)
        expect(direction.x, closeTo(0.667, 0.01)); // 10/15
        expect(direction.y, closeTo(0.667, 0.01)); // 10/15
        expect(direction.z, closeTo(0.333, 0.01)); // 5/15
      });

      test('should handle rotary axes correctly', () {
        final startWithRotary = Point.xyzabc(0.0, 0.0, 0.0, 0.0, null, 45.0);
        final endWithRotary = Point.xyzabc(10.0, 0.0, 0.0, 90.0, null, -45.0);
        final segment = Segment.rapid(startWithRotary, endWithRotary);

        expect(segment.isLinearOnly, isFalse);

        final midPoint = segment.interpolate(0.5);
        expect(midPoint.a, closeTo(45.0, 0.001)); // Interpolated A axis
        expect(midPoint.b, isNull); // Null remains null
        expect(midPoint.c, closeTo(0.0, 0.001)); // Interpolated C axis
      });

      test('should identify linear-only segments', () {
        final segment = Segment.rapid(startPoint, endPoint);
        expect(segment.isLinearOnly, isTrue);

        final withRotary = Point.xyzabc(0.0, 0.0, 0.0, 45.0, null, null);
        final segmentWithRotary = Segment.rapid(startPoint, withRotary);
        expect(segmentWithRotary.isLinearOnly, isFalse);
      });
    });

    group('Edge Cases', () {
      test('should handle negative coordinates', () {
        final negativeStart = Point.xyz(-5.0, -10.0, -2.0);
        final negativeEnd = Point.xyz(-15.0, -5.0, -8.0);
        final segment = Segment.rapid(negativeStart, negativeEnd);

        expect(segment.hasMovement, isTrue);
        expect(segment.distance.mm, closeTo(12.69, 0.1));
      });

      test('should handle very small movements', () {
        final microStart = Point.xyz(0.0, 0.0, 0.0);
        final microEnd = Point.xyz(0.001, 0.001, 0.001);
        final segment = Segment.rapid(microStart, microEnd);

        expect(segment.hasMovement, isTrue);
        expect(segment.distance.mm, closeTo(0.00173, 0.0001));
      });

      test('should handle interpolation edge cases', () {
        final segment = Segment.rapid(startPoint, endPoint);

        // Test negative t
        final beforeStart = segment.interpolate(-0.5);
        expect(beforeStart, equals(startPoint));

        // Test t > 1
        final beyondEnd = segment.interpolate(1.5);
        expect(beyondEnd, equals(endPoint));
      });
    });
  });
}
