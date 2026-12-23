import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('ClearanceRoute', () {
    final startPoint = Point.xyz(0.0, 0.0, 0.0);
    final endPoint = Point.xyz(10.0, 10.0, 5.0);
    final feedRate = FeedRate.mmPerMin(1000.0);

    group('Factory Constructors', () {
      /// @spec §spec:motionplan-hierarchy — ClearanceRoute.between creates basic route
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

        expect(route.feedRate, equals(feedRate));
      });

      test('should create route with clearance height', () {
        final route = ClearanceRoute.withClearance(startPoint, endPoint, 15.0);

        expect(route.clearanceHeight, equals(15.0));
      });
    });

    group('Segment Generation', () {
      /// @spec §spec:motionplan-hierarchy — ClearanceRoute generates lift→lateral→descend segments
      test('should generate 3 segments with clearance height', () {
        final route = ClearanceRoute.withClearanceAndFeedRate(
          startPoint,
          endPoint,
          10.0,
          feedRate,
        );

        // segments getter returns flat list — 3 structural + 0 blends
        // but total fixed slots = 3 + 2*0 = 3
        final moving = route.segments.where((s) => s.hasMovement).toList();
        expect(moving, hasLength(3));
        expect(moving[0], isA<RapidSegment>());
        expect(moving[1], isA<RapidSegment>());
        expect(moving[2], isA<LinearSegment>());
      });
    });

    group('toGCode', () {
      /// @spec §spec:motionplan-hierarchy — ClearanceRoute.toGCode emits G53 commands in MPos
      test('should generate G53 G0/G1 commands', () {
        final route = ClearanceRoute.withClearanceAndFeedRate(
          startPoint,
          endPoint,
          10.0,
          feedRate,
        );

        final gcode = route.toGCode();

        expect(gcode, isNotEmpty);
        // Rapid segments get G53 G0
        expect(
          gcode.where((String cmd) => cmd.startsWith('G21 G53 G0')).length,
          greaterThan(0),
        );
        // Linear segment gets G53 G1
        expect(
          gcode.where((String cmd) => cmd.startsWith('G21 G53 G1')).length,
          greaterThan(0),
        );
      });

      /// @spec §spec:motionplan-hierarchy — ClearanceRoute.toGCode includes feed rate on linear moves
      test('should include feed rate on linear commands', () {
        final route = ClearanceRoute.withClearanceAndFeedRate(
          startPoint,
          endPoint,
          10.0,
          feedRate,
        );

        final gcode = route.toGCode();
        final linearCommands = gcode.where(
          (String cmd) => cmd.startsWith('G21 G53 G1'),
        );

        for (final String cmd in linearCommands) {
          expect(cmd, contains('F'));
        }
      });

      /// @spec §spec:motionplan-hierarchy — ClearanceRoute.toGCode matches segment geometry
      test('gcode endpoint coordinates match segment endpoints', () {
        final route = ClearanceRoute.withClearanceAndFeedRate(
          Point.xyz(-100.0, -200.0, -30.0),
          Point.xyz(-50.0, -150.0, -10.0),
          0.0,
          feedRate,
        );

        final gcode = route.toGCode();
        // The last command should target the end point
        final lastCmd = gcode.last;
        expect(lastCmd, contains('X-50'));
        expect(lastCmd, contains('Y-150'));
        expect(lastCmd, contains('Z-10'));
      });

      test('empty route produces no gcode', () {
        final samePoint = Point.xyz(5.0, 5.0, 0.0);
        final route = ClearanceRoute.between(samePoint, samePoint);

        final gcode = route.toGCode();
        expect(gcode, isEmpty);
      });
    });

    group('MotionPlan interface', () {
      test('is a MotionPlan', () {
        final route = ClearanceRoute.between(startPoint, endPoint);

        expect(route, isA<MotionPlan>());
      });
    });

    group('Traversal plane semantics', () {
      /// @spec §spec:clearance-route-optimization — traversalZ is the absolute Z for XY lateral moves
      test('withClearance uses traversalZ as absolute Z for waypoints', () {
        final start = Point.xyz(-50.0, -100.0, -30.0);
        final end = Point.xyz(-20.0, -80.0, -25.0);
        const traversalZ = 0.0; // Top of envelope

        final route = ClearanceRoute.withClearance(start, end, traversalZ);

        // lift slot
        expect(route.lift.start.z, equals(-30.0));
        expect(route.lift.end.z, equals(0.0));

        // traverse slot
        expect(route.traverse.start.z, equals(0.0));
        expect(route.traverse.end.z, equals(0.0));

        // descend slot
        expect(route.descend.start.z, equals(0.0));
        expect(route.descend.end.z, equals(-25.0));
      });

      /// @spec §spec:clearance-route-optimization — Negative traversalZ (non-zero Z home)
      test('supports negative traversalZ for non-zero home machines', () {
        final start = Point.xyz(-50.0, -100.0, -80.0);
        final end = Point.xyz(-20.0, -80.0, -60.0);
        const traversalZ = -5.0; // Home is below Z=0

        final route = ClearanceRoute.withClearance(start, end, traversalZ);

        // All waypoints at traversalZ
        expect(route.lift.end.z, equals(-5.0));
        expect(route.traverse.start.z, equals(-5.0));
        expect(route.traverse.end.z, equals(-5.0));
      });
    });

    group('Fixed-slot model', () {
      test('basic route has blendSlotCount=0 and empty blend lists', () {
        final route = ClearanceRoute.withClearanceAndFeedRate(
          startPoint,
          endPoint,
          10.0,
          feedRate,
        );

        expect(route.blendSlotCount, equals(0));
        expect(route.liftBlend, isEmpty);
        expect(route.traverseBlend, isEmpty);
      });

      test('basic route has all 5 structural slots populated', () {
        final route = ClearanceRoute.withClearanceAndFeedRate(
          Point.xyz(-50.0, -100.0, -30.0),
          Point.xyz(-20.0, -80.0, -25.0),
          0.0,
          feedRate,
        );

        // All 3 structural slots have movement
        expect(route.lift.hasMovement, isTrue);
        expect(route.traverse.hasMovement, isTrue);
        expect(route.descend.hasMovement, isTrue);
      });

      test('basic route totalSegmentCount = 3', () {
        final route = ClearanceRoute.withClearanceAndFeedRate(
          startPoint,
          endPoint,
          10.0,
          feedRate,
        );

        expect(route.totalSegmentCount, equals(3));
      });

      test('segments getter returns flat list matching fixed slots', () {
        final route = ClearanceRoute.withClearanceAndFeedRate(
          Point.xyz(-50.0, -100.0, -30.0),
          Point.xyz(-20.0, -80.0, -25.0),
          0.0,
          feedRate,
        );

        final flat = route.segments;
        expect(flat.length, equals(route.totalSegmentCount));
        expect(flat[0], same(route.lift));
        expect(flat[1], same(route.traverse));
        expect(flat[2], same(route.descend));
      });

      test('segmentKinds getter returns correct kinds', () {
        final route = ClearanceRoute.withClearanceAndFeedRate(
          startPoint,
          endPoint,
          10.0,
          feedRate,
        );

        final kinds = route.segmentKinds;
        expect(
          kinds,
          equals([
            ClearanceSegmentKind.lift,
            ClearanceSegmentKind.traverse,
            ClearanceSegmentKind.descend,
          ]),
        );
      });

      test('skipped lift: mPos.z ≈ traversalZ produces zero-length lift', () {
        final start = Point.xyz(-50.0, -100.0, 0.0); // Already at traversalZ
        final end = Point.xyz(-20.0, -80.0, -25.0);
        const traversalZ = 0.0;

        final route = ClearanceRoute.withClearance(start, end, traversalZ);

        // lift is zero-length (start.z == traversalZ)
        expect(route.lift.hasMovement, isFalse);
        // traverse and descend still have movement
        expect(route.traverse.hasMovement, isTrue);
        expect(route.descend.hasMovement, isTrue);
      });

      test(
        'skipped traverse: mPos.xy ≈ dest.xy produces zero-length traverse',
        () {
          // Same XY, different Z
          final start = Point.xyz(-50.0, -100.0, -30.0);
          final end = Point.xyz(-50.0, -100.0, -25.0);
          const traversalZ = 0.0;

          final route = ClearanceRoute.withClearance(start, end, traversalZ);

          // traverse is zero-length (same XY)
          expect(route.traverse.hasMovement, isFalse);
          // lift and descend still have movement
          expect(route.lift.hasMovement, isTrue);
          expect(route.descend.hasMovement, isTrue);
        },
      );

      test('all slots zero-length when mPos == dest', () {
        final p = Point.xyz(-50.0, -100.0, 0.0);
        const traversalZ = 0.0;

        final route = ClearanceRoute.withClearance(p, p, traversalZ);

        expect(route.lift.hasMovement, isFalse);
        expect(route.traverse.hasMovement, isFalse);
        expect(route.descend.hasMovement, isFalse);
        expect(route.toGCode(), isEmpty);
      });
    });
  });
}
