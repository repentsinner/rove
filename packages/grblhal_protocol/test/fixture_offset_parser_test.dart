import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:test/test.dart';

/// @spec §spec:work-zero-setup — NGC parameter response parser for $# fixture offsets
void main() {
  late GrblMessageParser parser;

  setUp(() {
    parser = GrblMessageParser(GrblRealtimeReportParser());
  });

  group('NGC parameter response parsing', () {
    test('parses [G54:x,y,z] as fixture offset result', () {
      final result = parser.parseMessage(content: '[G54:0.000,0.000,0.000]');
      expect(result.isSuccess, isTrue);
      final value = result.value;
      expect(value, isA<FixtureOffsetResult>());

      final fixture = value as FixtureOffsetResult;
      expect(fixture.systemNumber, equals(0));
      expect(fixture.offset.x, equals(0.0));
      expect(fixture.offset.y, equals(0.0));
      expect(fixture.offset.z, equals(0.0));
    });

    test('parses G55 with non-zero offsets', () {
      final result = parser.parseMessage(content: '[G55:10.500,-20.300,5.000]');
      expect(result.isSuccess, isTrue);
      final fixture = result.value as FixtureOffsetResult;
      expect(fixture.systemNumber, equals(1));
      expect(fixture.offset.x, closeTo(10.5, 0.001));
      expect(fixture.offset.y, closeTo(-20.3, 0.001));
      expect(fixture.offset.z, closeTo(5.0, 0.001));
    });

    test('parses G56 through G59', () {
      for (var i = 56; i <= 59; i++) {
        final result = parser.parseMessage(content: '[G$i:1.0,2.0,3.0]');
        expect(result.isSuccess, isTrue);
        final fixture = result.value as FixtureOffsetResult;
        expect(fixture.systemNumber, equals(i - 54));
      }
    });

    test('parses [G28:x,y,z] as fixture offset (home position)', () {
      final result = parser.parseMessage(content: '[G28:0.000,0.000,0.000]');
      expect(result.isSuccess, isTrue);
      final fixture = result.value as FixtureOffsetResult;
      expect(fixture.gCodeName, equals('G28'));
      expect(fixture.isWorkCoordinateSystem, isFalse);
    });

    test('parses [G30:x,y,z] as fixture offset (home position 2)', () {
      final result = parser.parseMessage(content: '[G30:0.000,0.000,0.000]');
      expect(result.isSuccess, isTrue);
      final fixture = result.value as FixtureOffsetResult;
      expect(fixture.gCodeName, equals('G30'));
    });

    test('parses [G92:x,y,z] as fixture offset (G92 offset)', () {
      final result = parser.parseMessage(content: '[G92:1.000,2.000,3.000]');
      expect(result.isSuccess, isTrue);
      final fixture = result.value as FixtureOffsetResult;
      expect(fixture.gCodeName, equals('G92'));
    });

    test('isWorkCoordinateSystem true only for G54-G59', () {
      final g54 =
          (parser.parseMessage(content: '[G54:0,0,0]').value
              as FixtureOffsetResult);
      final g59 =
          (parser.parseMessage(content: '[G59:0,0,0]').value
              as FixtureOffsetResult);
      final g28 =
          (parser.parseMessage(content: '[G28:0,0,0]').value
              as FixtureOffsetResult);
      final g92 =
          (parser.parseMessage(content: '[G92:0,0,0]').value
              as FixtureOffsetResult);

      expect(g54.isWorkCoordinateSystem, isTrue);
      expect(g59.isWorkCoordinateSystem, isTrue);
      expect(g28.isWorkCoordinateSystem, isFalse);
      expect(g92.isWorkCoordinateSystem, isFalse);
    });

    group('multi-axis (4+ values)', () {
      test('parses 4-axis G54 response (extra axis ignored)', () {
        final result = parser.parseMessage(
          content: '[G54:0.000,0.000,0.000,0.000]',
        );
        expect(result.isSuccess, isTrue);
        final fixture = result.value as FixtureOffsetResult;
        expect(fixture.systemNumber, equals(0));
        expect(fixture.offset.x, equals(0.0));
        expect(fixture.offset.y, equals(0.0));
        expect(fixture.offset.z, equals(0.0));
      });

      test('parses 4-axis G28 home position', () {
        final result = parser.parseMessage(
          content: '[G28:0.000,0.000,0.000,0.000]',
        );
        expect(result.isSuccess, isTrue);
        final fixture = result.value as FixtureOffsetResult;
        expect(fixture.gCodeName, equals('G28'));
        expect(fixture.isWorkCoordinateSystem, isFalse);
      });

      test('parses 4-axis G30 home position', () {
        final result = parser.parseMessage(
          content: '[G30:0.000,0.000,0.000,0.000]',
        );
        expect(result.isSuccess, isTrue);
        final fixture = result.value as FixtureOffsetResult;
        expect(fixture.gCodeName, equals('G30'));
      });

      test('parses G55 with non-zero 4-axis offsets', () {
        final result = parser.parseMessage(
          content: '[G55:10.500,-20.300,5.000,1.234]',
        );
        expect(result.isSuccess, isTrue);
        final fixture = result.value as FixtureOffsetResult;
        expect(fixture.systemNumber, equals(1));
        expect(fixture.offset.x, closeTo(10.5, 0.001));
        expect(fixture.offset.y, closeTo(-20.3, 0.001));
        expect(fixture.offset.z, closeTo(5.0, 0.001));
      });
    });

    // grblHAL prints the three extra systems as G59.1, G59.2, and G59.3
    // (gcode.c, gc_coord_system_to_str). Each is a slot of its own, so a
    // G59.3 value never stands in for G59.
    group('G59 sub-indices', () {
      test('keys G59.1 to G59.3 as systems 6 to 8', () {
        for (final (sub, system) in [(1, 6), (2, 7), (3, 8)]) {
          final result = parser.parseMessage(
            content: '[G59.$sub:1.0,2.0,3.0,0.0]',
          );
          expect(result.isSuccess, isTrue, reason: 'G59.$sub should parse');
          final fixture = result.value as FixtureOffsetResult;
          expect(fixture.gCodeNumber, equals(59));
          expect(fixture.subNumber, equals(sub));
          expect(fixture.systemNumber, equals(system));
          expect(fixture.gCodeName, equals('G59.$sub'));
          expect(fixture.isWorkCoordinateSystem, isTrue);
        }
      });

      test('keeps G59 itself as system 5', () {
        final fixture =
            parser.parseMessage(content: '[G59:1.0,2.0,3.0]').value
                as FixtureOffsetResult;
        expect(fixture.subNumber, isNull);
        expect(fixture.systemNumber, equals(5));
        expect(fixture.gCodeName, equals('G59'));
      });

      test('refuses a sub-index on any code but G59', () {
        expect(
          parser.parseMessage(content: '[G54.1:1.0,2.0,3.0]').value,
          isNot(isA<FixtureOffsetResult>()),
        );
      });
    });
  });
}
