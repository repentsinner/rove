import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('EdgeFind', () {
    final defaults = EdgeFind(
      probeTarget: Point.xyz(-100, -200, -50),
      clearanceHeight: 0.0,
      approachFeedRate: FeedRate.mmPerMin(100),
      seekFeedRate: FeedRate.mmPerMin(200),
      touchFeedRate: FeedRate.mmPerMin(20),
      retractDistance: 2.0,
      maxTravel: 25.0,
      standoffDistance: 5.0,
      probeThickness: 10.0,
      probeAxis: ProbeAxis.xMinus,
      wcs: GCodeWCS.g54,
    );

    test('is a MotionPlan', () {
      expect(defaults, isA<MotionPlan>());
    });

    test('segments are non-empty', () {
      expect(defaults.segments, isNotEmpty);
    });

    test('double-tap probes the specified axis', () {
      expect(defaults.doubleTap.probeAxis, ProbeAxis.xMinus);
    });

    test('rejects Z-axis probing', () {
      expect(
        () => EdgeFind(
          probeTarget: Point.xyz(-100, -200, -50),
          clearanceHeight: 0.0,
          approachFeedRate: FeedRate.mmPerMin(100),
          seekFeedRate: FeedRate.mmPerMin(200),
          touchFeedRate: FeedRate.mmPerMin(20),
          retractDistance: 2.0,
          maxTravel: 25.0,
          standoffDistance: 5.0,
          probeThickness: 10.0,
          probeAxis: ProbeAxis.zMinus,
          wcs: GCodeWCS.g54,
        ),
        throwsA(isA<ArgumentError>()),
      );

      expect(
        () => EdgeFind(
          probeTarget: Point.xyz(-100, -200, -50),
          clearanceHeight: 0.0,
          approachFeedRate: FeedRate.mmPerMin(100),
          seekFeedRate: FeedRate.mmPerMin(200),
          touchFeedRate: FeedRate.mmPerMin(20),
          retractDistance: 2.0,
          maxTravel: 25.0,
          standoffDistance: 5.0,
          probeThickness: 10.0,
          probeAxis: ProbeAxis.zPlus,
          wcs: GCodeWCS.g54,
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('toGCode contains a single G10 L20 for the probed axis only', () {
      final gcode = defaults.toGCode();
      final g10Commands = gcode.where(
        (cmd) => cmd.contains('G10') && cmd.contains('L20'),
      );
      expect(g10Commands.length, 1);
      final cmd = g10Commands.single;
      expect(cmd, contains(' X'));
      expect(cmd, isNot(contains(' Y')));
      expect(cmd, isNot(contains(' Z')));
    });

    test('Y-axis probing writes Y offset only', () {
      final routine = EdgeFind(
        probeTarget: Point.xyz(-100, -200, -50),
        clearanceHeight: 0.0,
        approachFeedRate: FeedRate.mmPerMin(100),
        seekFeedRate: FeedRate.mmPerMin(200),
        touchFeedRate: FeedRate.mmPerMin(20),
        retractDistance: 2.0,
        maxTravel: 25.0,
        standoffDistance: 5.0,
        probeThickness: 10.0,
        probeAxis: ProbeAxis.yPlus,
        wcs: GCodeWCS.g54,
      );
      final gcode = routine.toGCode();
      final g10Commands = gcode.where(
        (cmd) => cmd.contains('G10') && cmd.contains('L20'),
      );
      expect(g10Commands.length, 1);
      final cmd = g10Commands.single;
      expect(cmd, contains(' Y'));
      expect(cmd, isNot(contains(' X')));
    });

    test('offset accounts for probe thickness in probe direction', () {
      // X-minus probe: offset = +probeThickness
      final gcode = defaults.toGCode();
      final g10 = gcode.firstWhere(
        (c) => c.contains('G10') && c.contains('L20'),
      );
      expect(g10, contains('X10'));
    });

    test('offset sign flips for positive probe direction', () {
      final routine = EdgeFind(
        probeTarget: Point.xyz(-100, -200, -50),
        clearanceHeight: 0.0,
        approachFeedRate: FeedRate.mmPerMin(100),
        seekFeedRate: FeedRate.mmPerMin(200),
        touchFeedRate: FeedRate.mmPerMin(20),
        retractDistance: 2.0,
        maxTravel: 25.0,
        standoffDistance: 5.0,
        probeThickness: 10.0,
        probeAxis: ProbeAxis.xPlus,
        wcs: GCodeWCS.g54,
      );
      final gcode = routine.toGCode();
      final g10 = gcode.firstWhere(
        (c) => c.contains('G10') && c.contains('L20'),
      );
      // X-plus probe: offset = -probeThickness
      expect(g10, contains('X-10'));
    });

    test('segments include clearance, approach, and double-tap', () {
      final clearanceSegCount = defaults.clearanceRoute.segments.length;
      final approachSegCount = defaults.approach.segments.length;
      final dtpSegCount = defaults.doubleTap.segments.length;
      final total = clearanceSegCount + approachSegCount + dtpSegCount;
      expect(defaults.segments.length, total);
    });

    test('equatable: equal instances are equal', () {
      final a = EdgeFind(
        probeTarget: Point.xyz(-100, -200, -50),
        clearanceHeight: 0.0,
        approachFeedRate: FeedRate.mmPerMin(100),
        seekFeedRate: FeedRate.mmPerMin(200),
        touchFeedRate: FeedRate.mmPerMin(20),
        retractDistance: 2.0,
        maxTravel: 25.0,
        standoffDistance: 5.0,
        probeThickness: 10.0,
        probeAxis: ProbeAxis.xMinus,
        wcs: GCodeWCS.g54,
      );
      expect(defaults, equals(a));
    });

    test('toString contains class name', () {
      expect(defaults.toString(), contains('EdgeFind'));
    });
  });
}
