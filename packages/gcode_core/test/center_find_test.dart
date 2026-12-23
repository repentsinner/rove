import 'dart:math' as math;

import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('CenterFindTarget', () {
    test('bore, boss, and web values exist', () {
      expect(CenterFindTarget.values, hasLength(3));
      expect(CenterFindTarget.bore.name, 'bore');
      expect(CenterFindTarget.boss.name, 'boss');
      expect(CenterFindTarget.web.name, 'web');
    });
  });

  group('CenterFind', () {
    const seekRate = 200.0;
    const touchRate = 20.0;
    const retract = 2.0;
    const maxTravel = 25.0;
    const probeDepthZ = -15.0;
    const clearanceZ = -5.0;
    final nominalCenter = Point.xyz(-100.0, -50.0, probeDepthZ);

    CenterFind makeBoreFind({int probeCount = 4}) => CenterFind(
      target: CenterFindTarget.bore,
      nominalCenter: nominalCenter,
      nominalDiameter: 30.0,
      probeCount: probeCount,
      probeDepthZ: probeDepthZ,
      clearanceZ: clearanceZ,
      seekFeedRate: FeedRate.mmPerMin(seekRate),
      touchFeedRate: FeedRate.mmPerMin(touchRate),
      retractDistance: retract,
      maxTravel: maxTravel,
    );

    CenterFind makeBossFind({int probeCount = 4}) => CenterFind(
      target: CenterFindTarget.boss,
      nominalCenter: nominalCenter,
      nominalDiameter: 30.0,
      probeCount: probeCount,
      probeDepthZ: probeDepthZ,
      clearanceZ: clearanceZ,
      seekFeedRate: FeedRate.mmPerMin(seekRate),
      touchFeedRate: FeedRate.mmPerMin(touchRate),
      retractDistance: retract,
      maxTravel: maxTravel,
    );

    CenterFind makeWebFind({required Axis webAxis}) => CenterFind(
      target: CenterFindTarget.web,
      nominalCenter: nominalCenter,
      nominalDiameter: 20.0,
      probeCount: 2,
      probeDepthZ: probeDepthZ,
      clearanceZ: clearanceZ,
      seekFeedRate: FeedRate.mmPerMin(seekRate),
      touchFeedRate: FeedRate.mmPerMin(touchRate),
      retractDistance: retract,
      maxTravel: maxTravel,
      webAxis: Axis.x,
    );

    test('is a MotionPlan', () {
      expect(makeBoreFind(), isA<MotionPlan>());
    });

    /// @spec §spec:probing-tool-length — CenterFind requires minimum 3 probe points for circle fit
    test('rejects probe count below 3 for bore', () {
      expect(
        () => CenterFind(
          target: CenterFindTarget.bore,
          nominalCenter: nominalCenter,
          nominalDiameter: 30.0,
          probeCount: 2,
          probeDepthZ: probeDepthZ,
          clearanceZ: clearanceZ,
          seekFeedRate: FeedRate.mmPerMin(seekRate),
          touchFeedRate: FeedRate.mmPerMin(touchRate),
          retractDistance: retract,
          maxTravel: maxTravel,
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('rejects probe count below 3 for boss', () {
      expect(
        () => CenterFind(
          target: CenterFindTarget.boss,
          nominalCenter: nominalCenter,
          nominalDiameter: 30.0,
          probeCount: 2,
          probeDepthZ: probeDepthZ,
          clearanceZ: clearanceZ,
          seekFeedRate: FeedRate.mmPerMin(seekRate),
          touchFeedRate: FeedRate.mmPerMin(touchRate),
          retractDistance: retract,
          maxTravel: maxTravel,
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    /// @spec §spec:probing-tool-length — CenterFind web mode uses exactly 2 points (opposite sides)
    test('web mode requires exactly 2 probe points', () {
      final web = makeWebFind(webAxis: Axis.x);
      expect(web.probeCount, 2);
    });

    test('rejects web mode with more than 2 probe points', () {
      expect(
        () => CenterFind(
          target: CenterFindTarget.web,
          nominalCenter: nominalCenter,
          nominalDiameter: 20.0,
          probeCount: 4,
          probeDepthZ: probeDepthZ,
          clearanceZ: clearanceZ,
          seekFeedRate: FeedRate.mmPerMin(seekRate),
          touchFeedRate: FeedRate.mmPerMin(touchRate),
          retractDistance: retract,
          maxTravel: maxTravel,
          webAxis: Axis.x,
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('web mode requires webAxis', () {
      expect(
        () => CenterFind(
          target: CenterFindTarget.web,
          nominalCenter: nominalCenter,
          nominalDiameter: 20.0,
          probeCount: 2,
          probeDepthZ: probeDepthZ,
          clearanceZ: clearanceZ,
          seekFeedRate: FeedRate.mmPerMin(seekRate),
          touchFeedRate: FeedRate.mmPerMin(touchRate),
          retractDistance: retract,
          maxTravel: maxTravel,
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('rejects zero or negative diameter', () {
      expect(
        () => CenterFind(
          target: CenterFindTarget.bore,
          nominalCenter: nominalCenter,
          nominalDiameter: 0,
          probeCount: 4,
          probeDepthZ: probeDepthZ,
          clearanceZ: clearanceZ,
          seekFeedRate: FeedRate.mmPerMin(seekRate),
          touchFeedRate: FeedRate.mmPerMin(touchRate),
          retractDistance: retract,
          maxTravel: maxTravel,
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    group('segments', () {
      test('bore generates non-empty segments', () {
        final find = makeBoreFind();
        expect(find.segments, isNotEmpty);
      });

      test('boss generates non-empty segments', () {
        final find = makeBossFind();
        expect(find.segments, isNotEmpty);
      });

      test('web generates non-empty segments', () {
        final find = makeWebFind(webAxis: Axis.x);
        expect(find.segments, isNotEmpty);
      });

      /// @spec §spec:probing-tool-length — Each probe point uses double-tap (3 segments per tap)
      test('bore with 4 points has 3 segments per probe plus positioning', () {
        final find = makeBoreFind();
        // Each probe point: rapid to clearance + descend to depth +
        //   3 DoubleTap segments = 5 segments per point
        // 4 points * 5 = 20 segments
        // Plus a final retract to clearance = 21
        expect(find.segments.length, greaterThanOrEqualTo(20));
      });

      test('all segment start/end points are finite', () {
        final find = makeBoreFind();
        for (final seg in find.segments) {
          expect(seg.start.x.isFinite, isTrue);
          expect(seg.start.y.isFinite, isTrue);
          expect(seg.start.z.isFinite, isTrue);
          expect(seg.end.x.isFinite, isTrue);
          expect(seg.end.y.isFinite, isTrue);
          expect(seg.end.z.isFinite, isTrue);
        }
      });
    });

    group('probe positions', () {
      /// @spec §spec:probing-tool-length — Bore probes inward from radius, equidistant angles
      test('bore probe start points are at nominal radius from center', () {
        final find = makeBoreFind();
        final positions = find.probeStartPositions;
        expect(positions, hasLength(4));

        const radius = 30.0 / 2;
        for (final pos in positions) {
          final dx = pos.x - nominalCenter.x;
          final dy = pos.y - nominalCenter.y;
          final dist = math.sqrt(dx * dx + dy * dy);
          expect(dist, closeTo(radius, 0.001));
        }
      });

      test('bore probe directions point inward (toward center)', () {
        final find = makeBoreFind();
        final positions = find.probeStartPositions;
        final directions = find.probeDirections;

        for (int i = 0; i < positions.length; i++) {
          // Vector from start toward center
          final toCenterX = nominalCenter.x - positions[i].x;
          final toCenterY = nominalCenter.y - positions[i].y;
          // Direction should point roughly toward center
          final dot = toCenterX * directions[i].x + toCenterY * directions[i].y;
          expect(
            dot,
            greaterThan(0),
            reason: 'Bore probe $i should point inward',
          );
        }
      });

      /// @spec §spec:probing-tool-length — Boss probes outward from outside, equidistant angles
      test('boss probe start points are outside nominal radius', () {
        final find = makeBossFind();
        final positions = find.probeStartPositions;
        expect(positions, hasLength(4));

        const radius = 30.0 / 2;
        for (final pos in positions) {
          final dx = pos.x - nominalCenter.x;
          final dy = pos.y - nominalCenter.y;
          final dist = math.sqrt(dx * dx + dy * dy);
          // Start is outside: radius + maxTravel
          expect(dist, greaterThan(radius));
        }
      });

      test('boss probe directions point inward (toward center)', () {
        final find = makeBossFind();
        final positions = find.probeStartPositions;
        final directions = find.probeDirections;

        for (int i = 0; i < positions.length; i++) {
          final toCenterX = nominalCenter.x - positions[i].x;
          final toCenterY = nominalCenter.y - positions[i].y;
          final dot = toCenterX * directions[i].x + toCenterY * directions[i].y;
          expect(
            dot,
            greaterThan(0),
            reason: 'Boss probe $i should point inward',
          );
        }
      });

      /// @spec §spec:probing-tool-length — Probes are evenly distributed around circle
      test('4 probes are 90 degrees apart', () {
        final find = makeBoreFind();
        final positions = find.probeStartPositions;

        final angles = <double>[];
        for (final pos in positions) {
          final dx = pos.x - nominalCenter.x;
          final dy = pos.y - nominalCenter.y;
          angles.add(math.atan2(dy, dx));
        }
        angles.sort();

        for (int i = 1; i < angles.length; i++) {
          final diff = angles[i] - angles[i - 1];
          expect(diff, closeTo(math.pi / 2, 0.001));
        }
      });

      test('web probes are on opposite sides along webAxis', () {
        final find = makeWebFind(webAxis: Axis.x);
        final positions = find.probeStartPositions;
        expect(positions, hasLength(2));

        // One on +X side, one on -X side relative to center
        final dx0 = positions[0].x - nominalCenter.x;
        final dx1 = positions[1].x - nominalCenter.x;
        // They should be on opposite sides
        expect(dx0 * dx1, lessThan(0));
        // Y coordinates should match center
        expect(positions[0].y, closeTo(nominalCenter.y, 0.001));
        expect(positions[1].y, closeTo(nominalCenter.y, 0.001));
      });
    });

    group('toGCode', () {
      test('produces non-empty G-code', () {
        final find = makeBoreFind();
        final gcode = find.toGCode();
        expect(gcode, isNotEmpty);
      });

      test('contains G38.2 probe commands', () {
        final find = makeBoreFind();
        final gcode = find.toGCode();
        final probeCommands = gcode.where((c) => c.contains('G38.2'));
        // Each probe point has 2 G38.2 commands (seek + touch)
        // 4 points * 2 = 8
        expect(probeCommands.length, 8);
      });

      test('contains incremental mode switching for double-tap', () {
        final find = makeBoreFind();
        final gcode = find.toGCode();
        expect(gcode.any((c) => c.contains('G91')), isTrue);
        expect(gcode.any((c) => c.contains('G90')), isTrue);
      });

      test('contains rapid positioning commands', () {
        final find = makeBoreFind();
        final gcode = find.toGCode();
        expect(gcode.any((c) => c.startsWith('G21 G53 G0')), isTrue);
      });
    });

    group('geometric fitting', () {
      /// @spec §spec:probing-tool-length — CenterFind computes center from 3+ contact points
      test('fitCircle returns center and radius from 3 equidistant points', () {
        // Place 3 points on a circle of radius 10 centered at (5, 3)
        const cx = 5.0;
        const cy = 3.0;
        const r = 10.0;
        final points = <Point>[
          Point.xyz(cx + r, cy, 0),
          Point.xyz(
            cx + r * math.cos(2 * math.pi / 3),
            cy + r * math.sin(2 * math.pi / 3),
            0,
          ),
          Point.xyz(
            cx + r * math.cos(4 * math.pi / 3),
            cy + r * math.sin(4 * math.pi / 3),
            0,
          ),
        ];

        final result = CenterFind.fitCircle(points);
        expect(result, isNotNull);
        expect(result!.center.x, closeTo(cx, 0.001));
        expect(result.center.y, closeTo(cy, 0.001));
        expect(result.radius, closeTo(r, 0.001));
      });

      test('fitCircle returns center from 4 points', () {
        const cx = -10.0;
        const cy = 20.0;
        const r = 15.0;
        final points = <Point>[
          for (int i = 0; i < 4; i++)
            Point.xyz(
              cx + r * math.cos(i * math.pi / 2),
              cy + r * math.sin(i * math.pi / 2),
              0,
            ),
        ];

        final result = CenterFind.fitCircle(points);
        expect(result, isNotNull);
        expect(result!.center.x, closeTo(cx, 0.001));
        expect(result.center.y, closeTo(cy, 0.001));
        expect(result.radius, closeTo(r, 0.001));
      });

      test('fitCircle returns null for collinear points', () {
        final points = <Point>[
          Point.xyz(0, 0, 0),
          Point.xyz(1, 1, 0),
          Point.xyz(2, 2, 0),
        ];

        final result = CenterFind.fitCircle(points);
        expect(result, isNull);
      });

      test('fitCircle requires at least 3 points', () {
        expect(CenterFind.fitCircle([Point.xyz(0, 0, 0)]), isNull);
        expect(
          CenterFind.fitCircle([Point.xyz(0, 0, 0), Point.xyz(1, 0, 0)]),
          isNull,
        );
      });

      test('fitMidpoint returns center of two points', () {
        final p1 = Point.xyz(10.0, 20.0, -5.0);
        final p2 = Point.xyz(30.0, 20.0, -5.0);

        final result = CenterFind.fitMidpoint(p1, p2);
        expect(result.x, closeTo(20.0, 0.001));
        expect(result.y, closeTo(20.0, 0.001));
      });
    });

    group('equatable', () {
      test('equal instances are equal', () {
        final a = makeBoreFind();
        final b = makeBoreFind();
        expect(a, equals(b));
      });

      test('different targets are not equal', () {
        final bore = makeBoreFind();
        final boss = makeBossFind();
        expect(bore, isNot(equals(boss)));
      });
    });
  });
}
