import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

/// A word whose value is a length or a feed rate, read in the
/// controller's current units unless the line names its own. A word may
/// open the line, follow a space, or follow another word's number
/// (`G0Z5`).
final _lengthWord = RegExp(r'(^|\s|\d)[XYZABCIJKFRQ]-?\.?\d');

/// A word that moves the machine, read in the controller's current
/// distance mode unless the line names its own.
final _motionWord = RegExp(r'(^|\s)G(0|1|2|3|38\.[2-5])(?![\d.])');

/// A word whose axis values are absolute whatever the distance mode:
/// machine coordinates (`G53`), and coordinate data (`G10`), which grblHAL
/// takes as absolute (`gcode.c`, step 19 of `gc_execute_block`).
final _absoluteWord = RegExp(r'(^|\s)G(53|10)(?![\d.])');

final _distanceMode = RegExp(r'(^|\s)G9[01](?![\d.])');

/// Names a [plan]'s subtype. The switch is exhaustive over the sealed
/// hierarchy, so a new subtype does not compile until it is named here
/// and given a sample below.
String _subtypeOf(MotionPlan plan) => switch (plan) {
  CenterFind() => 'CenterFind',
  ClearanceRoute() => 'ClearanceRoute',
  CornerFind() => 'CornerFind',
  CuttingTestPattern() => 'CuttingTestPattern',
  DoubleTapProtocol() => 'DoubleTapProtocol',
  EdgeFind() => 'EdgeFind',
  ProbeApproach() => 'ProbeApproach',
  RapidTestPattern() => 'RapidTestPattern',
  SpoilboardProbe() => 'SpoilboardProbe',
  SurfaceMap() => 'SurfaceMap',
  ToolLengthMeasure() => 'ToolLengthMeasure',
  ToolSetterCalibrate() => 'ToolSetterCalibrate',
  VerificationProbe() => 'VerificationProbe',
  ZTouchOff() => 'ZTouchOff',
};

/// The subtypes [_subtypeOf] names.
const _subtypeCount = 14;

void main() {
  test('the line patterns read packed and spaced words', () {
    expect(_lengthWord.hasMatch('G0Z5'), isTrue);
    expect(_lengthWord.hasMatch('G2 X1 R5'), isTrue);
    expect(_lengthWord.hasMatch('G90'), isFalse);
    expect(_motionWord.hasMatch('G21 G91 G38.2 Z-25 F200'), isTrue);
    expect(_motionWord.hasMatch('G21 G10 L20 P1 X5'), isFalse);
    expect(_distanceMode.hasMatch('G21 G91 G0 Z2'), isTrue);
  });

  // Every MotionPlan computes its lengths in millimetres, and its probe
  // and retract travels relative to the current position. The controller
  // reads a line in its current units and distance mode, which a program
  // can leave at G20 and G90, so each line names its own
  // (§spec:motionplan-hierarchy).
  final feed = FeedRate.mmPerMin(200);
  final touch = FeedRate.mmPerMin(20);

  final plans = <String, MotionPlan>{
    'clearance route': ClearanceRoute.withFeedRate(
      Point.xyz(-10, -10, -20),
      Point.xyz(-100, -50, -20),
      feed,
    ),
    'probe approach': ProbeApproach(
      probeTarget: Point.xyz(-100, -200, -50),
      standoffDistance: 5,
      approachFeedRate: feed,
      clearanceHeight: 0,
    ),
    'cutting test pattern': CuttingTestPattern(
      start: Point.xyz(-100, -100, -40),
      cutDistance: 50,
      depthOfCut: 3,
      feedRate: feed,
      clearanceHeight: 10,
    ),
    'rapid test pattern': RapidTestPattern(
      origin: Point.xyz(-100, -100, -10),
      axis: Axis.x,
      travelDistance: 50,
      repetitions: 2,
    ),
    'double tap': DoubleTapProtocol(
      probeAxis: ProbeAxis.zMinus,
      seekFeedRate: feed,
      touchFeedRate: touch,
      retractDistance: 2,
      maxTravel: 25,
    ),
    'center find': CenterFind(
      target: CenterFindTarget.bore,
      nominalCenter: Point.xyz(-100, -100, -40),
      nominalDiameter: 30,
      probeCount: 4,
      probeDepthZ: -45,
      clearanceZ: -10,
      seekFeedRate: feed,
      touchFeedRate: touch,
      retractDistance: 2,
      maxTravel: 25,
    ),
    'edge find': EdgeFind(
      probeTarget: Point.xyz(-100, -200, -50),
      clearanceHeight: 0,
      approachFeedRate: feed,
      seekFeedRate: feed,
      touchFeedRate: touch,
      retractDistance: 2,
      maxTravel: 25,
      standoffDistance: 5,
      probeThickness: 10,
      probeAxis: ProbeAxis.xMinus,
      wcs: GCodeWCS.g54,
    ),
    'corner find': CornerFind(
      probeTarget: Point.xyz(-100, -200, -50),
      clearanceHeight: 0,
      approachFeedRate: feed,
      seekFeedRate: feed,
      touchFeedRate: touch,
      retractDistance: 2,
      maxTravel: 25,
      standoffDistance: 5,
      probeHeight: 15,
      xThickness: 10,
      yThickness: 10,
      corner: CornerOrientation.frontLeft,
      wcs: GCodeWCS.g54,
    ),
    'spoilboard probe': SpoilboardProbe(
      probeTarget: Point.xyz(-100, -200, -50),
      clearanceHeight: 0,
      approachFeedRate: feed,
      seekFeedRate: feed,
      touchFeedRate: touch,
      retractDistance: 2,
      maxTravel: 25,
      standoffDistance: 5,
    ),
    'tool length measure': ToolLengthMeasure(
      tloPosition: Point.xyz(-200, -50, -10),
      referenceLength: 50,
      clearanceHeight: 0,
      standoffDistance: 5,
      seekFeedRate: feed,
      touchFeedRate: touch,
      approachFeedRate: feed,
      maxTravel: 25,
      retractDistance: 2,
    ),
    'tool setter calibrate': ToolSetterCalibrate(
      tloPosition: Point.xyz(-200, -50, -10),
      clearanceHeight: 0,
      standoffDistance: 5,
      seekFeedRate: feed,
      touchFeedRate: touch,
      approachFeedRate: feed,
      maxTravel: 25,
      retractDistance: 2,
    ),
    'verification probe': VerificationProbe(
      probeTarget: Point.xyz(-50, -100, -20),
      probeAxis: ProbeAxis.zMinus,
      expectedValue: -20,
      tolerance: 0.05,
      clearanceHeight: 0,
      standoffDistance: 5,
      seekFeedRate: feed,
      touchFeedRate: touch,
      approachFeedRate: feed,
      maxTravel: 25,
      retractDistance: 2,
    ),
    'surface map': SurfaceMap(
      origin: Point.xyz(-50, -100, -5),
      xLength: 100,
      yLength: 50,
      xCount: 2,
      yCount: 2,
      clearanceHeight: 0,
      standoffDistance: 5,
      seekFeedRate: feed,
      touchFeedRate: touch,
      approachFeedRate: feed,
      maxTravel: 25,
      retractDistance: 2,
    ),
    'z touch-off': ZTouchOff(
      probeTarget: Point.xyz(-100, -200, -50),
      clearanceHeight: 0,
      approachFeedRate: feed,
      seekFeedRate: feed,
      touchFeedRate: touch,
      retractDistance: 2,
      maxTravel: 25,
      standoffDistance: 5,
      probeHeight: 15,
      wcs: GCodeWCS.g54,
    ),
  };

  test('every subtype has a sample', () {
    expect(plans.values.map(_subtypeOf).toSet(), hasLength(_subtypeCount));
  });

  group('every generated line with a length names millimetres', () {
    for (final MapEntry(key: name, value: plan) in plans.entries) {
      test(name, () {
        final lines = plan.toGCode();
        final withLengths = lines.where(_lengthWord.hasMatch).toList();

        expect(withLengths, isNotEmpty);
        expect(
          withLengths,
          everyElement(startsWith('$millimetreUnits ')),
          reason: lines.join('\n'),
        );
      });
    }
  });

  group('every generated motion line outside machine coordinates names '
      'its distance mode', () {
    for (final MapEntry(key: name, value: plan) in plans.entries) {
      test(name, () {
        final lines = plan.toGCode();
        final relative = lines.where(
          (line) => _motionWord.hasMatch(line) && !_absoluteWord.hasMatch(line),
        );

        expect(
          relative,
          everyElement(matches(_distanceMode)),
          reason: lines.join('\n'),
        );
      });
    }
  });
}
