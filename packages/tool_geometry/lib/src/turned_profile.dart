import 'dart:math' as math;
import 'dart:typed_data';

/// One triangle mesh of a turned part: interleaved XYZ positions and the
/// triangle indices into them.
typedef TurnedPart = ({Float32List positions, Uint16List indices});

/// The outline of a stack of parts turned about the Z axis, such as a
/// tool in its holder: how far the stack reaches from the axis at each
/// height, and the heights it spans.
///
/// Measured from the parts' meshes, so any part a stack holds counts: a
/// collet whose tail stands above its nut, a taper holder, a spindle nose.
class TurnedProfile {
  TurnedProfile._(this.low, this.high, this._radii);

  /// The profile of [parts].
  ///
  /// Every triangle edge sweeps the heights between its ends, its distance
  /// from the axis running from one end's to the other's. The outline at
  /// a height is the farthest any edge reaches there, so an inner surface,
  /// such as a nut's bore, never pulls it in.
  factory TurnedProfile.of(Iterable<TurnedPart> parts) {
    var low = double.infinity;
    var high = double.negativeInfinity;
    for (final part in parts) {
      for (var i = _z; i < part.positions.length; i += _stride) {
        low = math.min(low, part.positions[i]);
        high = math.max(high, part.positions[i]);
      }
    }
    if (low > high) return TurnedProfile._(0, 0, Float64List(0));

    final radii = Float64List((high - low) ~/ resolution + 1);
    void sweep(Float32List p, int a, int b) {
      final za = p[a * _stride + _z];
      final zb = p[b * _stride + _z];
      final ra = _radiusOf(p, a);
      final rb = _radiusOf(p, b);
      final (z0, r0, z1, r1) = za <= zb ? (za, ra, zb, rb) : (zb, rb, za, ra);
      final first = (z0 - low) ~/ resolution;
      final last = math.min((z1 - low) ~/ resolution, radii.length - 1);
      for (var bin = first; bin <= last; bin++) {
        // The edge's farthest reach within the bin, at one of its ends.
        final binLow = math.max(low + bin * resolution, z0);
        final binHigh = math.min(low + (bin + 1) * resolution, z1);
        double at(double z) =>
            z1 == z0 ? math.max(r0, r1) : r0 + (r1 - r0) * (z - z0) / (z1 - z0);
        radii[bin] = math.max(radii[bin], math.max(at(binLow), at(binHigh)));
      }
    }

    for (final part in parts) {
      final indices = part.indices;
      for (var t = 0; t + 2 < indices.length; t += 3) {
        sweep(part.positions, indices[t], indices[t + 1]);
        sweep(part.positions, indices[t + 1], indices[t + 2]);
        sweep(part.positions, indices[t + 2], indices[t]);
      }
    }
    return TurnedProfile._(low, high, radii);
  }

  /// The height step the outline is measured at, in mm.
  static const resolution = 0.1;

  static const _stride = 3;
  static const _z = 2;

  static double _radiusOf(Float32List positions, int vertex) {
    final x = positions[vertex * _stride];
    final y = positions[vertex * _stride + 1];
    return math.sqrt(x * x + y * y);
  }

  final Float64List _radii;

  /// The lowest height any part reaches, in mm.
  final double low;

  /// The highest height any part reaches, in mm.
  final double high;

  /// The farthest any part reaches from the axis at [z], in mm, or 0 where
  /// no part stands.
  double radiusAt(double z) {
    if (z < low || z > high || _radii.isEmpty) return 0;
    final bin = (z - low) ~/ resolution;
    return bin < _radii.length ? _radii[bin] : 0;
  }
}
