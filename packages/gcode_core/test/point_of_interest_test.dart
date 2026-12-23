import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  /// @spec §spec:gcode-points-of-interest — GCodeParser detects M0/M1/M6/G28/G30 and emits PointOfInterest
  group('PointOfInterest parsing', () {
    late GCodeParser parser;

    setUp(() {
      parser = GCodeParser();
    });

    test('M0 emits pause POI at current modal position', () {
      final result = parser.parseString('''
G0 X10 Y20 Z5
M0
''');

      expect(result.pointsOfInterest, hasLength(1));
      final poi = result.pointsOfInterest.first;
      expect(poi.type, PointOfInterestType.pause);
      expect(poi.position, Point.xyz(10, 20, 5));
      expect(poi.lineIndex, 2);
      expect(poi.rawLine, 'M0');
    });

    test('M1 emits optionalPause POI', () {
      final result = parser.parseString('''
G1 X5 Y5 Z1 F1000
M1
''');

      expect(result.pointsOfInterest, hasLength(1));
      final poi = result.pointsOfInterest.first;
      expect(poi.type, PointOfInterestType.optionalPause);
      expect(poi.position, Point.xyz(5, 5, 1));
    });

    test('M6 emits toolChange POI', () {
      final result = parser.parseString('''
G0 X0 Y0 Z10
M6
''');

      expect(result.pointsOfInterest, hasLength(1));
      final poi = result.pointsOfInterest.first;
      expect(poi.type, PointOfInterestType.toolChange);
      expect(poi.position, Point.xyz(0, 0, 10));
    });

    test('G28 emits homeReturn POI', () {
      final result = parser.parseString('''
G0 X15 Y25 Z3
G28
''');

      expect(result.pointsOfInterest, hasLength(1));
      final poi = result.pointsOfInterest.first;
      expect(poi.type, PointOfInterestType.homeReturn);
      expect(poi.position, Point.xyz(15, 25, 3));
    });

    test('G30 emits homeReturn POI', () {
      final result = parser.parseString('''
G0 X7 Y8 Z2
G30
''');

      expect(result.pointsOfInterest, hasLength(1));
      final poi = result.pointsOfInterest.first;
      expect(poi.type, PointOfInterestType.homeReturn);
      expect(poi.position, Point.xyz(7, 8, 2));
    });

    test('multiple POIs from mixed program', () {
      final result = parser.parseString('''
G0 X10 Y10 Z5
M0
G1 X20 Y20 Z0 F500
M6
G28
''');

      expect(result.pointsOfInterest, hasLength(3));
      expect(result.pointsOfInterest[0].type, PointOfInterestType.pause);
      expect(result.pointsOfInterest[1].type, PointOfInterestType.toolChange);
      expect(result.pointsOfInterest[2].type, PointOfInterestType.homeReturn);
    });

    test('POI position reflects modal state at that line', () {
      final result = parser.parseString('''
G0 X10 Y0 Z0
G1 X20 Y30 Z5 F1000
M0
''');

      expect(result.pointsOfInterest, hasLength(1));
      final poi = result.pointsOfInterest.first;
      // Position should be from the G1 that preceded M0
      expect(poi.position, Point.xyz(20, 30, 5));
    });

    test('no POI lines produce empty pointsOfInterest', () {
      final result = parser.parseString('''
G0 X10 Y10 Z5
G1 X20 Y20 Z0 F1000
''');

      expect(result.pointsOfInterest, isEmpty);
    });

    test(
      'motionCommands still contains movement commands (renamed from commands)',
      () {
        final result = parser.parseString('''
G0 X10 Y10 Z5
G1 X20 Y20 Z0 F1000
M0
''');

        expect(result.motionCommands, hasLength(2));
        expect(result.motionCommands[0].type, GCodeParserCommandType.rapidMove);
        expect(
          result.motionCommands[1].type,
          GCodeParserCommandType.linearMove,
        );
      },
    );

    test('POI rawLine preserves original line text', () {
      final result = parser.parseString('''
G0 X5 Y5 Z1
M6 T2
''');

      expect(result.pointsOfInterest, hasLength(1));
      expect(result.pointsOfInterest.first.rawLine, 'M6 T2');
    });

    /// @spec §spec:gcode-points-of-interest — G28/G30 POIs carry homeReturnCommand discriminator
    test('G28 POI carries homeReturnCommand g28', () {
      final result = parser.parseString('''
G0 X10 Y20 Z5
G28
''');

      final poi = result.pointsOfInterest.first;
      expect(poi.homeReturnCommand, HomeReturnCommand.g28);
    });

    test('G30 POI carries homeReturnCommand g30', () {
      final result = parser.parseString('''
G0 X10 Y20 Z5
G30
''');

      final poi = result.pointsOfInterest.first;
      expect(poi.homeReturnCommand, HomeReturnCommand.g30);
    });

    test('non-homeReturn POI has null homeReturnCommand', () {
      final result = parser.parseString('''
G0 X10 Y20 Z5
M0
''');

      final poi = result.pointsOfInterest.first;
      expect(poi.homeReturnCommand, isNull);
    });

    /// @spec §spec:gcode-points-of-interest — G28/G30 with intermediate coordinates
    test('G28 with XY intermediate parses intermediatePoint', () {
      final result = parser.parseString('''
G0 X10 Y20 Z5
G28 X0 Y0
''');

      final poi = result.pointsOfInterest.first;
      expect(poi.type, PointOfInterestType.homeReturn);
      expect(poi.homeReturnCommand, HomeReturnCommand.g28);
      // intermediatePoint carries the explicitly specified axes;
      // unspecified axes inherit from current modal position.
      expect(poi.intermediatePoint, isNotNull);
      expect(poi.intermediatePoint!.x, 0.0);
      expect(poi.intermediatePoint!.y, 0.0);
      expect(poi.intermediatePoint!.z, 5.0); // inherited from modal Z
    });

    test('G30 with Z intermediate parses intermediatePoint', () {
      final result = parser.parseString('''
G0 X10 Y20 Z5
G30 Z0
''');

      final poi = result.pointsOfInterest.first;
      expect(poi.intermediatePoint, isNotNull);
      expect(poi.intermediatePoint!.x, 10.0); // inherited
      expect(poi.intermediatePoint!.y, 20.0); // inherited
      expect(poi.intermediatePoint!.z, 0.0); // explicit
    });

    test('G28 without coordinates has null intermediatePoint', () {
      final result = parser.parseString('''
G0 X10 Y20 Z5
G28
''');

      final poi = result.pointsOfInterest.first;
      expect(poi.intermediatePoint, isNull);
    });

    /// @spec §spec:gcode-points-of-interest — resolveHomeReturnDestination resolves G28/G30 final position
    test('resolveHomeReturnDestination resolves G28 from destination map', () {
      final poi = PointOfInterest(
        type: PointOfInterestType.homeReturn,
        position: Point.xyz(10, 20, 5),
        lineIndex: 2,
        rawLine: 'G28',
        homeReturnCommand: HomeReturnCommand.g28,
      );

      final destinations = {
        HomeReturnCommand.g28: Point.xyz(-300, -400, -50),
        HomeReturnCommand.g30: Point.xyz(-100, -200, -30),
      };

      final resolved = poi.resolveHomeReturnDestination(destinations);
      expect(resolved, Point.xyz(-300, -400, -50));
    });

    test(
      'resolveHomeReturnDestination returns null for missing destination',
      () {
        final poi = PointOfInterest(
          type: PointOfInterestType.homeReturn,
          position: Point.xyz(10, 20, 5),
          lineIndex: 2,
          rawLine: 'G28',
          homeReturnCommand: HomeReturnCommand.g28,
        );

        final resolved = poi.resolveHomeReturnDestination({});
        expect(resolved, isNull);
      },
    );

    test(
      'resolveHomeReturnDestination returns null for non-homeReturn POI',
      () {
        final poi = PointOfInterest(
          type: PointOfInterestType.pause,
          position: Point.xyz(10, 20, 5),
          lineIndex: 2,
          rawLine: 'M0',
        );

        final resolved = poi.resolveHomeReturnDestination({});
        expect(resolved, isNull);
      },
    );
  });

  /// @spec §spec:gcode-file-view — GCodeCommandType.poiType identifies POI commands
  group('GCodeCommandType.poiType', () {
    PointOfInterestType? poiOf(String line) =>
        GCodeCommand.parse(line, 1).commandType.poiType;

    test('returns pause for M0', () {
      expect(poiOf('M0'), PointOfInterestType.pause);
    });

    test('returns pause for M0 with trailing comment', () {
      expect(poiOf('M0 ; pause here'), PointOfInterestType.pause);
    });

    test('returns optionalPause for M1', () {
      expect(poiOf('M1'), PointOfInterestType.optionalPause);
    });

    test('returns toolChange for M6', () {
      expect(poiOf('M6'), PointOfInterestType.toolChange);
    });

    test('returns toolChange for M6 with tool number', () {
      expect(poiOf('M6 T2'), PointOfInterestType.toolChange);
    });

    test('returns homeReturn for G28', () {
      expect(poiOf('G28'), PointOfInterestType.homeReturn);
    });

    test('returns homeReturn for G28 with coordinates', () {
      expect(poiOf('G28 X0 Y0'), PointOfInterestType.homeReturn);
    });

    test('returns homeReturn for G30', () {
      expect(poiOf('G30'), PointOfInterestType.homeReturn);
    });

    test('returns null for motion commands', () {
      expect(poiOf('G0 X10 Y20'), isNull);
      expect(poiOf('G1 X10 F1000'), isNull);
    });

    test('returns null for comments', () {
      expect(poiOf('; a comment'), isNull);
    });

    test('returns null for comments mentioning POI codes', () {
      expect(poiOf('; G28 with intermediate point'), isNull);
      expect(poiOf('; G30 direct (no intermediate point)'), isNull);
      expect(poiOf('; M6 tool change here'), isNull);
    });

    test('returns null for empty lines', () {
      expect(poiOf(''), isNull);
    });

    test('does not match non-POI M-codes', () {
      expect(poiOf('M3'), isNull);
      expect(poiOf('M5'), isNull);
      expect(poiOf('M8'), isNull);
    });

    test('does not match G28.1 or G30.1 (store home)', () {
      expect(poiOf('G28.1'), isNull);
      expect(poiOf('G30.1'), isNull);
    });
  });
}
