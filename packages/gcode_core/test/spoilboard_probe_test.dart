import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('SpoilboardProbe', () {
    final defaults = SpoilboardProbe(
      probeTarget: Point.xyz(-100, -200, -50),
      clearanceHeight: 0.0,
      approachFeedRate: FeedRate.mmPerMin(100),
      seekFeedRate: FeedRate.mmPerMin(200),
      touchFeedRate: FeedRate.mmPerMin(20),
      retractDistance: 2.0,
      maxTravel: 25.0,
      standoffDistance: 5.0,
    );

    test('is a MotionPlan', () {
      expect(defaults, isA<MotionPlan>());
    });

    test('segments are non-empty', () {
      expect(defaults.segments, isNotEmpty);
    });

    test('double-tap probes Z-minus axis', () {
      final dtpGCode = defaults.doubleTap.toGCode();
      expect(dtpGCode[0], contains('G38.2'));
      expect(dtpGCode[0], contains('Z'));
    });

    test('toGCode does NOT contain G10 L20 (no WCS write)', () {
      final gcode = defaults.toGCode();
      for (final cmd in gcode) {
        expect(cmd, isNot(contains('G10')));
      }
    });

    test('toGCode ends with a comment noting Z_spoil result', () {
      final gcode = defaults.toGCode();
      // Last command is a comment indicating spoilboard measurement
      expect(gcode.last, contains('; Z_spoil'));
    });

    test('segments include clearance, approach, and double-tap', () {
      final clearanceSegCount = defaults.clearanceRoute.segments.length;
      final approachSegCount = defaults.approach.segments.length;
      final dtpSegCount = defaults.doubleTap.segments.length;
      final total = clearanceSegCount + approachSegCount + dtpSegCount;
      expect(defaults.segments.length, total);
    });

    test('approach ends at standoff above probe target', () {
      expect(defaults.approach.standoffPosition.z, closeTo(-50.0 + 5.0, 0.001));
    });

    test('equatable: equal instances are equal', () {
      final a = SpoilboardProbe(
        probeTarget: Point.xyz(-100, -200, -50),
        clearanceHeight: 0.0,
        approachFeedRate: FeedRate.mmPerMin(100),
        seekFeedRate: FeedRate.mmPerMin(200),
        touchFeedRate: FeedRate.mmPerMin(20),
        retractDistance: 2.0,
        maxTravel: 25.0,
        standoffDistance: 5.0,
      );
      expect(defaults, equals(a));
    });

    test('toString contains class name', () {
      expect(defaults.toString(), contains('SpoilboardProbe'));
    });
  });
}
