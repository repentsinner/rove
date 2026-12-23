import 'dart:math' as math;
import 'dart:typed_data';

/// Rotations the spinning tool's material traces per pixel, one bit each
/// of a mask texel.
const spinningToolAngles = 32;

/// Depth thresholds the inside mask resolves, from the section's smallest
/// value to 1.
const spinningToolMaskLevels = 256;

/// Bits in a byte of the RGBA8 mask texel.
const _bitsPerByte = 8;

/// The inside mask of the spinning tool's material, which answers all
/// [spinningToolAngles] rotations at a point with one texture read
/// (§spec:tool-activity-glyphs "Spinning tool").
///
/// [section] is `s` over one flute pitch at texel centers. The mask is
/// [section]'s length wide and [spinningToolMaskLevels] high, RGBA8 with
/// the low byte in red. Bit `j` of texel `(u, level)` is set when
/// `s(u − j/32 of a pitch)` reaches the level's threshold, which runs from
/// [sectionMin] at level 0 to 1 at the top.
({Uint8List texels, int width, int height, double sectionMin}) insideMask(
  Float32List section,
) => _cache[section] ??= _build(section);

final _cache =
    Expando<({Uint8List texels, int width, int height, double sectionMin})>();

({Uint8List texels, int width, int height, double sectionMin}) _build(
  Float32List section,
) {
  final width = section.length;
  final sectionMin = section.reduce(math.min);
  final span = 1 - sectionMin;
  final stride = width ~/ spinningToolAngles;
  final texels = Uint8List(width * spinningToolMaskLevels * 4);
  final order = List<int>.generate(spinningToolAngles, (j) => j);
  for (var u = 0; u < width; u++) {
    double at(int j) => section[(u - j * stride) % width];
    // Rotations in rising order of their sample: as the threshold rises,
    // each drops out of the mask once it passes that rotation's sample.
    order.sort((a, b) => at(a).compareTo(at(b)));
    var bits = 0xFFFFFFFF;
    var next = 0;
    for (var level = 0; level < spinningToolMaskLevels; level++) {
      final threshold =
          sectionMin + span * level / (spinningToolMaskLevels - 1);
      while (next < spinningToolAngles && at(order[next]) < threshold) {
        bits &= ~(1 << order[next]);
        next++;
      }
      final texel = (level * width + u) * 4;
      for (var byte = 0; byte < 4; byte++) {
        texels[texel + byte] = (bits >> (byte * _bitsPerByte)) & 0xFF;
      }
    }
  }
  return (
    texels: texels,
    width: width,
    height: spinningToolMaskLevels,
    sectionMin: sectionMin,
  );
}
