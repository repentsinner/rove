import 'dart:math' as math;
import 'dart:typed_data';

import 'fluted_section.dart';
import 'profile_path.dart';
import 'profile_point.dart';
import 'revolution.dart' as rev;
import 'tool_mesh.dart';

/// Angles in the section table, over one flute pitch.
const int _sectionTexels = 2048;

/// Heights in the envelope table, over the cast span.
const int _envelopeTexels = 512;

/// How far beyond the envelope's largest radius the bound reaches, as a
/// fraction of it, so the envelope never grazes the surface a renderer
/// traces from.
const double _boundMargin = 0.02;

/// How far inside the narrowest rotation's surface the core stays, as a
/// fraction of its radius, so the sampled tables never put it outside.
const double _coreInset = 0.01;

/// Rows the core is revolved from over the cast span.
const int _coreRows = 96;

/// A fluted tool's material, for a renderer to ray-cast as the tool looks
/// spinning (§spec:spinning-tool).
///
/// At rotation `ρ`, a point at radius `r`, angle `θ` and height `z` lies in
/// the tool when `0 ≤ z ≤ castHeight` and
/// `r ≤ envelope(z) × (1 − fade(z) × (1 − s(θ − twist(z) − ρ)))`, where
/// `twist(z)` is `twistPerMm × min(z, twistTop)` and `fade(z)` falls from 1
/// at [runoutStart] to 0 at [runoutEnd] along a smoothstep.
class SpinningToolMesh {
  /// A closed cylinder from `z = 0` to [castHeight] of [boundRadius]: every
  /// point of the tool below [castHeight] lies inside it.
  final ToolMesh bound;

  /// The tool above [castHeight], closed by a disc there.
  final ToolMesh body;

  /// A closed solid over the cast span that every rotation fills: the
  /// envelope times `1 − fade(z) × (1 − min s)`, just inside. A renderer
  /// draws it opaque, so the cast's interior holds depth.
  final ToolMesh core;

  /// The section `s` at full depth at evenly spaced angles over one flute
  /// pitch, sampled at texel centers.
  final Float32List section;

  /// The slope `ds/dφ` of [section], per radian, at the same angles.
  final Float32List sectionSlope;

  /// The envelope radius, in mm, at evenly spaced heights over
  /// `[0, castHeight]`, sampled at texel centers.
  final Float32List envelope;

  final int fluteCount;

  /// Twist rate in radians per mm, signed by the helix hand.
  final double twistPerMm;

  /// Height the twist stops at, in mm.
  final double twistTop;

  /// Heights the runout fade starts and ends at, in mm.
  final double runoutStart;
  final double runoutEnd;

  /// Height above which the tool is the plain surface of revolution, in mm.
  final double castHeight;

  /// Radius of [bound], in mm.
  final double boundRadius;

  const SpinningToolMesh({
    required this.bound,
    required this.body,
    required this.core,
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
}

/// The spinning form of the tool whose revolved [profile] carries
/// [flutes], revolved at [radialSegments].
SpinningToolMesh buildSpinningTool(
  List<ProfilePoint> profile,
  FluteSweep flutes,
  int radialSegments,
) {
  final section = flutes.section;
  final castHeight = section.runoutEnd;
  final pitch = 2 * math.pi / section.fluteCount;

  final s = Float32List(_sectionTexels);
  final slope = Float32List(_sectionTexels);
  for (var q = 0; q < _sectionTexels; q++) {
    final phi = pitch * (q + 0.5) / _sectionTexels;
    s[q] = section.scale(phi, 0);
    slope[q] = section.slope(phi, 0, after: true);
  }

  final envelope = Float32List(_envelopeTexels);
  var widest = 0.0;
  for (var q = 0; q < _envelopeTexels; q++) {
    final radius = _envelopeAt(
      profile,
      castHeight * (q + 0.5) / _envelopeTexels,
    );
    envelope[q] = radius;
    widest = math.max(widest, radius);
  }
  widest = math.max(widest, _envelopeAt(profile, castHeight));
  final boundRadius = widest * (1 + _boundMargin);

  final boundPath = ProfilePath(0, 0)
    ..lineTo(boundRadius, 0)
    ..lineTo(boundRadius, castHeight)
    ..lineTo(0, castHeight);

  return SpinningToolMesh(
    bound: rev.revolve(boundPath.points, radialSegments),
    body: rev.revolve(_above(profile, castHeight), radialSegments),
    core: rev.revolve(
      _coreProfile(profile, section, s.reduce(math.min), castHeight),
      radialSegments,
    ),
    section: s,
    sectionSlope: slope,
    envelope: envelope,
    fluteCount: section.fluteCount,
    twistPerMm: flutes.twistPerMm,
    twistTop: flutes.twistTop,
    runoutStart: section.runoutStart,
    runoutEnd: section.runoutEnd,
    castHeight: castHeight,
    boundRadius: boundRadius,
  );
}

/// The profile of the solid every rotation fills, from the tip to
/// [castHeight]: the envelope times `1 − fade(z) × (1 − sectionMin)`, inset
/// by [_coreInset]. The core is hidden behind the cast wherever it is, so
/// its wall takes the radial normal.
List<ProfilePoint> _coreProfile(
  List<ProfilePoint> profile,
  FlutedSection section,
  double sectionMin,
  double castHeight,
) {
  double radiusAt(double z) =>
      (1 - _coreInset) *
      _envelopeAt(profile, z) *
      (1 - section.fade(z) * (1 - sectionMin));
  final bottom = radiusAt(0);
  return [
    if (bottom > profileEpsilon) ...[
      const ProfilePoint(
        radius: 0,
        height: 0,
        normalRadius: 0,
        normalHeight: -1,
      ),
      ProfilePoint(
        radius: bottom,
        height: 0,
        normalRadius: 0,
        normalHeight: -1,
      ),
    ],
    for (var q = 0; q <= _coreRows; q++)
      ProfilePoint(
        radius: radiusAt(castHeight * q / _coreRows),
        height: castHeight * q / _coreRows,
        normalRadius: 1,
        normalHeight: 0,
      ),
    ProfilePoint(
      radius: radiusAt(castHeight),
      height: castHeight,
      normalRadius: 0,
      normalHeight: 1,
    ),
    ProfilePoint(
      radius: 0,
      height: castHeight,
      normalRadius: 0,
      normalHeight: 1,
    ),
  ];
}

/// The outline's radius at height [z]: the farthest any wall of [profile]
/// spanning [z] reaches. Floors and ceilings span no height and count
/// only through the walls they join.
double _envelopeAt(List<ProfilePoint> profile, double z) {
  var radius = 0.0;
  for (var i = 1; i < profile.length; i++) {
    final a = profile[i - 1], b = profile[i];
    if ((b.height - a.height).abs() < profileEpsilon) continue;
    if (z < math.min(a.height, b.height) || z > math.max(a.height, b.height)) {
      continue;
    }
    final t = (z - a.height) / (b.height - a.height);
    radius = math.max(radius, a.radius + (b.radius - a.radius) * t);
  }
  return radius;
}

/// The part of [profile] above [z], starting on the wall that crosses
/// [z], so the revolution closes it there with a disc.
List<ProfilePoint> _above(List<ProfilePoint> profile, double z) {
  for (var i = 1; i < profile.length; i++) {
    final a = profile[i - 1], b = profile[i];
    if (a.height > z || b.height <= z) continue;
    final t = (z - a.height) / (b.height - a.height);
    var nr = a.normalRadius + (b.normalRadius - a.normalRadius) * t;
    var nz = a.normalHeight + (b.normalHeight - a.normalHeight) * t;
    final length = math.sqrt(nr * nr + nz * nz);
    nr /= length;
    nz /= length;
    return [
      ProfilePoint(
        radius: a.radius + (b.radius - a.radius) * t,
        height: z,
        normalRadius: nr,
        normalHeight: nz,
      ),
      ...profile.skip(i),
    ];
  }
  return const [];
}
