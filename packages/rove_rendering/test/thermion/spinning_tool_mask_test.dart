import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rove_rendering/src/thermion/spinning_tool_mask.dart';

/// A section table: one tooth, 0.5 deep, over [width] texels.
Float32List _section(int width) => Float32List.fromList([
  for (var q = 0; q < width; q++)
    0.75 + 0.25 * math.cos(2 * math.pi * (q + 0.5) / width),
]);

int _bits(
  ({Uint8List texels, int width, int height, double sectionMin}) m,
  int u,
  int level,
) {
  final at = (level * m.width + u) * 4;
  return m.texels[at] |
      m.texels[at + 1] << 8 |
      m.texels[at + 2] << 16 |
      m.texels[at + 3] << 24;
}

void main() {
  /// @spec §spec:tool-activity-glyphs — the spinning tool's inside mask
  group('insideMask', () {
    const width = 2048;
    final section = _section(width);
    final mask = insideMask(section);

    test('spans the section and the mask levels', () {
      expect(mask.width, width);
      expect(mask.height, spinningToolMaskLevels);
      expect(mask.sectionMin, closeTo(0.5, 1e-4));
    });

    test('sets every rotation at the lowest threshold', () {
      for (final u in [0, 500, 2047]) {
        expect(_bits(mask, u, 0), 0xFFFFFFFF);
      }
    });

    test('sets bit j where the section a j/32 pitch back reaches the '
        'threshold', () {
      const stride = width ~/ spinningToolAngles;
      for (final (u, level) in [(0, 128), (700, 40), (1900, 230)]) {
        final threshold = 0.5 + 0.5 * level / (spinningToolMaskLevels - 1);
        final bits = _bits(mask, u, level);
        for (var j = 0; j < spinningToolAngles; j++) {
          final inside = section[(u - j * stride) % width] >= threshold;
          expect(
            (bits >> j) & 1 == 1,
            inside,
            reason: 'u $u level $level j $j',
          );
        }
      }
    });

    test('builds once per section table', () {
      expect(identical(insideMask(section), mask), isTrue);
    });
  });
}
