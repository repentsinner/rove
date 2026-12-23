import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('ProbeApproach', () {
    final target = Point.xyz(-50.0, -100.0, -20.0);
    final approachFeed = FeedRate.mmPerMin(100.0);

    /// @spec §spec:motionplan-hierarchy — ProbeApproach positions tool at standoff above target
    test('generates a single descent segment', () {
      final approach = ProbeApproach(
        probeTarget: target,
        standoffDistance: 5.0,
        approachFeedRate: approachFeed,
        clearanceHeight: 0.0,
      );

      expect(approach.segments, hasLength(1));
    });

    test('descent segment is linear', () {
      final approach = ProbeApproach(
        probeTarget: target,
        standoffDistance: 5.0,
        approachFeedRate: approachFeed,
        clearanceHeight: 0.0,
      );

      expect(approach.segments[0], isA<LinearSegment>());
    });

    /// @spec §spec:motionplan-hierarchy — ProbeApproach ends at standoff distance above target
    test('final position is standoff above target Z', () {
      final approach = ProbeApproach(
        probeTarget: target,
        standoffDistance: 5.0,
        approachFeedRate: approachFeed,
        clearanceHeight: 0.0,
      );

      final lastSegment = approach.segments.last;
      expect(lastSegment.end.x, closeTo(target.x, 0.001));
      expect(lastSegment.end.y, closeTo(target.y, 0.001));
      expect(lastSegment.end.z, closeTo(target.z + 5.0, 0.001));
    });

    test('descent starts at clearance height', () {
      final approach = ProbeApproach(
        probeTarget: target,
        standoffDistance: 5.0,
        approachFeedRate: approachFeed,
        clearanceHeight: 0.0,
      );

      final firstSegment = approach.segments.first;
      expect(firstSegment.start.z, closeTo(0.0, 0.001));
      expect(firstSegment.start.x, closeTo(target.x, 0.001));
      expect(firstSegment.start.y, closeTo(target.y, 0.001));
    });

    test('standoffPosition getter matches final segment endpoint', () {
      final approach = ProbeApproach(
        probeTarget: target,
        standoffDistance: 5.0,
        approachFeedRate: approachFeed,
        clearanceHeight: 0.0,
      );

      expect(approach.standoffPosition.x, closeTo(target.x, 0.001));
      expect(approach.standoffPosition.y, closeTo(target.y, 0.001));
      expect(approach.standoffPosition.z, closeTo(target.z + 5.0, 0.001));
    });

    /// @spec §spec:motionplan-hierarchy — ProbeApproach does not issue G38.x probe commands
    test('toGCode does not contain probe commands', () {
      final approach = ProbeApproach(
        probeTarget: target,
        standoffDistance: 5.0,
        approachFeedRate: approachFeed,
        clearanceHeight: 0.0,
      );

      final gcode = approach.toGCode();
      for (final cmd in gcode) {
        expect(cmd, isNot(contains('G38')));
      }
    });

    group('toGCode', () {
      /// @spec §spec:motionplan-hierarchy — ProbeApproach.toGCode emits G53 G1 for descent
      test('emits a single G53 G1 command', () {
        final approach = ProbeApproach(
          probeTarget: target,
          standoffDistance: 5.0,
          approachFeedRate: approachFeed,
          clearanceHeight: 0.0,
        );

        final gcode = approach.toGCode();

        expect(gcode, hasLength(1));
        expect(gcode[0], startsWith('G21 G53 G1'));
      });

      test('approach command includes feed rate', () {
        final approach = ProbeApproach(
          probeTarget: target,
          standoffDistance: 5.0,
          approachFeedRate: approachFeed,
          clearanceHeight: 0.0,
        );

        final gcode = approach.toGCode();
        expect(gcode[0], contains('F100'));
      });
    });

    test('is a MotionPlan', () {
      final approach = ProbeApproach(
        probeTarget: target,
        standoffDistance: 5.0,
        approachFeedRate: approachFeed,
        clearanceHeight: 0.0,
      );

      expect(approach, isA<MotionPlan>());
    });
  });
}
