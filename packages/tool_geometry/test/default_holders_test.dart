import 'dart:convert';
import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:tool_geometry/tool_geometry.dart';

/// Tolerance for comparing catalog dimensions, in mm.
const _tolerance = 1e-9;

/// Standard nuts from ISO 15488:2003: size, nut diameter `d9`, nut length
/// `l8`, front bore `d10`, collet recess `l9`, collet length `l1`, and
/// pocket depth `l7`.
const _standard = [
  (size: 11, d9: 19.0, l8: 11.3, d10: 12.1, l9: 3.1, l1: 18.0, l7: 17.0),
  (size: 16, d9: 32.0, l8: 17.5, d10: 17.71, l9: 4.7, l1: 27.5, l7: 22.0),
  (size: 20, d9: 35.0, l8: 19.0, d10: 21.76, l9: 5.5, l1: 31.5, l7: 26.5),
  (size: 25, d9: 42.0, l8: 20.0, d10: 26.64, l9: 5.7, l1: 34.0, l7: 29.0),
  (size: 32, d9: 50.0, l8: 22.5, d10: 33.57, l9: 6.2, l1: 40.0, l7: 34.0),
  (size: 40, d9: 63.0, l8: 25.5, d10: 41.86, l9: 7.7, l1: 46.0, l7: 38.0),
];

/// Mini nuts from a maker's published table: size, diameter, length.
const _mini = [
  (size: 8, diameter: 12.0, length: 11.0),
  (size: 11, diameter: 16.0, length: 12.0),
  (size: 16, diameter: 22.0, length: 18.0),
  (size: 20, diameter: 28.0, length: 19.5),
  (size: 25, diameter: 35.0, length: 21.0),
];

/// Size ratio that derives ER8's fitting dimensions from ER11's.
const _er8Scale = 8 / 11;

double _largestDiameter(HolderDefinition holder) => holder.segments
    .expand((s) => [s.lowerDiameter, s.upperDiameter])
    .reduce(math.max);

double _length(HolderDefinition holder) =>
    holder.segments.fold(0.0, (sum, s) => sum + s.height);

void main() {
  group('standard ER nuts', () {
    for (final row in _standard) {
      final holder = DefaultHolders.standard(row.size).holder;

      test('ER${row.size} matches ISO 15488:2003', () {
        expect(_largestDiameter(holder), closeTo(row.d9, _tolerance));
        expect(_length(holder), closeTo(row.l8, _tolerance));
        expect(holder.bore!.diameter, closeTo(row.d10, _tolerance));
        expect(holder.bore!.depth, closeTo(row.l9, _tolerance));
      });

      test('ER${row.size} sets its gauge line at l1 − l7 + l9', () {
        expect(
          holder.gaugeLength,
          closeTo(row.l1 - row.l7 + row.l9, _tolerance),
        );
      });

      test('ER${row.size} keeps its body above the gauge line drawn', () {
        expect(holder.wrapsSpindleNose, isTrue);
      });
    }
  });

  group('mini ER nuts', () {
    for (final row in _mini) {
      final holder = DefaultHolders.mini(row.size).holder;

      test('ER${row.size} mini matches its table row', () {
        expect(_largestDiameter(holder), closeTo(row.diameter, _tolerance));
        expect(_length(holder), closeTo(row.length, _tolerance));
        expect(holder.wrapsSpindleNose, isTrue);
      });
    }

    test('a mini nut shares the standard nut fitting for its size', () {
      for (final size in [11, 16, 20, 25]) {
        final mini = DefaultHolders.mini(size).holder;
        final standard = DefaultHolders.standard(size).holder;

        expect(mini.gaugeLength, standard.gaugeLength, reason: 'ER$size');
        expect(mini.bore!.diameter, standard.bore!.diameter);
        expect(mini.bore!.depth, standard.bore!.depth);
      }
    });

    test("ER8 scales ER11's fitting by 8/11", () {
      final er8 = DefaultHolders.mini(8).holder;
      final er11 = DefaultHolders.standard(11).holder;

      expect(er8.gaugeLength, closeTo(er11.gaugeLength * _er8Scale, 1e-9));
      expect(er8.bore!.diameter, closeTo(12.1 * _er8Scale, 1e-9));
      expect(er8.bore!.depth, closeTo(3.1 * _er8Scale, 1e-9));
    });
  });

  group('catalog', () {
    test('holds six standard and five mini nuts', () {
      expect(DefaultHolders.entries, hasLength(11));
    });

    test('defaults to the ER16 mini nut', () {
      expect(DefaultHolders.defaultEntry.guid, DefaultHolders.mini(16).guid);
    });

    test("sets each nut's spindle nose to its thread diameter", () {
      const standard = {11: 14, 16: 22, 20: 25, 25: 32, 32: 40, 40: 50};
      const mini = {8: 10, 11: 13, 16: 19, 20: 24, 25: 30};
      for (final MapEntry(key: size, value: thread) in standard.entries) {
        expect(
          DefaultHolders.standard(size).holder.noseDiameter,
          thread,
          reason: 'ER$size',
        );
      }
      for (final MapEntry(key: size, value: thread) in mini.entries) {
        expect(
          DefaultHolders.mini(size).holder.noseDiameter,
          thread,
          reason: 'ER$size mini',
        );
      }
    });

    test('finds every entry by its guid', () {
      for (final entry in DefaultHolders.entries) {
        expect(DefaultHolders.byGuid(entry.guid), same(entry));
      }
      expect(DefaultHolders.byGuid('not-a-guid'), isNull);
    });

    test('no two built-in tools or holders share a guid', () {
      final guids = [
        for (final entry in DefaultHolders.entries) entry.guid,
        for (final entry in DefaultTools.entries) entry.guid,
      ];

      expect(guids.toSet(), hasLength(guids.length));
    });

    test('exports Fusion holder JSON that parses back to the catalog', () {
      final json =
          jsonDecode(DefaultHolders.fusionJson) as Map<String, dynamic>;
      final data = (json['data'] as List).cast<Map<String, dynamic>>();

      expect(data, hasLength(DefaultHolders.entries.length));
      for (final item in data) {
        expect(item['type'], 'holder');
        final entry = DefaultHolders.byGuid(item['guid'] as String)!;
        final parsed = HolderDefinition.fromFusionJson(item)!;

        expect(item['description'], entry.description);
        expect(parsed.gaugeLength, closeTo(entry.holder.gaugeLength, 1e-9));
        expect(parsed.segments, hasLength(entry.holder.segments.length));
        for (var i = 0; i < parsed.segments.length; i++) {
          final a = parsed.segments[i];
          final b = entry.holder.segments[i];
          expect(a.height, closeTo(b.height, 1e-9));
          expect(a.lowerDiameter, closeTo(b.lowerDiameter, 1e-9));
          expect(a.upperDiameter, closeTo(b.upperDiameter, 1e-9));
        }
      }
    });
  });
}
