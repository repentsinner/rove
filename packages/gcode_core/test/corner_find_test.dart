import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('CornerOrientation', () {
    test('front-left probes -X and -Y', () {
      expect(CornerOrientation.frontLeft.probeXAxis, ProbeAxis.xMinus);
      expect(CornerOrientation.frontLeft.probeYAxis, ProbeAxis.yMinus);
    });

    test('front-right probes +X and -Y', () {
      expect(CornerOrientation.frontRight.probeXAxis, ProbeAxis.xPlus);
      expect(CornerOrientation.frontRight.probeYAxis, ProbeAxis.yMinus);
    });

    test('back-left probes -X and +Y', () {
      expect(CornerOrientation.backLeft.probeXAxis, ProbeAxis.xMinus);
      expect(CornerOrientation.backLeft.probeYAxis, ProbeAxis.yPlus);
    });

    test('back-right probes +X and +Y', () {
      expect(CornerOrientation.backRight.probeXAxis, ProbeAxis.xPlus);
      expect(CornerOrientation.backRight.probeYAxis, ProbeAxis.yPlus);
    });
  });

  group('CornerFind', () {
    final defaults = CornerFind(
      probeTarget: Point.xyz(-100, -200, -50),
      clearanceHeight: 0.0,
      approachFeedRate: FeedRate.mmPerMin(100),
      seekFeedRate: FeedRate.mmPerMin(200),
      touchFeedRate: FeedRate.mmPerMin(20),
      retractDistance: 2.0,
      maxTravel: 25.0,
      standoffDistance: 5.0,
      probeHeight: 15.0,
      xThickness: 10.0,
      yThickness: 10.0,
      corner: CornerOrientation.frontLeft,
      wcs: GCodeWCS.g54,
    );

    test('is a MotionPlan', () {
      expect(defaults, isA<MotionPlan>());
    });

    test('segments are non-empty', () {
      expect(defaults.segments, isNotEmpty);
    });

    test('has three double-tap phases: Z, X, Y', () {
      expect(defaults.zDoubleTap.probeAxis, ProbeAxis.zMinus);
      expect(defaults.xDoubleTap.probeAxis.axisLetter, 'X');
      expect(defaults.yDoubleTap.probeAxis.axisLetter, 'Y');
    });

    test('front-left corner probes X-minus and Y-minus', () {
      expect(defaults.xDoubleTap.probeAxis, ProbeAxis.xMinus);
      expect(defaults.yDoubleTap.probeAxis, ProbeAxis.yMinus);
    });

    test('back-right corner probes X-plus and Y-plus', () {
      final routine = CornerFind(
        probeTarget: Point.xyz(-100, -200, -50),
        clearanceHeight: 0.0,
        approachFeedRate: FeedRate.mmPerMin(100),
        seekFeedRate: FeedRate.mmPerMin(200),
        touchFeedRate: FeedRate.mmPerMin(20),
        retractDistance: 2.0,
        maxTravel: 25.0,
        standoffDistance: 5.0,
        probeHeight: 15.0,
        xThickness: 10.0,
        yThickness: 10.0,
        corner: CornerOrientation.backRight,
        wcs: GCodeWCS.g54,
      );
      expect(routine.xDoubleTap.probeAxis, ProbeAxis.xPlus);
      expect(routine.yDoubleTap.probeAxis, ProbeAxis.yPlus);
    });

    test('toGCode contains three G10 L20 writes for X, Y, Z', () {
      final gcode = defaults.toGCode();
      final g10Commands = gcode.where(
        (cmd) => cmd.contains('G10') && cmd.contains('L20'),
      );
      expect(g10Commands.length, 3);

      // One Z, one X, one Y
      final zCmd = g10Commands.firstWhere((c) => c.contains(' Z'));
      expect(zCmd, isNotNull);
      final xCmd = g10Commands.firstWhere((c) => c.contains(' X'));
      expect(xCmd, isNotNull);
      final yCmd = g10Commands.firstWhere((c) => c.contains(' Y'));
      expect(yCmd, isNotNull);
    });

    test('Z offset accounts for probe height', () {
      final gcode = defaults.toGCode();
      final g10Z = gcode.firstWhere(
        (c) => c.contains('G10') && c.contains('L20') && c.contains(' Z'),
      );
      // Z offset = -probeHeight = -15
      expect(g10Z, contains('Z-15'));
    });

    test('X offset accounts for probe xThickness', () {
      final gcode = defaults.toGCode();
      final g10X = gcode.firstWhere(
        (c) => c.contains('G10') && c.contains('L20') && c.contains(' X'),
      );
      // Front-left probes -X, so offset = +xThickness = 10
      expect(g10X, contains('X10'));
    });

    test('Y offset accounts for probe yThickness', () {
      final gcode = defaults.toGCode();
      final g10Y = gcode.firstWhere(
        (c) => c.contains('G10') && c.contains('L20') && c.contains(' Y'),
      );
      // Front-left probes -Y, so offset = +yThickness = 10
      expect(g10Y, contains('Y10'));
    });

    test('equatable: equal instances are equal', () {
      final a = CornerFind(
        probeTarget: Point.xyz(-100, -200, -50),
        clearanceHeight: 0.0,
        approachFeedRate: FeedRate.mmPerMin(100),
        seekFeedRate: FeedRate.mmPerMin(200),
        touchFeedRate: FeedRate.mmPerMin(20),
        retractDistance: 2.0,
        maxTravel: 25.0,
        standoffDistance: 5.0,
        probeHeight: 15.0,
        xThickness: 10.0,
        yThickness: 10.0,
        corner: CornerOrientation.frontLeft,
        wcs: GCodeWCS.g54,
      );
      expect(defaults, equals(a));
    });

    test('toString contains class name', () {
      expect(defaults.toString(), contains('CornerFind'));
    });
  });
}
