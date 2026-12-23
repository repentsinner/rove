import 'dart:typed_data';

/// What the renderer ray-casts a spinning tool's fluted length from: the
/// tool's occupancy at any rotation (§spec:tool-activity-glyphs "Spinning
/// tool").
///
/// At rotation `ρ`, a point at radius `r`, angle `θ` and height `z` in tool
/// coordinates lies in the tool when `0 ≤ z ≤ castHeight` and
/// `r ≤ envelope(z) × (1 − fade(z) × (1 − s(θ − twist(z) − ρ)))`, with
/// `twist(z) = twistPerMm × min(z, twistTop)` and `fade(z)` a smoothstep
/// from 1 at [runoutStart] to 0 at [runoutEnd].
final class SpinningToolShading {
  const SpinningToolShading({
    required this.section,
    required this.sectionSlope,
    required this.envelope,
    required this.fluteCount,
    required this.twistPerMm,
    required this.twistTop,
    required this.runoutStart,
    required this.runoutEnd,
    required this.castHeight,
    required this.boundRadius,
  });

  /// The section `s` at full depth over one flute pitch, and its slope per
  /// radian, at texel centers.
  final Float32List section;
  final Float32List sectionSlope;

  /// The envelope radius in mm over `[0, castHeight]`, at texel centers.
  final Float32List envelope;

  final int fluteCount;

  /// Twist rate in radians per mm, and the height it stops at, in mm.
  final double twistPerMm;
  final double twistTop;

  /// Heights the runout fade starts and ends at, in mm.
  final double runoutStart;
  final double runoutEnd;

  /// Height the cast reaches, in mm; the tool above it is an ordinary mesh.
  final double castHeight;

  /// Radius of the bound the cast traces from, in mm.
  final double boundRadius;
}
