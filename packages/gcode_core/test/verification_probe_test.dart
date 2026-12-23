import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('VerificationProbe', () {
    final seekFeed = FeedRate.mmPerMin(200.0);
    final touchFeed = FeedRate.mmPerMin(25.0);
    final approachFeed = FeedRate.mmPerMin(100.0);

    VerificationProbe createDefault({
      Point? probeTarget,
      ProbeAxis probeAxis = ProbeAxis.zMinus,
      double expectedValue = 0.0,
      double tolerance = 0.01,
      double clearanceHeight = 0.0,
      double standoffDistance = 5.0,
      double maxTravel = 30.0,
      double retractDistance = 2.0,
    }) {
      return VerificationProbe(
        probeTarget: probeTarget ?? Point.xyz(-50.0, -100.0, -20.0),
        probeAxis: probeAxis,
        expectedValue: expectedValue,
        tolerance: tolerance,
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

    /// @spec §spec:probing-tool-length — VerificationProbe re-probes without offset write
    test('toGCode does not include G10 or G43.1', () {
      final routine = createDefault();
      final gcode = routine.toGCode();
      expect(gcode.any((cmd) => cmd.contains('G10')), isFalse);
      expect(gcode.any((cmd) => cmd.contains('G43.1')), isFalse);
    });

    test('segments include approach and double-tap', () {
      final routine = createDefault();
      expect(routine.segments.length, greaterThanOrEqualTo(2));
    });

    test('approach positions above probe target', () {
      final routine = createDefault();
      expect(routine.approach.standoffPosition.z, closeTo(-20.0 + 5.0, 0.001));
    });

    test('uses specified probe axis for double-tap', () {
      final zProbe = createDefault();
      expect(zProbe.doubleTap.probeAxis, equals(ProbeAxis.zMinus));

      final xProbe = createDefault(probeAxis: ProbeAxis.xPlus);
      expect(xProbe.doubleTap.probeAxis, equals(ProbeAxis.xPlus));
    });

    test('toGCode includes probe commands', () {
      final routine = createDefault();
      final gcode = routine.toGCode();
      expect(gcode.any((cmd) => cmd.startsWith('G21 G91 G38.2')), isTrue);
    });

    test('tolerance must be positive', () {
      expect(
        () => createDefault(tolerance: 0.0),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => createDefault(tolerance: -0.01),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('standoffDistance must be positive', () {
      expect(
        () => createDefault(standoffDistance: 0.0),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('stores expected value and tolerance', () {
      final routine = createDefault(expectedValue: -5.0, tolerance: 0.05);
      expect(routine.expectedValue, equals(-5.0));
      expect(routine.tolerance, equals(0.05));
    });

    test('equatable: same parameters produce equal instances', () {
      final a = createDefault();
      final b = createDefault();
      expect(a, equals(b));
    });

    test('equatable: different tolerance produces unequal instances', () {
      final a = createDefault();
      final b = createDefault(tolerance: 0.05);
      expect(a, isNot(equals(b)));
    });

    test('toString contains routine name', () {
      expect(createDefault().toString(), contains('VerificationProbe'));
    });
  });
}
