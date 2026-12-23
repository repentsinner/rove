import 'dart:math' as math;
import 'dart:typed_data';

import 'mesh_budget.dart';
import 'profile_path.dart';
import 'profile_point.dart';
import 'tool_mesh.dart';

/// Vertices a `Uint16List` index buffer can address.
const int _maxIndexableVertices = 1 << 16;

/// Step for the numeric slopes of a [CrossSection], in radians or mm.
const double _slopeStep = 1e-6;

/// Angles closer than this, in radians, count as the same column.
const double _angleEpsilon = 1e-9;

/// Normals shorter than this before normalizing count as undefined.
const double _normalEpsilon = 1e-12;

/// A cross-section shape: the radius at each angle as a fraction of the
/// envelope radius.
///
/// [scale] shall return a value in `(0, 1]` for every angle, which keeps
/// the swept surface star-shaped about the axis. Slopes default to
/// numeric differences of [scale]; a section overrides them when it has
/// closed forms.
abstract class CrossSection {
  const CrossSection();

  /// The radius at angle [phi], in the section's own frame, and height
  /// [z], as a fraction of the envelope radius.
  double scale(double phi, double z);

  /// Angles, in `[0, 2π)`, where the section's slope jumps.
  ///
  /// The sweep places a pair of columns at each, one per side, so the
  /// faces on either side shade separately.
  List<double> get creases => const [];

  /// Angles, in `[0, 2π)`, that get a column of their own though the
  /// slope is continuous there, such as where a flat face meets a curve.
  ///
  /// Without one, the uniform columns on either side would cut the corner
  /// and misplace the face's end.
  List<double> get features => const [];

  /// The slope of [scale] with angle at [phi], from the side after [phi]
  /// when [after] is true and from the side before it otherwise.
  double slope(double phi, double z, {required bool after}) => after
      ? (scale(phi + _slopeStep, z) - scale(phi, z)) / _slopeStep
      : (scale(phi, z) - scale(phi - _slopeStep, z)) / _slopeStep;

  /// The slope of [scale] with height at [phi] and [z].
  double heightSlope(double phi, double z) =>
      (scale(phi, z + _slopeStep) - scale(phi, z - _slopeStep)) /
      (2 * _slopeStep);
}

/// The round section: every angle at the full envelope radius.
class CircleSection extends CrossSection {
  const CircleSection();

  @override
  double scale(double phi, double z) => 1;

  @override
  double slope(double phi, double z, {required bool after}) => 0;

  @override
  double heightSlope(double phi, double z) => 0;
}

/// One column of a swept mesh: its angle in the section's frame, and the
/// side its slope is taken from.
class _Column {
  final double phi;

  /// Whether the slope comes from the side after [phi]; null takes the
  /// mean of both sides, for a column off any crease.
  final bool? after;

  const _Column(this.phi, this.after);
}

/// The columns for [radialSegments] uniform angles, plus a pair at each of
/// [section]'s creases and one at each of its features, sorted by angle.
List<_Column> _columns(int radialSegments, CrossSection section) {
  final creases = [for (final c in section.creases) c % (2 * math.pi)];
  final features = [for (final f in section.features) f % (2 * math.pi)];
  bool taken(double phi) =>
      [...creases, ...features].any((c) => (phi - c).abs() < _angleEpsilon);

  return [
    for (var k = 0; k < radialSegments; k++)
      if (!taken(2 * math.pi * k / radialSegments))
        _Column(2 * math.pi * k / radialSegments, null),
    for (final c in creases) ...[_Column(c, false), _Column(c, true)],
    for (final f in features) _Column(f, null),
  ]..sort((a, b) {
    final byAngle = a.phi.compareTo(b.phi);
    if (byAngle != 0) return byAngle;
    // At a crease, the side before it comes first.
    return (a.after ?? false ? 1 : 0) - (b.after ?? false ? 1 : 0);
  });
}

/// [profile] with rows added wherever consecutive rows twist apart by
/// more than one column's angle.
///
/// A quad that spans more twist than that is far from planar, and its
/// triangles stop describing the surface. Added rows interpolate position
/// and normal along the segment they divide.
List<ProfilePoint> _refineForTwist(
  List<ProfilePoint> profile,
  int radialSegments,
  double twistPerMm,
  double twistTop,
) {
  if (twistPerMm == 0) return profile;
  final maxStep = 2 * math.pi / radialSegments / twistPerMm.abs();
  final refined = <ProfilePoint>[profile.first];
  for (var i = 1; i < profile.length; i++) {
    final a = profile[i - 1];
    final b = profile[i];
    final low = math.min(a.height, b.height);
    final high = math.max(a.height, b.height);
    if (low < twistTop && twistTop < high) {
      // Only the part below the twist top turns, so split the segment
      // there and refine that part alone.
      final top = _along(a, b, (twistTop - a.height) / (b.height - a.height));
      _addRefined(refined, a, top, maxStep);
      _addRefined(refined, top, b, maxStep);
    } else if (high <= twistTop) {
      _addRefined(refined, a, b, maxStep);
    } else {
      refined.add(b);
    }
  }
  return refined;
}

/// Adds to [rows] the points that divide [a] to [b] into steps of at most
/// [maxStep] in height, then [b] itself.
void _addRefined(
  List<ProfilePoint> rows,
  ProfilePoint a,
  ProfilePoint b,
  double maxStep,
) {
  final steps = ((b.height - a.height).abs() / maxStep).ceil();
  for (var k = 1; k < steps; k++) {
    rows.add(_along(a, b, k / steps));
  }
  rows.add(b);
}

/// The point a fraction [t] of the way from [a] to [b], its normal
/// interpolated and renormalized.
ProfilePoint _along(ProfilePoint a, ProfilePoint b, double t) {
  final nr = a.normalRadius + (b.normalRadius - a.normalRadius) * t;
  final nz = a.normalHeight + (b.normalHeight - a.normalHeight) * t;
  final length = math.sqrt(nr * nr + nz * nz);
  return ProfilePoint(
    radius: a.radius + (b.radius - a.radius) * t,
    height: a.height + (b.height - a.height) * t,
    normalRadius: length > _normalEpsilon ? nr / length : a.normalRadius,
    normalHeight: length > _normalEpsilon ? nz / length : a.normalHeight,
  );
}

/// Vertex and triangle counts of [profile] swept with [section],
/// [twistPerMm] and [twistTop].
///
/// Each crease adds a column to each side of its angle and each feature
/// adds one at its angle, replacing any uniform column that falls there,
/// and twist adds rows (see [sweep]).
MeshBudget computeSweptBudget(
  List<ProfilePoint> profile, {
  required int radialSegments,
  CrossSection section = const CircleSection(),
  double twistPerMm = 0,
  double twistTop = double.infinity,
}) {
  final rows = _refineForTwist(
    profile,
    radialSegments,
    twistPerMm,
    twistTop,
  ).length;
  final columns = _columns(radialSegments, section).length;
  return MeshBudget(
    vertexCount: rows * columns,
    triangleCount: (rows - 1) * columns * 2,
  );
}

/// Sweep [section] along [profile], twisting it by [twistPerMm] radians
/// per mm of height up to [twistTop], into a closed triangle mesh.
///
/// Above [twistTop] the section holds the angle it reached there, so a
/// round shank above the flutes needs no twist rows.
///
/// The radius at angle `θ` and height `z` is the profile radius times
/// `section.scale(θ − twist(z), z)`. Normals follow analytically from the
/// profile normal and the section's slopes, so hard edges in the profile
/// stay hard, a crease shades each side separately, and a circle section
/// reproduces the plain revolution exactly. Under twist, rows are added so
/// that consecutive rows turn by at most one column's angle.
///
/// [profile] shall start and end on the axis, closing the mesh with
/// degenerate fans rather than separate caps. Throws [ArgumentError] when
/// it does not, or when the mesh needs more vertices than a 16-bit index
/// buffer can address.
ToolMesh sweep(
  List<ProfilePoint> profile, {
  required int radialSegments,
  CrossSection section = const CircleSection(),
  double twistPerMm = 0,
  double twistTop = double.infinity,
}) {
  if (profile.length < 2 ||
      profile.first.radius > profileEpsilon ||
      profile.last.radius > profileEpsilon) {
    throw ArgumentError.value(
      profile,
      'profile',
      'must start and end on the axis',
    );
  }
  final columns = _columns(radialSegments, section);
  final rows = _refineForTwist(profile, radialSegments, twistPerMm, twistTop);
  final budget = computeSweptBudget(
    profile,
    radialSegments: radialSegments,
    section: section,
    twistPerMm: twistPerMm,
    twistTop: twistTop,
  );
  if (budget.vertexCount > _maxIndexableVertices) {
    throw ArgumentError.value(
      radialSegments,
      'radialSegments',
      'needs ${budget.vertexCount} vertices; a 16-bit index buffer '
          'addresses at most $_maxIndexableVertices',
    );
  }

  final positions = Float32List(budget.vertexCount * 3);
  final normals = Float32List(budget.vertexCount * 3);
  final indices = Uint16List(budget.triangleCount * 3);

  var vi = 0;
  for (final point in rows) {
    final z = point.height;
    final twistRate = z < twistTop ? twistPerMm : 0.0;
    for (final column in columns) {
      final phi = column.phi;
      final theta = phi + twistPerMm * math.min(z, twistTop);
      final cosT = math.cos(theta);
      final sinT = math.sin(theta);
      final s = section.scale(phi, z);
      final r = point.radius * s;

      final dsdPhi = switch (column.after) {
        null =>
          (section.slope(phi, z, after: true) +
                  section.slope(phi, z, after: false)) /
              2,
        final after => section.slope(phi, z, after: after),
      };
      final dsdZ = section.heightSlope(phi, z);

      // The surface normal in the local (radial, tangential, axial) frame,
      // from the cross product of the angular and profile tangents with
      // the profile tangent taken as (−normalHeight, normalRadius).
      final nr = point.normalRadius;
      final nz = point.normalHeight;
      final localR = s * nr;
      final localT = -dsdPhi * nr;
      final localZ =
          s * (nz * s - point.radius * nr * (dsdZ - dsdPhi * twistRate));

      var nx = localR * cosT - localT * sinT;
      var ny = localR * sinT + localT * cosT;
      var nzWorld = localZ;
      final length = math.sqrt(nx * nx + ny * ny + nzWorld * nzWorld);
      if (length > _normalEpsilon) {
        nx /= length;
        ny /= length;
        nzWorld /= length;
      } else {
        nx = nr * cosT;
        ny = nr * sinT;
        nzWorld = nz;
      }

      positions[vi] = r * cosT;
      positions[vi + 1] = r * sinT;
      positions[vi + 2] = z;
      normals[vi] = nx;
      normals[vi + 1] = ny;
      normals[vi + 2] = nzWorld;
      vi += 3;
    }
  }

  final ringSize = columns.length;
  var ii = 0;
  for (var row = 0; row < rows.length - 1; row++) {
    final ring = row * ringSize;
    final nextRing = ring + ringSize;
    for (var col = 0; col < ringSize; col++) {
      final nextCol = (col + 1) % ringSize;
      final a = ring + col;
      final b = ring + nextCol;
      final c = nextRing + nextCol;
      final d = nextRing + col;
      // Two triangles per quad, CCW viewed from outside.
      indices[ii++] = a;
      indices[ii++] = b;
      indices[ii++] = d;
      indices[ii++] = b;
      indices[ii++] = c;
      indices[ii++] = d;
    }
  }

  return ToolMesh(positions: positions, normals: normals, indices: indices);
}
