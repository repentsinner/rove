import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('Route', () {
    final startPoint = Point.xyz(0.0, 0.0, 0.0);
    final endPoint = Point.xyz(10.0, 10.0, 5.0);
    final feedRate = FeedRate.mmPerMin(1000.0);

    group('Factory Constructors', () {
      test('should create basic route with default clearance', () {
        final route = ClearanceRoute.between(startPoint, endPoint);

        expect(route.start, equals(startPoint));
        expect(route.end, equals(endPoint));
        expect(route.clearanceHeight, equals(0.0));
        expect(route.feedRate, isNull);
        expect(route.segments, isNotEmpty);
      });

      test('should create route with feed rate', () {
        final route = ClearanceRoute.withFeedRate(
          startPoint,
          endPoint,
          feedRate,
        );

        expect(route.start, equals(startPoint));
        expect(route.end, equals(endPoint));
        expect(route.clearanceHeight, equals(0.0));
        expect(route.feedRate, equals(feedRate));
      });

      test('should create route with clearance height', () {
        const clearanceHeight = 15.0;
        final route = ClearanceRoute.withClearance(
          startPoint,
          endPoint,
          clearanceHeight,
        );

        expect(route.clearanceHeight, equals(15.0));
        expect(route.feedRate, isNull);
      });

      test('should create route with clearance height and feed rate', () {
        const clearanceHeight = 20.0;
        final route = ClearanceRoute.withClearanceAndFeedRate(
          startPoint,
          endPoint,
          clearanceHeight,
          feedRate,
        );

        expect(route.clearanceHeight, equals(20.0));
        expect(route.feedRate, equals(feedRate));
      });
    });

    group('Segment Generation', () {
      test('should generate correct segments for basic route', () {
        final route = ClearanceRoute.between(startPoint, endPoint);

        // Fixed-slot model: always 3 structural slots (lift, traverse, descend)
        // With clearance 0 and start.z == 0, lift is zero-length
        expect(route.segments, hasLength(3));
        // Traverse (lateral move)
        expect(
          route.traverse,
          isA<RapidSegment>().having(
            (s) => s.start,
            'start',
            equals(startPoint),
          ),
        );
        // Descend
        expect(
          route.descend,
          isA<LinearSegment>().having((s) => s.end, 'end', equals(endPoint)),
        );
      });

      test('should generate clearance segments when clearance height > 0', () {
        const clearanceHeight = 10.0;
        final route = ClearanceRoute.withClearanceAndFeedRate(
          startPoint,
          endPoint,
          clearanceHeight,
          feedRate,
        );

        expect(route.segments, hasLength(3));

        // First segment: rapid up to clearance
        expect(
          route.segments[0],
          isA<RapidSegment>()
              .having((s) => s.start, 'start', equals(startPoint))
              .having((s) => s.end.z, 'end.z', equals(clearanceHeight)),
        );

        // Second segment: rapid lateral at clearance
        expect(
          route.segments[1],
          isA<RapidSegment>()
              .having((s) => s.start.z, 'start.z', equals(clearanceHeight))
              .having((s) => s.end.z, 'end.z', equals(clearanceHeight))
              .having((s) => s.end.x, 'end.x', equals(endPoint.x))
              .having((s) => s.end.y, 'end.y', equals(endPoint.y)),
        );

        // Third segment: linear down to target
        expect(
          route.segments[2],
          isA<LinearSegment>()
              .having((s) => s.end, 'end', equals(endPoint))
              .having((s) => s.feedRate, 'feedRate', equals(feedRate)),
        );
      });

      test('should have zero-length segments for no-movement cases', () {
        // Same point at clearance height (Z=0.0 == default clearanceHeight)
        final samePoint = Point.xyz(5.0, 5.0, 0.0);
        final route = ClearanceRoute.between(samePoint, samePoint);

        // Fixed-slot model: all 3 structural slots exist but are zero-length
        expect(route.segments, hasLength(3));
        expect(route.segments.every((s) => !s.hasMovement), isTrue);
      });
    });

    group('Distance Calculation', () {
      test('should aggregate segment distances correctly', () {
        const clearanceHeight = 10.0;
        final route = ClearanceRoute.withClearance(
          startPoint,
          endPoint,
          clearanceHeight,
        );

        // Manual calculation:
        // 1. Lift: (0,0,0) → (0,0,10) = 10.0
        // 2. Lateral: (0,0,10) → (10,10,10) = √(100+100) = 14.14
        // 3. Descent: (10,10,10) → (10,10,5) = 5.0
        // Total ≈ 29.14

        expect(route.distance.mm, closeTo(29.14, 0.1));
      });

      test('should handle zero distance correctly', () {
        final samePoint = Point.xyz(
          5.0,
          5.0,
          0.0,
        ); // Use Z=0 to match clearance
        final route = ClearanceRoute.between(samePoint, samePoint);

        // With same start/end at clearance height, no movement should occur
        expect(route.distance.isZero, isTrue);
        expect(route.hasMovement, isFalse);
      });
    });

    group('Time Estimation', () {
      test('should aggregate segment travel times correctly', () {
        const clearanceHeight = 10.0;
        final route = ClearanceRoute.withClearanceAndFeedRate(
          startPoint,
          endPoint,
          clearanceHeight,
          feedRate,
        );

        final travelTime = route.estimatedTravelTime;
        expect(travelTime, isNotNull);
        expect(travelTime!.inMilliseconds, greaterThan(0));

        // Should be sum of all segment times
        final manualTotal = route.segments.fold<Duration>(
          Duration.zero,
          (sum, segment) =>
              sum + (segment.estimatedTravelTime ?? Duration.zero),
        );
        expect(travelTime, equals(manualTotal));
      });

      test('should handle routes with no segments', () {
        final samePoint = Point.xyz(
          5.0,
          5.0,
          0.0,
        ); // Use Z=0 to match clearance
        final route = ClearanceRoute.between(samePoint, samePoint);

        final travelTime = route.estimatedTravelTime;
        expect(travelTime, equals(Duration.zero));
      });
    });

    group('Interpolation', () {
      test('should interpolate across multiple segments correctly', () {
        const clearanceHeight = 10.0;
        final route = ClearanceRoute.withClearance(
          startPoint,
          endPoint,
          clearanceHeight,
        );

        // Test key points
        expect(route.interpolate(0.0), equals(startPoint));
        expect(route.interpolate(1.0), equals(endPoint));

        // Test intermediate point
        final midPoint = route.interpolate(0.5);
        expect(midPoint.x, greaterThan(startPoint.x));
        expect(midPoint.y, greaterThan(startPoint.y));
      });

      test('should handle edge cases in interpolation', () {
        final route = ClearanceRoute.between(startPoint, endPoint);

        // Test negative t
        final beforeStart = route.interpolate(-0.5);
        expect(beforeStart, equals(startPoint));

        // Test t > 1
        final beyondEnd = route.interpolate(1.5);
        expect(beyondEnd, equals(endPoint));
      });

      test('should handle empty route interpolation', () {
        final samePoint = Point.xyz(
          5.0,
          5.0,
          0.0,
        ); // Use Z=0 to match clearance
        final route = ClearanceRoute.between(samePoint, samePoint);

        // Interpolation returns start point for same start/end
        expect(route.interpolate(0.5), equals(route.start));
      });
    });

    group('Clearance Points', () {
      test('should calculate clearance points correctly', () {
        const clearanceHeight = 15.0;
        final route = ClearanceRoute.withClearance(
          startPoint,
          endPoint,
          clearanceHeight,
        );

        final clearanceStart = route.clearanceStart;
        expect(clearanceStart.x, equals(startPoint.x));
        expect(clearanceStart.y, equals(startPoint.y));
        expect(clearanceStart.z, equals(clearanceHeight));

        final clearanceEnd = route.clearanceEnd;
        expect(clearanceEnd.x, equals(endPoint.x));
        expect(clearanceEnd.y, equals(endPoint.y));
        expect(clearanceEnd.z, equals(clearanceHeight));
      });
    });

    group('Route Properties', () {
      test('should identify linear-only routes', () {
        final route = ClearanceRoute.between(startPoint, endPoint);
        expect(route.isLinearOnly, isTrue);

        final withRotary = Point.xyzabc(10.0, 10.0, 5.0, 45.0, null, null);
        final routeWithRotary = ClearanceRoute.between(startPoint, withRotary);
        expect(routeWithRotary.isLinearOnly, isFalse);
      });

      test('should calculate direction vector correctly', () {
        final route = ClearanceRoute.between(startPoint, endPoint);
        final direction = route.directionVector;

        // Should match the overall direction from start to end (10,10,5) / 15 = (0.667, 0.667, 0.333)
        expect(direction.x, closeTo(0.667, 0.01));
        expect(direction.y, closeTo(0.667, 0.01));
        expect(direction.z, closeTo(0.333, 0.01));
      });

      test('should create route with updated feed rate', () {
        final route = ClearanceRoute.between(startPoint, endPoint);
        final newFeedRate = FeedRate.mmPerMin(2000.0);

        final updatedRoute = route.withUpdatedFeedRate(newFeedRate);
        expect(updatedRoute.feedRate, equals(newFeedRate));
        expect(updatedRoute.start, equals(route.start));
        expect(updatedRoute.end, equals(route.end));
      });

      test('should create reversed route', () {
        final route = ClearanceRoute.withFeedRate(
          startPoint,
          endPoint,
          feedRate,
        );
        final reversedRoute = route.reversed;

        expect(reversedRoute.start, equals(endPoint));
        expect(reversedRoute.end, equals(startPoint));
        expect(reversedRoute.feedRate, equals(feedRate));
        expect(reversedRoute.clearanceHeight, equals(route.clearanceHeight));
      });
    });

    group('Edge Cases', () {
      test('should handle routes with rotary axes', () {
        final startWithRotary = Point.xyzabc(0.0, 0.0, 0.0, 0.0, 45.0, null);
        final endWithRotary = Point.xyzabc(10.0, 10.0, 5.0, 90.0, -45.0, null);

        final route = ClearanceRoute.between(startWithRotary, endWithRotary);
        expect(route.isLinearOnly, isFalse);

        // Clearance points should preserve rotary positions
        final clearanceStart = route.clearanceStart;
        expect(clearanceStart.a, equals(0.0));
        expect(clearanceStart.b, equals(45.0));
        expect(clearanceStart.c, isNull);
      });

      test('should handle very small movements', () {
        final microEnd = Point.xyz(0.001, 0.001, 0.001);
        final route = ClearanceRoute.between(startPoint, microEnd);

        expect(route.hasMovement, isTrue);
        expect(route.distance.mm, greaterThan(0.0));
        expect(route.segments, isNotEmpty);
      });

      test('should handle negative coordinates', () {
        final negativeStart = Point.xyz(-10.0, -10.0, -5.0);
        final negativeEnd = Point.xyz(-5.0, -5.0, -2.0);

        final route = ClearanceRoute.between(negativeStart, negativeEnd);
        expect(route.hasMovement, isTrue);
        expect(route.segments, isNotEmpty);

        // Clearance points should work with negative coordinates
        final clearanceStart = route.clearanceStart;
        expect(clearanceStart.x, equals(negativeStart.x));
        expect(clearanceStart.y, equals(negativeStart.y));
      });
    });
  });
}
