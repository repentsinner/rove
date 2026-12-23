import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('ToolLengthMeasure', () {
    final seekFeed = FeedRate.mmPerMin(200.0);
    final touchFeed = FeedRate.mmPerMin(25.0);
    final approachFeed = FeedRate.mmPerMin(100.0);

    ToolLengthMeasure createDefault({
      double referenceLength = 50.0,
      Point? tloPosition,
      double clearanceHeight = 0.0,
      double standoffDistance = 5.0,
      double maxTravel = 30.0,
      double retractDistance = 2.0,
    }) {
      return ToolLengthMeasure(
        tloPosition: tloPosition ?? Point.xyz(-200.0, -50.0, -10.0),
        referenceLength: referenceLength,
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

    /// @spec §spec:probing-tool-length — ToolLengthMeasure probes at TLO named destination
    test(
      'segments include approach descent to standoff above TLO position',
      () {
        final routine = createDefault();
        final segments = routine.segments;

        // Must have at least the approach segment + double-tap segments
        expect(segments.length, greaterThanOrEqualTo(2));
      },
    );

    test('approach ends at standoff above TLO Z', () {
      final routine = createDefault();

      // The approach phase brings tool to standoff above tloPosition.z
      final approachPlan = routine.approach;
      expect(approachPlan.standoffPosition.z, closeTo(-10.0 + 5.0, 0.001));
    });

    test('contains double-tap protocol segments', () {
      final routine = createDefault();
      expect(routine.doubleTap, isA<DoubleTapProtocol>());
      expect(routine.doubleTap.probeAxis, equals(ProbeAxis.zMinus));
    });

    /// @spec §spec:probing-tool-length — TLO measurement applies G43.1
    test('toGCode includes G43.1 offset application', () {
      final routine = createDefault();
      final gcode = routine.toGCode();

      // Must contain approach commands, probe commands, and G43.1
      expect(gcode.any((cmd) => cmd.contains('G43.1')), isTrue);
    });

    test('toGCode includes probe approach commands', () {
      final routine = createDefault();
      final gcode = routine.toGCode();

      // Approach uses G53 G1 for descent
      expect(gcode.any((cmd) => cmd.startsWith('G21 G53 G1')), isTrue);
    });

    test('toGCode includes double-tap probe commands', () {
      final routine = createDefault();
      final gcode = routine.toGCode();

      expect(gcode.any((cmd) => cmd.startsWith('G21 G91 G38.2')), isTrue);
    });

    test('referenceLength must be positive', () {
      expect(
        () => createDefault(referenceLength: 0.0),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => createDefault(referenceLength: -1.0),
        throwsA(isA<ArgumentError>()),
      );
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

    test('equatable: different referenceLength produces unequal instances', () {
      final a = createDefault();
      final b = createDefault(referenceLength: 60.0);
      expect(a, isNot(equals(b)));
    });

    test('toString contains routine name', () {
      expect(createDefault().toString(), contains('ToolLengthMeasure'));
    });
  });
}
