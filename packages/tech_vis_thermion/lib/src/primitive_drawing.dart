import 'dart:math' show pow;

import 'package:tech_vis/tech_vis.dart'
    show MarkerPrimitive, QuadPrimitive, TriangleMesh;
import 'package:tech_vis_renderer/tech_vis_renderer.dart' show SceneColor;
import 'package:thermion_dart/thermion_dart.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'filament_space.dart';

/// sRGB-to-linear inflection point per IEC 61966-2-1.
///
/// Below this threshold the transfer function is linear; above it the
/// power-curve segment applies.
const double _srgbInflectionPoint = 0.04045;

/// Converts a single sRGB channel value (0.0-1.0) to linear RGB.
///
/// Uses the IEC 61966-2-1 standard (the sRGB specification):
/// - Below 0.04045: `linear = sRGB / 12.92`
/// - At or above 0.04045: `linear = ((sRGB + 0.055) / 1.055) ^ 2.4`
double srgbToLinear(double s) {
  return s <= _srgbInflectionPoint
      ? s / 12.92
      : pow((s + 0.055) / 1.055, 2.4).toDouble();
}

/// Converts [color]'s sRGB channels to linear RGB. Alpha is linear in both
/// spaces, so the caller reads it from [color] as it is.
@pragma('vm:prefer-inline')
(double r, double g, double b) linearRgbOf(SceneColor color) =>
    (srgbToLinear(color.r), srgbToLinear(color.g), srgbToLinear(color.b));

/// Draws `tech_vis` quads, markers and meshes as Filament geometry.
///
/// Geometry uploads in the space a [FilamentSpace] maps from. A quad's
/// corners convert to Filament as they upload. A marker's or a mesh's
/// vertices upload as `tech_vis` generated them, and the conversion goes
/// into its transform. Colors arrive in sRGB, as a style resolver gives
/// them, and Filament takes linear RGB.
abstract final class ThermionPrimitives {
  /// Opacity below which a primitive is treated as fully transparent and
  /// drawn as nothing.
  static const minVisibleOpacity = 0.001;

  /// The triangles of [quad], two through its four corners in [space]'s
  /// Filament coordinates, with the face normal at every corner.
  ///
  /// Filament's unlit material still requires the tangent and UV
  /// attributes, and given normals Thermion fills them in.
  static Geometry quadGeometry(QuadPrimitive quad, FilamentSpace space) {
    final [c0, c1, c2, c3] = [
      for (final corner in quad.corners) space.point(corner),
    ];
    final normal = (c1 - c0).cross(c2 - c0)..normalize();

    return Geometry(
      Float32List.fromList([
        ...[c0.x, c0.y, c0.z],
        ...[c1.x, c1.y, c1.z],
        ...[c2.x, c2.y, c2.z],
        ...[c3.x, c3.y, c3.z],
      ]),
      Uint16List.fromList(const [0, 1, 2, 0, 2, 3]),
      normals: Float32List.fromList([
        for (var i = 0; i < 4; i++) ...[normal.x, normal.y, normal.z],
      ]),
    );
  }

  /// The triangles of [mesh], uploaded as given, normals included.
  static Geometry meshGeometry(TriangleMesh mesh) => Geometry(
    Float32List.fromList(mesh.positions),
    Uint16List.fromList(mesh.indices),
    normals: Float32List.fromList(mesh.normals),
  );

  /// An unlit material instance in [color] at [opacity], or null when no
  /// [FilamentApp] is running.
  ///
  /// At full opacity the instance is opaque. Below it the instance blends
  /// at the color's alpha times [opacity], writes no depth, so it hides
  /// nothing behind it, and culls no face, so a face shows from both
  /// sides.
  static Future<MaterialInstance<dynamic>?> unlitMaterial(
    SceneColor color, {
    double opacity = 1.0,
  }) async {
    final filament = FilamentApp.instance;
    if (filament == null) return null;
    final translucent = opacity < 1.0;
    final material = translucent
        ? await filament.createUbershaderMaterialInstance(
            unlit: true,
            alphaMode: AlphaMode.BLEND,
          )
        : await filament.createUnlitMaterialInstance();
    final (r, g, b) = linearRgbOf(color);
    await material.setParameterFloat4(
      'baseColorFactor',
      r,
      g,
      b,
      translucent ? color.a * opacity : color.a,
    );
    if (translucent) {
      await material.setDepthWriteEnabled(false);
      await material.setCullingMode(CullingMode.NONE);
    }

    return material;
  }

  /// Draws [quad] in [color] as a filled face, in [space]'s Filament
  /// coordinates. Returns null when the quad is transparent or no material
  /// can be made.
  static Future<ThermionAsset<dynamic>?> drawQuad(
    ThermionViewer viewer,
    QuadPrimitive quad,
    SceneColor color, {
    required FilamentSpace space,
  }) async {
    if (quad.opacity < minVisibleOpacity) return null;
    final material = await unlitMaterial(color, opacity: quad.opacity);
    if (material == null) return null;

    return viewer.createGeometry(
      quadGeometry(quad, space),
      materialInstances: [material],
    );
  }

  /// Draws [marker]'s unit sphere in [color], at its position at unit
  /// scale. Returns null when the marker is transparent or no material can
  /// be made.
  ///
  /// Keeping the marker at its diameter in screen pixels is the caller's,
  /// with the transform `MarkerFactory.transform` returns each frame,
  /// converted by [space].
  static Future<ThermionAsset<dynamic>?> drawMarker(
    ThermionViewer viewer,
    MarkerPrimitive marker,
    SceneColor color, {
    required FilamentSpace space,
  }) async {
    if (marker.opacity < minVisibleOpacity) return null;
    final material = await unlitMaterial(color, opacity: marker.opacity);
    if (material == null) return null;

    final asset = await viewer.createGeometry(
      meshGeometry(marker.mesh),
      materialInstances: [material],
    );
    await asset.setTransform(
      space.transform(vm.Matrix4.translation(marker.position)),
    );

    return asset;
  }
}
