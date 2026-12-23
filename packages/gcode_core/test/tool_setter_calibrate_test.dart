import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('ToolSetterCalibrate', () {
    final seekFeed = FeedRate.mmPerMin(200.0);
    final touchFeed = FeedRate.mmPerMin(25.0);
    final approachFeed = FeedRate.mmPerMin(100.0);

    ToolSetterCalibrate createDefault({
      Point? tloPosition,
      double clearanceHeight = 0.0,
      double standoffDistance = 5.0,
      double maxTravel = 30.0,
      double retractDistance = 2.0,
    }) {
      return ToolSetterCalibrate(
        tloPosition: tloPosition ?? Point.xyz(-200.0, -50.0, -10.0),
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

    /// @spec §spec:probing-tool-length — ToolSetterCalibrate establishes TLO baseline
    test('segments include approach and double-tap', () {
      final routine = createDefault();
      expect(routine.segments.length, greaterThanOrEqualTo(2));
    });

    test('approach ends at standoff above TLO Z', () {
      final routine = createDefault();
      expect(routine.approach.standoffPosition.z, closeTo(-10.0 + 5.0, 0.001));
    });

    test('contains Z-minus double-tap protocol', () {
      final routine = createDefault();
      expect(routine.doubleTap.probeAxis, equals(ProbeAxis.zMinus));
    });

    /// @spec §spec:probing-tool-length — Calibration does NOT apply G43.1
    test('toGCode does not include G43.1', () {
      final routine = createDefault();
      final gcode = routine.toGCode();
      expect(gcode.any((cmd) => cmd.contains('G43.1')), isFalse);
    });

    /// @spec §spec:probing-tool-length — Calibration does not write WCS offsets
    test('toGCode does not include G10', () {
      final routine = createDefault();
      final gcode = routine.toGCode();
      expect(gcode.any((cmd) => cmd.contains('G10')), isFalse);
    });

    test('toGCode includes probe approach commands', () {
      final routine = createDefault();
      final gcode = routine.toGCode();
      expect(gcode.any((cmd) => cmd.startsWith('G21 G53 G1')), isTrue);
    });

    test('toGCode includes double-tap probe commands', () {
      final routine = createDefault();
      final gcode = routine.toGCode();
      expect(gcode.any((cmd) => cmd.startsWith('G21 G91 G38.2')), isTrue);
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

    test('toString contains routine name', () {
      expect(createDefault().toString(), contains('ToolSetterCalibrate'));
    });
  });
}
