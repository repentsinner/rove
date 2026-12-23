import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('MotionPlan base behavior', () {
    // Use ClearanceRoute as a concrete MotionPlan to test base methods
    final start = Point.xyz(0.0, 0.0, 0.0);
    final end = Point.xyz(10.0, 10.0, -5.0);

    /// @spec §spec:motionplan-hierarchy — MotionPlan.distance aggregates segment distances
    test('distance aggregates segment distances', () {
      final route = ClearanceRoute.withClearance(start, end, 10.0);

      // Should be sum of segment distances
      final manualDistance = route.segments.fold<Distance>(
        Distance.zero(),
        (Distance sum, Segment s) => sum + s.distance,
      );
      expect(route.distance.mm, closeTo(manualDistance.mm, 0.001));
      expect(route.distance.mm, greaterThan(0));
    });

    /// @spec §spec:motionplan-hierarchy — MotionPlan.estimatedTravelTime aggregates segment times
    test('estimatedTravelTime aggregates segment times', () {
      final route = ClearanceRoute.withClearanceAndFeedRate(
        start,
        end,
        10.0,
        FeedRate.mmPerMin(1000.0),
      );

      final travelTime = route.estimatedTravelTime;
      expect(travelTime, isNotNull);
      expect(travelTime!.inMilliseconds, greaterThan(0));
    });

    /// @spec §spec:motionplan-hierarchy — MotionPlan.interpolate returns start at t=0, end at t=1
    test('interpolate returns boundary points at t=0 and t=1', () {
      final route = ClearanceRoute.withClearance(start, end, 10.0);

      expect(route.interpolate(0.0), equals(start));
      expect(route.interpolate(1.0), equals(end));
    });

    /// @spec §spec:motionplan-hierarchy — MotionPlan.interpolate clamps out-of-range t values
    test('interpolate clamps out-of-range t values', () {
      final route = ClearanceRoute.withClearance(start, end, 10.0);

      expect(route.interpolate(-1.0), equals(start));
      expect(route.interpolate(2.0), equals(end));
    });

    /// @spec §spec:motionplan-hierarchy — MotionPlan.interpolate returns intermediate points
    test('interpolate returns intermediate points', () {
      final route = ClearanceRoute.withClearance(start, end, 10.0);

      final mid = route.interpolate(0.5);
      // Should be somewhere between start and end
      expect(mid.x, greaterThanOrEqualTo(start.x));
      expect(mid.x, lessThanOrEqualTo(end.x));
    });

    /// @spec §spec:motionplan-hierarchy — MotionPlan.bounds encloses all segment endpoints
    test('bounds encloses all segment endpoints', () {
      final route = ClearanceRoute.withClearance(start, end, 10.0);
      final bbox = route.bounds;

      expect(bbox.isEmpty, isFalse);
      // All segment endpoints should be within or on the bounding box
      for (final segment in route.segments) {
        expect(bbox.minBounds.x, lessThanOrEqualTo(segment.start.x));
        expect(bbox.minBounds.y, lessThanOrEqualTo(segment.start.y));
        expect(bbox.minBounds.z, lessThanOrEqualTo(segment.start.z));
        expect(bbox.maxBounds.x, greaterThanOrEqualTo(segment.end.x));
        expect(bbox.maxBounds.y, greaterThanOrEqualTo(segment.end.y));
        expect(bbox.maxBounds.z, greaterThanOrEqualTo(segment.end.z));
      }
    });

    /// @spec §spec:jogging — Distance carries no range policy; multi-metre path
    /// geometry composes freely.
    test(
      'distance aggregates multi-metre segment lengths without throwing',
      () {
        final farStart = Point.xyz(0.0, 0.0, 0.0);
        final farEnd = Point.xyz(1500.0, 0.0, -50.0);
        final route = ClearanceRoute.withClearance(farStart, farEnd, 10.0);

        // Pre-cap this would have thrown from any segment exceeding 1000 mm.
        final totalMm = route.distance.mm;
        expect(totalMm, greaterThan(1500.0));
      },
    );
  });
}
