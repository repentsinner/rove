import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('ZTouchOff', () {
    final defaults = ZTouchOff(
      probeTarget: Point.xyz(-100, -200, -50),
      clearanceHeight: 0.0,
      approachFeedRate: FeedRate.mmPerMin(100),
      seekFeedRate: FeedRate.mmPerMin(200),
      touchFeedRate: FeedRate.mmPerMin(20),
      retractDistance: 2.0,
      maxTravel: 25.0,
      standoffDistance: 5.0,
      probeHeight: 15.0,
      wcs: GCodeWCS.g54,
    );

    test('is a MotionPlan', () {
      expect(defaults, isA<MotionPlan>());
    });

    test('segments are non-empty', () {
      expect(defaults.segments, isNotEmpty);
    });

    test('approach segment ends at standoff above probe target', () {
      // The approach ends at standoff above the probe target Z.
      // probeTarget.z + standoffDistance = -50 + 5 = -45
      final approachPlan = defaults.approach;
      expect(approachPlan.standoffPosition.z, closeTo(-50.0 + 5.0, 0.001));
    });

    test('double-tap probes Z-minus axis', () {
      final dtpGCode = defaults.doubleTap.toGCode();
      expect(dtpGCode[0], contains('G38.2'));
      expect(dtpGCode[0], contains('Z'));
    });

    test('toGCode starts with clearance route commands', () {
      final gcode = defaults.toGCode();
      expect(gcode, isNotEmpty);
      // First commands are G53 clearance moves
      expect(gcode[0], contains('G53'));
    });

    test('toGCode ends with G10 L20 WCS offset write', () {
      final gcode = defaults.toGCode();
      final last = gcode.last;
      expect(last, contains('G10'));
      expect(last, contains('L20'));
      expect(last, contains('P1')); // G54 = P1
      expect(last, contains('Z'));
    });

    test('G10 L20 uses correct P number for each WCS', () {
      for (final wcs in GCodeWCS.values) {
        final routine = ZTouchOff(
          probeTarget: Point.xyz(-100, -200, -50),
          clearanceHeight: 0.0,
          approachFeedRate: FeedRate.mmPerMin(100),
          seekFeedRate: FeedRate.mmPerMin(200),
          touchFeedRate: FeedRate.mmPerMin(20),
          retractDistance: 2.0,
          maxTravel: 25.0,
          standoffDistance: 5.0,
          probeHeight: 15.0,
          wcs: wcs,
        );
        final gcode = routine.toGCode();
        final expectedP = 'P${wcs.index + 1}';
        expect(gcode.last, contains(expectedP));
      }
    });

    test('probeHeight offsets the Z in the G10 L20 command', () {
      final gcode = defaults.toGCode();
      final last = gcode.last;
      // Z offset = -probeHeight = -15.0
      expect(last, contains('Z-15'));
    });

    test('segments include clearance, approach, and double-tap', () {
      final clearanceSegCount = defaults.clearanceRoute.segments.length;
      final approachSegCount = defaults.approach.segments.length;
      final dtpSegCount = defaults.doubleTap.segments.length;
      final total = clearanceSegCount + approachSegCount + dtpSegCount;
      expect(defaults.segments.length, total);
    });

    test('equatable: equal instances are equal', () {
      final a = ZTouchOff(
        probeTarget: Point.xyz(-100, -200, -50),
        clearanceHeight: 0.0,
        approachFeedRate: FeedRate.mmPerMin(100),
        seekFeedRate: FeedRate.mmPerMin(200),
        touchFeedRate: FeedRate.mmPerMin(20),
        retractDistance: 2.0,
        maxTravel: 25.0,
        standoffDistance: 5.0,
        probeHeight: 15.0,
        wcs: GCodeWCS.g54,
      );
      expect(defaults, equals(a));
    });

    test('toString contains class name', () {
      expect(defaults.toString(), contains('ZTouchOff'));
    });
  });
}
