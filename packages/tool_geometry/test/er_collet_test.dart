import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:tool_geometry/tool_geometry.dart';

/// Tolerance for comparing collet dimensions, in mm.
const _tolerance = 1e-9;

/// The collet's 8° setting angle, its taper's half-angle.
final _taper = math.tan(8 * math.pi / 180);

/// ISO 15488:2003 collets, form A: size, front face `d5`, largest diameter
/// `d6`, maximum length `l1`, and the recess `l9` of its face in the nut.
const _collets = [
  (size: 11, d5: 9.5, d6: 11.6, l1: 18.0, l9: 3.1),
  (size: 16, d5: 13.8, d6: 17.1, l1: 27.5, l9: 4.7),
  (size: 20, d5: 17.4, d6: 21.1, l1: 31.5, l9: 5.5),
  (size: 25, d5: 22.0, d6: 26.1, l1: 34.0, l9: 5.7),
  (size: 32, d5: 29.2, d6: 33.1, l1: 40.0, l9: 6.2),
  (size: 40, d5: 36.2, d6: 41.1, l1: 46.0, l9: 7.7),
];

double _length(HolderDefinition shape) =>
    shape.segments.fold(0.0, (sum, s) => sum + s.height);

void main() {
  for (final row in _collets) {
    group('ER${row.size} collet', () {
      final collet = ErCollet.forSize(row.size);

      test('is l1 long, recessed l9 into the nut', () {
        expect(_length(collet.shape), closeTo(row.l1, _tolerance));
        expect(collet.recess, closeTo(row.l9, _tolerance));
      });

      test('rises from its face d5 to d6, then tapers at 8°', () {
        final [cone, taper] = collet.shape.segments;

        expect(cone.lowerDiameter, closeTo(row.d5, _tolerance));
        expect(cone.upperDiameter, closeTo(row.d6, _tolerance));
        expect(taper.lowerDiameter, closeTo(row.d6, _tolerance));
        expect(
          taper.upperDiameter,
          closeTo(row.d6 - 2 * taper.height * _taper, _tolerance),
        );
      });
    });
  }

  test("ER8 scales ER11's collet by 8/11", () {
    final er8 = ErCollet.forSize(8);
    final er11 = ErCollet.forSize(11);

    expect(_length(er8.shape), closeTo(_length(er11.shape) * 8 / 11, 1e-9));
    expect(er8.recess, closeTo(er11.recess * 8 / 11, 1e-9));
  });

  test('a size without a collet throws', () {
    expect(() => ErCollet.forSize(12), throwsArgumentError);
  });

  test('every catalog nut takes the collet of its size', () {
    for (final size in [11, 16, 20, 25, 32, 40]) {
      expect(DefaultHolders.standard(size).holder.colletSize, size);
    }
    for (final size in [8, 11, 16, 20, 25]) {
      expect(DefaultHolders.mini(size).holder.colletSize, size);
    }
  });

  test("a holder's collet size survives its visible part", () {
    const holder = HolderDefinition(
      segments: [
        HolderSegment(height: 20, lowerDiameter: 30, upperDiameter: 30),
      ],
      gaugeLength: 8,
      colletSize: 16,
    );

    expect(holder.belowGaugeLine().colletSize, 16);
    expect(holder.visiblePart().colletSize, 16);
  });
}
