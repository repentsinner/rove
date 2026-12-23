import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('SurfaceMap', () {
    final seekFeed = FeedRate.mmPerMin(200.0);
    final touchFeed = FeedRate.mmPerMin(25.0);
    final approachFeed = FeedRate.mmPerMin(100.0);

    SurfaceMap createDefault({
      Point? origin,
      double xLength = 100.0,
      double yLength = 80.0,
      int xCount = 3,
      int yCount = 3,
      double clearanceHeight = 0.0,
      double standoffDistance = 5.0,
      double maxTravel = 30.0,
      double retractDistance = 2.0,
    }) {
      return SurfaceMap(
        origin: origin ?? Point.xyz(-50.0, -100.0, -5.0),
        xLength: xLength,
        yLength: yLength,
        xCount: xCount,
        yCount: yCount,
        clearanceHeight: clearanceHeight,
        standoffDistance: standoffDistance,
        seekFeedRate: seekFeed,
        touchFeedRate: touchFeed,
        approachFeedRate: approachFeed,
        maxTravel: maxTravel,
        retractDistance: retractDistance,
      );
    }

    test('is a MotionPlan', () {
      expect(createDefault(), isA<MotionPlan>());
    });

    /// @spec §spec:probing-tool-length — SurfaceMap probes a grid of points
    test('generates correct number of probe points', () {
      final routine = createDefault();
      expect(routine.probePoints, hasLength(9));
    });

    test('generates correct number of probe points for non-square grid', () {
      final routine = createDefault(xCount: 4, yCount: 2);
      expect(routine.probePoints, hasLength(8));
    });

    /// @spec §spec:probing-tool-length — serpentine travel path
    test('probe points follow serpentine path', () {
      final routine = createDefault(
        origin: Point.xyz(0.0, 0.0, -5.0),
        xLength: 20.0,
        yLength: 10.0,
        yCount: 2,
      );

      final points = routine.probePoints;

      // Row 0 (y=0): left to right (x=0, 10, 20)
      expect(points[0].x, closeTo(0.0, 0.001));
      expect(points[1].x, closeTo(10.0, 0.001));
      expect(points[2].x, closeTo(20.0, 0.001));

      // Row 1 (y=10): right to left (x=20, 10, 0) — serpentine
      expect(points[3].x, closeTo(20.0, 0.001));
      expect(points[4].x, closeTo(10.0, 0.001));
      expect(points[5].x, closeTo(0.0, 0.001));
    });

    test('probe points Y coordinates advance per row', () {
      final routine = createDefault(
        origin: Point.xyz(0.0, 0.0, -5.0),
        xLength: 20.0,
        yLength: 10.0,
        yCount: 2,
      );

      final points = routine.probePoints;

      // Row 0: y=0
      expect(points[0].y, closeTo(0.0, 0.001));
      expect(points[1].y, closeTo(0.0, 0.001));
      expect(points[2].y, closeTo(0.0, 0.001));

      // Row 1: y=10
      expect(points[3].y, closeTo(10.0, 0.001));
      expect(points[4].y, closeTo(10.0, 0.001));
      expect(points[5].y, closeTo(10.0, 0.001));
    });

    test('probe points Z is at the origin Z', () {
      final routine = createDefault(
        origin: Point.xyz(0.0, 0.0, -5.0),
        xCount: 2,
        yCount: 2,
      );

      for (final point in routine.probePoints) {
        expect(point.z, closeTo(-5.0, 0.001));
      }
    });

    test('segments include approach and probe for each grid point', () {
      final routine = createDefault(xCount: 2, yCount: 2);
      // 4 probe points, each with approach + double-tap segments
      expect(routine.segments.length, greaterThan(4));
    });

    /// @spec §spec:probing-tool-length — SurfaceMap does not write offsets
    test('toGCode does not include G10 or G43.1', () {
      final routine = createDefault(xCount: 2, yCount: 2);
      final gcode = routine.toGCode();
      expect(gcode.any((cmd) => cmd.contains('G10')), isFalse);
      expect(gcode.any((cmd) => cmd.contains('G43.1')), isFalse);
    });

    test('toGCode includes probe commands for each point', () {
      final routine = createDefault(xCount: 2, yCount: 2);
      final gcode = routine.toGCode();
      final probeCommands = gcode.where(
        (cmd) => cmd.startsWith('G21 G91 G38.2'),
      );
      // Each point has 2 G38.2 (seek + touch) from double-tap
      expect(probeCommands.length, equals(8));
    });

    test('xCount must be at least 2', () {
      expect(() => createDefault(xCount: 1), throwsA(isA<ArgumentError>()));
    });

    test('yCount must be at least 2', () {
      expect(() => createDefault(yCount: 1), throwsA(isA<ArgumentError>()));
    });

    test('xLength must be positive', () {
      expect(() => createDefault(xLength: 0.0), throwsA(isA<ArgumentError>()));
    });

    test('yLength must be positive', () {
      expect(() => createDefault(yLength: 0.0), throwsA(isA<ArgumentError>()));
    });

    test('standoffDistance must be positive', () {
      expect(
        () => createDefault(standoffDistance: 0.0),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('equatable: same parameters produce equal instances', () {
      final a = createDefault();
      final b = createDefault();
      expect(a, equals(b));
    });

    test('equatable: different grid size produces unequal instances', () {
      final a = createDefault();
      final b = createDefault(xCount: 4, yCount: 4);
      expect(a, isNot(equals(b)));
    });

    test('toString contains routine name', () {
      expect(createDefault().toString(), contains('SurfaceMap'));
    });

    group('grid spacing', () {
      test('single-cell grid (2x2) has correct corner positions', () {
        final routine = createDefault(
          origin: Point.xyz(10.0, 20.0, -5.0),
          xCount: 2,
          yCount: 2,
        );

        final points = routine.probePoints;
        expect(points, hasLength(4));

        // Row 0: left to right
        expect(points[0].x, closeTo(10.0, 0.001));
        expect(points[0].y, closeTo(20.0, 0.001));

        expect(points[1].x, closeTo(110.0, 0.001));
        expect(points[1].y, closeTo(20.0, 0.001));

        // Row 1: right to left (serpentine)
        expect(points[2].x, closeTo(110.0, 0.001));
        expect(points[2].y, closeTo(100.0, 0.001));

        expect(points[3].x, closeTo(10.0, 0.001));
        expect(points[3].y, closeTo(100.0, 0.001));
      });
    });
  });
}
