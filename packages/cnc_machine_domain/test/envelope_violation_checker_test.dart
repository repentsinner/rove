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
  });
}
