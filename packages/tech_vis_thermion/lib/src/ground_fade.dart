import 'dart:math' as math;

import 'package:tech_vis/tech_vis.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart'
    show GroundPlaneElement;
import 'package:vector_math/vector_math_64.dart' as vm;

import 'filament_space.dart';

/// Returns the four corners of the quad the ground fill draws over
/// [element]'s patch, in the scene's declared space, counterclockwise from
/// the corner at the low end of both plane axes of [convention].
///
/// A disc's quad is its square bounds; the fill's fade, the grid's, rounds
/// it off.
List<vm.Vector3> groundFillCorners(
  GroundPlaneElement element,
  CoordinateConvention convention,
) {
  final (halfU, halfV) = _halfExtentsOf(element.patch);
  final axes = convention.planeAxes;
  final u = axes.u.unitVector * halfU;
  final v = axes.v.unitVector * halfV;
  final o = element.origin;
  return [o - u - v, o + u - v, o + u + v, o - u + v];
}

/// The half extents of [patch]'s bounds along the plane's two axes. A
/// disc's bounds are its square.
(double, double) _halfExtentsOf(GroundPatch patch) => switch (patch) {
  CircularGroundPatch(:final radius) => (radius, radius),
  RectangularGroundPatch(:final halfExtentU, :final halfExtentV) => (
    halfExtentU,
    halfExtentV,
  ),
};

/// The shader parameters of a ground plane's fade, in Filament world
/// coordinates, for the ground fade material the caller supplies.
///
/// The grid's line style and the fill under it share them, so the fill
/// fades out where the grid does. The radial fade is `tech_vis`'s
/// [GroundFade], measured within the plane along [u] and [v] from
/// [center] out to [radius]. The horizon fade measures how far a fragment
/// lies beyond [center] along the view, as its distance from the camera
/// less the camera's distance to [center], in units of [radius]. It fades
/// from [horizonStart] to [horizonEnd] of that measure, and an end at or
/// below the start turns it off.
class GroundFadeParameters {
  const GroundFadeParameters({
    required this.center,
    required this.u,
    required this.v,
    required this.radius,
    this.horizonStart = defaultHorizonStart,
    this.horizonEnd = defaultHorizonEnd,
  });

  /// The parameters of [fade], converted to Filament coordinates by
  /// [space].
  ///
  /// The shader fades a disc. A rectangle's fade reaches its longer half
  /// extent, the disc around it.
  factory GroundFadeParameters.of(GroundFade fade, FilamentSpace space) {
    final (halfU, halfV) = _halfExtentsOf(fade.patch);

    return GroundFadeParameters(
      center: space.point(fade.center),
      u: space.point(fade.u),
      v: space.point(fade.v),
      radius: math.max(halfU, halfV),
    );
  }

  /// The parameters of [element]'s grid: the fade that `tech_vis` reports
  /// for it, centered on its origin over its patch, in the plane of
  /// [space]'s convention.
  factory GroundFadeParameters.ofElement(
    GroundPlaneElement element,
    FilamentSpace space,
  ) {
    final axes = space.convention.planeAxes;

    return GroundFadeParameters.of(
      GroundFade(
        center: element.origin,
        u: axes.u.unitVector,
        v: axes.v.unitVector,
        patch: element.patch,
      ),
      space,
    );
  }

  /// Where the horizon fade starts: at the depth of the patch center, so
  /// the half of the grid nearer the camera keeps the radial fade alone.
  static const defaultHorizonStart = 0.0;

  /// Where the horizon fade ends: one radius beyond the patch center, the
  /// far rim at a grazing view, where the radial fade also reaches zero.
  static const defaultHorizonEnd = 1.0;

  /// Center of the fade, in Filament world coordinates.
  final vm.Vector3 center;

  /// Unit axes of the ground plane, in Filament world coordinates.
  final vm.Vector3 u;
  final vm.Vector3 v;

  /// In-plane distance from [center] at which the grid has faded out, in
  /// world units.
  final double radius;

  /// Start of the horizon fade, in units of [radius] beyond [center].
  final double horizonStart;

  /// End of the horizon fade, in units of [radius] beyond [center].
  final double horizonEnd;

  /// The values by the parameter names the ground fade material declares,
  /// one to four floats each.
  Map<String, List<double>> get values => {
    'fadeCenter': [center.x, center.y, center.z],
    'fadeU': [u.x, u.y, u.z],
    'fadeV': [v.x, v.y, v.z],
    'fadeRadius': [radius],
    'horizonFade': [horizonStart, horizonEnd],
  };
}
