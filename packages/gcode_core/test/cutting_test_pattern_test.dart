import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('CuttingTestPattern', () {
    final start = Point.xyz(-100.0, -200.0, 0.0);
    final feedRate = FeedRate.mmPerMin(500.0);

    /// @spec §spec:motionplan-hierarchy — CuttingTestPattern generates plunge→cut→retract
    test('generates 4 segments: position→plunge→cut→retract', () {
      final pattern = CuttingTestPattern(
        start: start,
        cutDistance: 50.0,
        depthOfCut: 3.0,
        feedRate: feedRate,
        clearanceHeight: 10.0,
      );

      // rapid to clearance, plunge, cut, retract
      expect(pattern.segments, hasLength(4));
    });

    test('segment sequence is rapid→linear→linear→rapid', () {
      final pattern = CuttingTestPattern(
        start: start,
        cutDistance: 50.0,
        depthOfCut: 3.0,
        feedRate: feedRate,
        clearanceHeight: 10.0,
      );

      expect(pattern.segments[0], isA<RapidSegment>()); // to clearance
      expect(pattern.segments[1], isA<LinearSegment>()); // plunge
      expect(pattern.segments[2], isA<LinearSegment>()); // cut
      expect(pattern.segments[3], isA<RapidSegment>()); // retract
    });

    /// @spec §spec:motionplan-hierarchy — CuttingTestPattern plunge reaches correct depth
    test('plunge reaches correct depth below start', () {
      final pattern = CuttingTestPattern(
        start: start,
        cutDistance: 50.0,
        depthOfCut: 3.0,
        feedRate: feedRate,
        clearanceHeight: 10.0,
      );

      // Plunge segment ends at start.z - depthOfCut
      final plunge = pattern.segments[1];
      expect(plunge.end.z, closeTo(start.z - 3.0, 0.001));
      expect(plunge.end.x, closeTo(start.x, 0.001));
    });

    /// @spec §spec:motionplan-hierarchy — CuttingTestPattern cut runs along X axis
    test('cut runs along X axis at depth', () {
      final pattern = CuttingTestPattern(
        start: start,
        cutDistance: 50.0,
        depthOfCut: 3.0,
        feedRate: feedRate,
        clearanceHeight: 10.0,
      );

      final cut = pattern.segments[2];
      expect(cut.end.x, closeTo(start.x + 50.0, 0.001));
      expect(cut.end.z, closeTo(start.z - 3.0, 0.001));
    });

    test('retract goes to clearance height', () {
      final pattern = CuttingTestPattern(
        start: start,
        cutDistance: 50.0,
        depthOfCut: 3.0,
        feedRate: feedRate,
        clearanceHeight: 10.0,
      );

      final retract = pattern.segments[3];
      expect(retract.end.z, closeTo(10.0, 0.001));
    });

    test('default plunge feed rate is half of cut feed rate', () {
      final pattern = CuttingTestPattern(
        start: start,
        cutDistance: 50.0,
        depthOfCut: 3.0,
        feedRate: feedRate,
        clearanceHeight: 10.0,
      );

      expect(
        pattern.plungeFeedRate.mmPerMin,
        closeTo(feedRate.mmPerMin / 2, 0.001),
      );
    });

    test('custom plunge feed rate is used', () {
      final plungeFeed = FeedRate.mmPerMin(100.0);
      final pattern = CuttingTestPattern(
        start: start,
        cutDistance: 50.0,
        depthOfCut: 3.0,
        feedRate: feedRate,
        clearanceHeight: 10.0,
        plungeFeedRate: plungeFeed,
      );

      expect(pattern.plungeFeedRate, equals(plungeFeed));
    });

    group('toGCode', () {
      /// @spec §spec:motionplan-hierarchy — CuttingTestPattern.toGCode emits G53 G0/G1 commands
      test('emits correct command types', () {
        final pattern = CuttingTestPattern(
          start: start,
          cutDistance: 50.0,
          depthOfCut: 3.0,
          feedRate: feedRate,
          clearanceHeight: 10.0,
        );

        final gcode = pattern.toGCode();

        expect(gcode, hasLength(4));
        expect(gcode[0], startsWith('G21 G53 G0')); // rapid to clearance
        expect(gcode[1], startsWith('G21 G53 G1')); // plunge
        expect(gcode[2], startsWith('G21 G53 G1')); // cut
        expect(gcode[3], startsWith('G21 G53 G0')); // retract
      });

      test('linear commands include feed rate', () {
        final pattern = CuttingTestPattern(
          start: start,
          cutDistance: 50.0,
          depthOfCut: 3.0,
          feedRate: feedRate,
          clearanceHeight: 10.0,
        );

        final gcode = pattern.toGCode();
        // Plunge and cut commands should have F parameter
        expect(gcode[1], contains('F'));
        expect(gcode[2], contains('F'));
      });
    });

    test('is a MotionPlan', () {
      final pattern = CuttingTestPattern(
        start: start,
        cutDistance: 50.0,
        depthOfCut: 3.0,
        feedRate: feedRate,
        clearanceHeight: 10.0,
      );

      expect(pattern, isA<MotionPlan>());
    });
  });
}
