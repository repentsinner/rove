import 'dart:math' as math;

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

void main() {
  late EnvelopeViolationChecker checker;

  /// Envelope: X[-300, 0], Y[-200, 0], Z[-50, 0] (typical grblHAL homed machine)
  late WorkEnvelope envelope;

  /// Zero WCO: work coordinates == machine coordinates
  late Point zeroWco;

  setUp(() {
    checker = EnvelopeViolationChecker();
    envelope = WorkEnvelope(
      bounds: BoundingBox(
        minBounds: vm.Vector3(-300, -200, -50),
        maxBounds: vm.Vector3(0, 0, 0),
      ),
    );
    zeroWco = Point.xyz(0, 0, 0);
  });

  GCodePath buildPath(List<GCodeParserCommand> commands) {
    var minBounds = vm.Vector3.zero();
    var maxBounds = vm.Vector3.zero();
    for (final cmd in commands) {
      minBounds = vm.Vector3(
        math.min(minBounds.x, cmd.position.x),
        math.min(minBounds.y, cmd.position.y),
        math.min(minBounds.z, cmd.position.z),
      );
      maxBounds = vm.Vector3(
        math.max(maxBounds.x, cmd.position.x),
        math.max(maxBounds.y, cmd.position.y),
        math.max(maxBounds.z, cmd.position.z),
      );
    }
    return GCodePath.fromBounds(
      motionCommands: commands,
      minBounds: minBounds,
      maxBounds: maxBounds,
      totalOperations: commands.length,
    );
  }

  group('EnvelopeViolationChecker', () {
    test('linear move within envelope produces no violations', () {
      final path = buildPath([
        GCodeParserCommand(
          type: .rapidMove,
          position: vm.Vector3(-100, -50, -10),
          lineNumber: 1,
        ),
        GCodeParserCommand(
          type: .linearMove,
          position: vm.Vector3(-150, -100, -20),
          lineNumber: 2,
        ),
      ]);

      final report = checker.check(
        path: path,
        envelope: envelope,
        wco: zeroWco,
      );

      expect(report.hasViolations, isFalse);
      expect(report.violationCount, equals(0));
    });

    test(
      'linear move exceeding X max produces violation with correct axis and overage',
      () {
        // X=10 exceeds maxBounds.x=0 by 10
        final path = buildPath([
          GCodeParserCommand(
            type: .linearMove,
            position: vm.Vector3(10, -50, -10),
            lineNumber: 1,
          ),
        ]);

        final report = checker.check(
          path: path,
          envelope: envelope,
          wco: zeroWco,
        );

        expect(report.hasViolations, isTrue);
        expect(report.violationCount, equals(1));

        final violation = report.violations.first;
        expect(violation.segmentIndex, equals(0));
        expect(violation.violatedAxes, contains(Axis.x));
        expect(violation.overageAmounts[Axis.x], closeTo(10.0, 0.001));
      },
    );

    test(
      'multiple moves with only one violating produces exactly one violation',
      () {
        final path = buildPath([
          GCodeParserCommand(
            type: .rapidMove,
            position: vm.Vector3(-100, -50, -10),
            lineNumber: 1,
          ),
          // This one violates Y (goes positive past 0)
          GCodeParserCommand(
            type: .linearMove,
            position: vm.Vector3(-100, 5, -10),
            lineNumber: 2,
          ),
          GCodeParserCommand(
            type: .linearMove,
            position: vm.Vector3(-50, -30, -5),
            lineNumber: 3,
          ),
        ]);

        final report = checker.check(
          path: path,
          envelope: envelope,
          wco: zeroWco,
        );

        expect(report.hasViolations, isTrue);
        expect(report.violationCount, equals(1));

        final violation = report.violations.first;
        expect(violation.segmentIndex, equals(1));
        expect(violation.violatedAxes, contains(Axis.y));
        expect(violation.overageAmounts[Axis.y], closeTo(5.0, 0.001));
      },
    );

    test('arc move exceeding envelope produces violation', () {
      // Use a small envelope: X[-20, -2], Y[-200, 0], Z[-50, 0]
      final smallEnvelope = WorkEnvelope(
        bounds: BoundingBox(
          minBounds: vm.Vector3(-20, -200, -50),
          maxBounds: vm.Vector3(-2, 0, 0),
        ),
      );

      // Arc from (-5,-100,-10) to (-15,-100,-10) with center I=-5 J=0
      // Center = start + I,J = (-5 + -5, -100 + 0) = (-10, -100)
      // Radius = 5. Arc sweeps through the circle. Can reach x=-10+5=-5 and x=-10-5=-15.
      // The topmost point of arc (x=-5) is within bounds (max X = -2, -5 < -2).
      // Actually -5 < -2 means -5 is within bounds. Let me reconsider.
      // With maxBounds.x = -2, a point at x=-5 has x < maxBounds.x so it's within bounds.
      // For violation, the arc needs to reach x > -2 or x < -20.

      // Arc center at (-3, -100), radius = 3.
      // Arc reaches x = -3 + 3 = 0, which exceeds maxBounds.x = -2 by 2.
      // Command 0: rapid to (-6, -100, -10) — move to start of arc
      // Command 1: arc from (-6,-100,-10) full circle, center at (-3,-100)
      //   I=3, J=0 → center = (-6+3, -100+0) = (-3, -100). Radius=3.
      //   Full circle reaches x = -3+3 = 0, exceeds -2 by 2.
      final arcPath = buildPath([
        GCodeParserCommand(
          type: .rapidMove,
          position: vm.Vector3(-6, -100, -10),
          lineNumber: 1,
        ),
        GCodeParserCommand(
          type: .clockwiseArc,
          position: vm.Vector3(-6, -100, -10), // full circle back to start
          center: vm.Vector3(3, 0, 0), // I=3, J=0
          lineNumber: 2,
        ),
      ]);

      final report = checker.check(
        path: arcPath,
        envelope: smallEnvelope,
        wco: zeroWco,
      );

      expect(report.hasViolations, isTrue);
      // The arc command (index 1) should have a violation
      expect(report.violations.any((v) => v.segmentIndex == 1), isTrue);
      final arcViolation = report.violations.firstWhere(
        (v) => v.segmentIndex == 1,
      );
      expect(arcViolation.violatedAxes, contains(Axis.x));
      // Arc reaches 0, envelope max is -2, overage = 0 - (-2) = 2
      expect(arcViolation.overageAmounts[Axis.x], closeTo(2.0, 0.001));
    });

    test(
      'WCO offset applied correctly — move in work coords within envelope after offset',
      () {
        // Envelope: X[-300, 0], Y[-200, 0], Z[-50, 0] (machine coords)
        // WCO = (-100, -50, -10): MPos = WPos + WCO
        // Work coord X=50 → machine coord X = 50 + (-100) = -50, within bounds
        final wco = Point.xyz(-100, -50, -10);

        final path = buildPath([
          GCodeParserCommand(
            type: .linearMove,
            position: vm.Vector3(50, 30, 5), // work coordinates
            lineNumber: 1,
          ),
        ]);

        final report = checker.check(path: path, envelope: envelope, wco: wco);

        // Machine coords: (50-100, 30-50, 5-10) = (-50, -20, -5) — all within bounds
        expect(report.hasViolations, isFalse);
      },
    );

    test('WCO offset causes violation when machine coords exceed envelope', () {
      // WCO = (-100, -50, -10)
      // Work coord X=250 → machine coord X = 250 + (-100) = 150, exceeds maxBounds.x=0
      final wco = Point.xyz(-100, -50, -10);

      final path = buildPath([
        GCodeParserCommand(
          type: .linearMove,
          position: vm.Vector3(250, 30, 5), // work coordinates
          lineNumber: 1,
        ),
      ]);

      final report = checker.check(path: path, envelope: envelope, wco: wco);

      // Machine coords: (250-100, 30-50, 5-10) = (150, -20, -5)
      // X=150 exceeds maxBounds.x=0 by 150
      expect(report.hasViolations, isTrue);
      expect(report.violations.first.violatedAxes, contains(Axis.x));
      expect(
        report.violations.first.overageAmounts[Axis.x],
        closeTo(150.0, 0.001),
      );
    });

    test('violation on multiple axes reported correctly', () {
      // X=10 exceeds max 0 by 10, Y=5 exceeds max 0 by 5
      final path = buildPath([
        GCodeParserCommand(
          type: .linearMove,
          position: vm.Vector3(10, 5, -10),
          lineNumber: 1,
        ),
      ]);

      final report = checker.check(
        path: path,
        envelope: envelope,
        wco: zeroWco,
      );

      expect(report.hasViolations, isTrue);
      final violation = report.violations.first;
      expect(violation.violatedAxes, containsAll([Axis.x, Axis.y]));
      expect(violation.overageAmounts[Axis.x], closeTo(10.0, 0.001));
      expect(violation.overageAmounts[Axis.y], closeTo(5.0, 0.001));
    });

    test('violation below minimum bounds reports correct overage', () {
      // X=-350 exceeds minBounds.x=-300 by 50 (below)
      final path = buildPath([
        GCodeParserCommand(
          type: .linearMove,
          position: vm.Vector3(-350, -50, -10),
          lineNumber: 1,
        ),
      ]);

      final report = checker.check(
        path: path,
        envelope: envelope,
        wco: zeroWco,
      );

      expect(report.hasViolations, isTrue);
      final violation = report.violations.first;
      expect(violation.violatedAxes, contains(Axis.x));
      expect(violation.overageAmounts[Axis.x], closeTo(50.0, 0.001));
    });

    test('violation includes direction, actual coordinate, and boundary', () {
      // X=10 exceeds maxBounds.x=0 �� above max
      final path = buildPath([
        GCodeParserCommand(
          type: .linearMove,
          position: vm.Vector3(10, -50, -10),
          lineNumber: 1,
        ),
      ]);

      final report = checker.check(
        path: path,
        envelope: envelope,
        wco: zeroWco,
      );

      expect(report.hasViolations, isTrue);
      final violation = report.violations.first;
      expect(violation.overageDirections[Axis.x], BoundDirection.aboveMax);
      expect(violation.actualCoordinates[Axis.x], closeTo(10.0, 0.001));
      expect(violation.boundaryValues[Axis.x], closeTo(0.0, 0.001));
    });

    test('below-min violation includes correct direction', () {
      // X=-350 exceeds minBounds.x=-300 — below min
      final path = buildPath([
        GCodeParserCommand(
          type: .linearMove,
          position: vm.Vector3(-350, -50, -10),
          lineNumber: 1,
        ),
      ]);

      final report = checker.check(
        path: path,
        envelope: envelope,
        wco: zeroWco,
      );

      expect(report.hasViolations, isTrue);
      final violation = report.violations.first;
      expect(violation.overageDirections[Axis.x], BoundDirection.belowMin);
      expect(violation.actualCoordinates[Axis.x], closeTo(-350.0, 0.001));
      expect(violation.boundaryValues[Axis.x], closeTo(-300.0, 0.001));
      expect(violation.overageAmounts[Axis.x], closeTo(50.0, 0.001));
    });

    test('multi-axis violation reports direction per axis', () {
      // X=10 above max(0), Z=-60 below min(-50)
      final path = buildPath([
        GCodeParserCommand(
          type: .linearMove,
          position: vm.Vector3(10, -50, -60),
          lineNumber: 1,
        ),
      ]);

      final report = checker.check(
        path: path,
        envelope: envelope,
        wco: zeroWco,
      );

      expect(report.hasViolations, isTrue);
      final violation = report.violations.first;
      expect(violation.overageDirections[Axis.x], BoundDirection.aboveMax);
      expect(violation.overageDirections[Axis.z], BoundDirection.belowMin);
      expect(violation.actualCoordinates[Axis.z], closeTo(-60.0, 0.001));
      expect(violation.boundaryValues[Axis.z], closeTo(-50.0, 0.001));
    });

    test('empty path produces no violations', () {
      final path = GCodePath.fromBounds(
        motionCommands: <GCodeParserCommand>[],
        minBounds: vm.Vector3.zero(),
        maxBounds: vm.Vector3.zero(),
        totalOperations: 0,
      );

      final report = checker.check(
        path: path,
        envelope: envelope,
        wco: zeroWco,
      );

      expect(report.hasViolations, isFalse);
    });

    test('overage is measured from the limit, not from machine zero', () {
      // X past a max of 200 by 7, Y past a min of 20 by 3.
      final offsetEnvelope = WorkEnvelope(
        bounds: BoundingBox(
          minBounds: vm.Vector3(100, 20, -50),
          maxBounds: vm.Vector3(200, 90, 0),
        ),
      );
      final report = checker.check(
        path: buildPath([
          GCodeParserCommand(
            type: .linearMove,
            position: vm.Vector3(207, 17, -10),
            lineNumber: 1,
          ),
        ]),
        envelope: offsetEnvelope,
        wco: zeroWco,
      );

      expect(report.violations.single.overageAmounts, {Axis.x: 7, Axis.y: 3});
    });

    test('reports are equal only when they find the same overage', () {
      EnvelopeViolationReport reportFor(double x) => checker.check(
        path: buildPath([
          GCodeParserCommand(
            type: .linearMove,
            position: vm.Vector3(x, -50, -10),
            lineNumber: 1,
          ),
        ]),
        envelope: envelope,
        wco: zeroWco,
      );

      expect(reportFor(10), reportFor(10));
      expect(reportFor(10), isNot(reportFor(20)));
    });
  });

  /// Arcs of radius 10 about X30 Y70. The compass names a point of the
  /// circle: north is Y max, east is X max. The diagonal points are 8 and 6
  /// from the centre, so they lie on the circle exactly.
  group('an arc', () {
    final centre = vm.Vector3(30, 70, 0);
    final east = vm.Vector3(40, 70, 0);
    final north = vm.Vector3(30, 80, 0);
    final west = vm.Vector3(20, 70, 0);
    final south = vm.Vector3(30, 60, 0);
    final northEast = vm.Vector3(38, 76, 0);
    final northWest = vm.Vector3(22, 76, 0);
    final southWest = vm.Vector3(22, 64, 0);
    final southEast = vm.Vector3(38, 64, 0);

    GCodePath arcPath(
      GCodeParserCommandType direction,
      vm.Vector3 start,
      vm.Vector3 end,
    ) => buildPath([
      GCodeParserCommand(type: .rapidMove, position: start, lineNumber: 1),
      GCodeParserCommand(
        type: direction,
        position: end,
        center: vm.Vector3(centre.x - start.x, centre.y - start.y, 0),
        lineNumber: 2,
      ),
    ]);

    /// The violation of the arc from [start] to [end] in an envelope with
    /// these limits, or null when the arc stays inside.
    SegmentViolation? arcViolation(
      GCodeParserCommandType direction,
      vm.Vector3 start,
      vm.Vector3 end, {
      required vm.Vector3 min,
      required vm.Vector3 max,
      Point? wco,
    }) => checker
        .check(
          path: arcPath(direction, start, end),
          envelope: WorkEnvelope(
            bounds: BoundingBox(minBounds: min, maxBounds: max),
          ),
          wco: wco ?? zeroWco,
        )
        .violations
        .where((v) => v.lineNumber == 2)
        .firstOrNull;

    /// The machine coordinates the arc reaches at each side. A limit the
    /// whole arc lies past makes the check report the arc's far extent.
    ({double left, double right, double bottom, double top}) reachOf(
      GCodeParserCommandType direction,
      vm.Vector3 start,
      vm.Vector3 end,
    ) {
      final pastMax = arcViolation(
        direction,
        start,
        end,
        min: vm.Vector3.all(-1000),
        max: vm.Vector3(0, 0, 1000),
      )!;
      final pastMin = arcViolation(
        direction,
        start,
        end,
        min: vm.Vector3(500, 500, -1000),
        max: vm.Vector3.all(1000),
      )!;
      return (
        left: pastMin.actualCoordinates[Axis.x]!,
        right: pastMax.actualCoordinates[Axis.x]!,
        bottom: pastMin.actualCoordinates[Axis.y]!,
        top: pastMax.actualCoordinates[Axis.y]!,
      );
    }

    void expectReach(
      GCodeParserCommandType direction,
      vm.Vector3 start,
      vm.Vector3 end, {
      required double left,
      required double right,
      required double bottom,
      required double top,
    }) {
      final reach = reachOf(direction, start, end);
      expect(reach.left, closeTo(left, 1e-6), reason: 'X min');
      expect(reach.right, closeTo(right, 1e-6), reason: 'X max');
      expect(reach.bottom, closeTo(bottom, 1e-6), reason: 'Y min');
      expect(reach.top, closeTo(top, 1e-6), reason: 'Y max');
    }

    group('is checked over the side it sweeps:', () {
      final arcs =
          <
            (
              String,
              vm.Vector3 from,
              vm.Vector3 to,
              // The reach travelling counterclockwise from the first point
              // to the second, or clockwise from the second to the first.
              ({double left, double right, double bottom, double top}),
            )
          >[
            (
              'north',
              northEast,
              northWest,
              (left: 22, right: 38, bottom: 76, top: 80),
            ),
            (
              'west',
              northWest,
              southWest,
              (left: 20, right: 22, bottom: 64, top: 76),
            ),
            (
              'south',
              southWest,
              southEast,
              (left: 22, right: 38, bottom: 60, top: 64),
            ),
            (
              'east',
              southEast,
              northEast,
              (left: 38, right: 40, bottom: 64, top: 76),
            ),
            (
              'all but north',
              northWest,
              northEast,
              (left: 20, right: 40, bottom: 60, top: 76),
            ),
            (
              'all but east',
              northEast,
              southEast,
              (left: 20, right: 38, bottom: 60, top: 80),
            ),
            (
              'no side, within one quadrant',
              northEast,
              vm.Vector3(36, 78, 0),
              (left: 36, right: 38, bottom: 76, top: 78),
            ),
            (
              'every side, back into the quadrant it left',
              vm.Vector3(36, 78, 0),
              northEast,
              (left: 20, right: 40, bottom: 60, top: 80),
            ),
            (
              'a quarter from side to side',
              east,
              north,
              (left: 30, right: 40, bottom: 70, top: 80),
            ),
          ];

      for (final (name, from, to, reach) in arcs) {
        test('$name, counterclockwise', () {
          expectReach(
            .counterClockwiseArc,
            from,
            to,
            left: reach.left,
            right: reach.right,
            bottom: reach.bottom,
            top: reach.top,
          );
        });

        test('$name, clockwise', () {
          expectReach(
            .clockwiseArc,
            to,
            from,
            left: reach.left,
            right: reach.right,
            bottom: reach.bottom,
            top: reach.top,
          );
        });
      }
    });

    for (final direction in <GCodeParserCommandType>[
      .clockwiseArc,
      .counterClockwiseArc,
    ]) {
      group('(${direction.name})', () {
        test('that ends where it starts is a full circle', () {
          for (final point in [east, north, west, south, northEast]) {
            expectReach(
              direction,
              point,
              point,
              left: 20,
              right: 40,
              bottom: 60,
              top: 80,
            );
          }
        });

        test('that ends on the ray it starts on is a full circle', () {
          // A controller accepts an end rounded off the circle, and turns
          // all the way round to an end at the start's own angle.
          for (final (start, end) in [
            (east, vm.Vector3(39.996, 70, 0)),
            (north, vm.Vector3(30, 79.996, 0)),
            (northEast, vm.Vector3(37.9968, 75.9976, 0)),
            (southWest, vm.Vector3(22.0032, 64.0024, 0)),
          ]) {
            expectReach(
              direction,
              start,
              end,
              left: 20,
              right: 40,
              bottom: 60,
              top: 80,
            );
          }
        });

        test('that ends short of its radius on a side reaches the radius', () {
          // The controller cuts at the start's radius up to the end, so an
          // end rounded 0.004 mm inside the circle does not shorten it.
          final start = direction == .counterClockwiseArc
              ? northEast
              : northWest;
          final end = vm.Vector3(30, 79.996, 0);
          expect(reachOf(direction, start, end).top, closeTo(80, 1e-6));
        });

        test('that reaches a limit passes, within rounding', () {
          // The circle spans X20 to X40 and Y60 to Y80. The residue is a
          // position the arithmetic puts past the limit, not a move past it.
          for (final residue in [0.0, 5e-10]) {
            expect(
              arcViolation(
                direction,
                east,
                east,
                min: vm.Vector3(20 + residue, 60 + residue, -1),
                max: vm.Vector3(40 - residue, 80 - residue, 1),
              ),
              isNull,
            );
          }
        });

        test('past both limits of an axis reports the farther side', () {
          // The circle spans X20 to X40 and Y60 to Y80.
          final violation = arcViolation(
            direction,
            east,
            east,
            min: vm.Vector3(23, 61, -1),
            max: vm.Vector3(38, 75, 1),
          )!;

          expect(violation.violatedAxes, {Axis.x, Axis.y});
          expect(violation.overageAmounts, {Axis.x: 3, Axis.y: 5});
          expect(violation.overageDirections, {
            Axis.x: BoundDirection.belowMin,
            Axis.y: BoundDirection.aboveMax,
          });
          expect(violation.actualCoordinates, {Axis.x: 20, Axis.y: 80});
          expect(violation.boundaryValues, {Axis.x: 23, Axis.y: 75});
        });

        test('is moved to machine coordinates by the work offset', () {
          // The circle spans machine X-80 to X-60 and Y-140 to Y-120.
          final violation = arcViolation(
            direction,
            east,
            east,
            min: vm.Vector3(-78, -300, -50),
            max: vm.Vector3(0, -124, 0),
            wco: Point.xyz(-100, -200, -10),
          )!;

          expect(violation.overageAmounts, {Axis.x: 2, Axis.y: 4});
          expect(violation.actualCoordinates, {Axis.x: -80, Axis.y: -120});
        });

        test('that climbs or plunges past a Z limit is refused', () {
          final low = vm.Vector3(40, 70, -12);
          final high = vm.Vector3(40, 70, 3);
          for (final (start, end) in [(low, high), (high, low)]) {
            final pastTop = arcViolation(
              direction,
              start,
              end,
              min: vm.Vector3(0, 0, -50),
              max: vm.Vector3(100, 100, 1),
            )!;
            expect(pastTop.overageAmounts, {Axis.z: 2});
            expect(pastTop.overageDirections[Axis.z], BoundDirection.aboveMax);

            final pastBottom = arcViolation(
              direction,
              start,
              end,
              min: vm.Vector3(0, 0, -8),
              max: vm.Vector3(100, 100, 5),
            )!;
            expect(pastBottom.overageAmounts, {Axis.z: 4});
            expect(
              pastBottom.overageDirections[Axis.z],
              BoundDirection.belowMin,
            );
          }
        });
      });
    }
  });
}
