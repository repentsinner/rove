import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:test/test.dart';

/// @spec §spec:connection-lifecycle — TLO offset parser for $# response
void main() {
  late GrblMessageParser parser;

  setUp(() {
    parser = GrblMessageParser(GrblRealtimeReportParser());
  });

  group('TLO offset parsing', () {
    test('parses [TLO:0.000] as zero offset', () {
      final result = parser.parseMessage(content: '[TLO:0.000]');
      expect(result.isSuccess, isTrue);
      expect(result.value, isA<TloOffsetResult>());

      final tlo = result.value as TloOffsetResult;
      expect(tlo.offset, equals(0.0));
    });

    test('parses positive TLO value', () {
      final result = parser.parseMessage(content: '[TLO:25.400]');
      expect(result.isSuccess, isTrue);
      final tlo = result.value as TloOffsetResult;
      expect(tlo.offset, closeTo(25.4, 0.001));
    });

    test('parses negative TLO value', () {
      final result = parser.parseMessage(content: '[TLO:-12.500]');
      expect(result.isSuccess, isTrue);
      final tlo = result.value as TloOffsetResult;
      expect(tlo.offset, closeTo(-12.5, 0.001));
    });

    test('result type is tloOffsetReceived', () {
      final result = parser.parseMessage(content: '[TLO:1.0]');
      expect(result.isSuccess, isTrue);
      expect(
        result.value.type,
        equals(GrblMessageResultType.tloOffsetReceived),
      );
    });

    test('preserves raw string', () {
      const raw = '[TLO:5.678]';
      final result = parser.parseMessage(content: raw);
      expect(result.isSuccess, isTrue);
      expect(result.value.rawString, equals(raw));
    });

    // grblHAL writes one value per axis unless the build sets
    // TOOL_LENGTH_OFFSET_AXIS (`report.c`, `report_tool_offsets`). Rove
    // takes the Z offset, the one its tool length consumers use.
    group('the per-axis form', () {
      test('gives the Z offset of three values', () {
        final result = parser.parseMessage(content: '[TLO:0.000,0.000,25.400]');
        expect((result.value as TloOffsetResult).offset, closeTo(25.4, 0.001));
      });

      test('ignores the X and Y offsets', () {
        final result = parser.parseMessage(content: '[TLO:1.000,2.000,0.000]');
        expect((result.value as TloOffsetResult).offset, 0.0);
      });

      test('gives the Z offset of a machine with more axes', () {
        final result = parser.parseMessage(
          content: '[TLO:0.000,0.000,-12.500,0.000,0.000]',
        );
        expect((result.value as TloOffsetResult).offset, closeTo(-12.5, 0.001));
      });
    });

    for (final line in [
      '[TLO:]',
      '[TLO:1.000,2.000]',
      '[TLO:1.000,,3.000]',
      '[TLO:1.0.0]',
      '[TLO:1.000,2.000,3.000,]',
      '[TLO:abc]',
    ]) {
      test('does not read $line as a tool length offset', () {
        final result = parser.parseMessage(content: line);
        expect(result.isSuccess && result.value is TloOffsetResult, isFalse);
      });
    }
  });
}
