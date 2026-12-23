import 'package:test/test.dart';
import 'package:tool_geometry/tool_geometry.dart';

void main() {
  group('HolderDefinition', () {
    group('fromFusionJson', () {
      test('parses holder with segments', () {
        final json = {
          'segments': [
            {'height': 20.0, 'lower-diameter': 10.0, 'upper-diameter': 30.0},
            {'height': 15.0, 'lower-diameter': 30.0, 'upper-diameter': 30.0},
          ],
        };

        final holder = HolderDefinition.fromFusionJson(json);

        expect(holder, isNotNull);
        expect(holder!.segments, hasLength(2));
        expect(holder.segments[0].height, 20.0);
        expect(holder.segments[0].lowerDiameter, 10.0);
        expect(holder.segments[0].upperDiameter, 30.0);
        expect(holder.segments[1].height, 15.0);
        expect(holder.segments[1].lowerDiameter, 30.0);
        expect(holder.segments[1].upperDiameter, 30.0);
      });

      test('returns null for null input', () {
        expect(HolderDefinition.fromFusionJson(null), isNull);
      });

      test('returns null for empty segments', () {
        final json = {'segments': <dynamic>[]};
        expect(HolderDefinition.fromFusionJson(json), isNull);
      });

      test('returns null for missing segments key', () {
        final json = <String, dynamic>{};
        expect(HolderDefinition.fromFusionJson(json), isNull);
      });
    });
  });
}
