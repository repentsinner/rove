import 'dart:ui' show Color;

import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:tech_vis_thermion/tech_vis_thermion.dart';
import 'package:thermion_flutter/thermion_flutter.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../visualizer_theme.dart';
import 'filament_space.dart';
import 'scene_line_data.dart';
import 'tool_indicator_material_service.dart';

/// Asset keys of the ground grid's consumer style, which
/// `tools/compile-line-styles.sh` builds.
const LineStyleAssets groundGridStyleAssets = (
  body: 'assets/materials/ground_grid_body.filamat',
  edge: 'assets/materials/ground_grid_edge.filamat',
);

/// Asset key of the compiled `materials/ground_fill.mat`.
const groundFillMaterialAsset = 'assets/materials/ground_fill.filamat';

/// Returns a line service that fades ground grids in this app's ground grid
/// style.
SceneLineService cncSceneLines({LineRendererFactory? createRenderer}) =>
    SceneLineService(
      createRenderer: createRenderer,
      groundGridStyleAssets: groundGridStyleAssets,
    );

/// Returns a geometry worker that packs program lines with the CNC line
/// source, by their [LineCategory] or toolpath segment key.
GeometryWorker cncGeometryWorker() => GeometryWorker(pack: packSceneLines);

/// Fill light intensity, about 30% of the key light.
const _fillLightIntensity = 30000.0;

/// Rim light intensity, about 20% of the key light.
const _rimLightIntensity = 20000.0;

/// IBL asset path for ambient fill lighting.
const _iblAssetPath = 'assets/ibl/studio_small_09/studio_small_09_ibl.ktx';

/// IBL intensity — ambient fill for PBR reflections and shadow softening.
/// About 25% of the key light: enough for metallic surfaces to reflect the
/// environment while directional lights still dominate shading.
const _iblIntensity = 25000.0;

/// The CNC scene's lights, in Filament's Y-up space, which takes a CNC
/// direction (x, y, z) to (x, z, -y).
final cncLighting = ThermionLighting(
  lights: [
    // Key light: the operator's upper left, overhead. CNC source about
    // (-1, -1, +1), so the direction toward the scene is (1, 1, -1).
    DirectLight.sun(
      color: LinearColor.neutralWhite,
      direction: Vector3(1, -1, -1)..normalize(),
    ),
    // Fill light: the operator's upper right, slightly elevated, no
    // shadows. CNC source about (1, -1, +0.5).
    DirectLight.sun(
      color: LinearColor.neutralWhite,
      intensity: _fillLightIntensity,
      castShadows: false,
      direction: Vector3(-1, -0.5, -1)..normalize(),
    ),
    // Rim light: behind the machine (+Y in CNC) and above, for subtle edge
    // definition. CNC source about (0, 1, +0.5).
    DirectLight.sun(
      color: LinearColor.neutralWhite,
      intensity: _rimLightIntensity,
      castShadows: false,
      direction: Vector3(0, -0.5, 1)..normalize(),
    ),
  ],
  iblAsset: _iblAssetPath,
  iblIntensity: _iblIntensity,
);

/// Returns how the Thermion renderer draws a CNC scene: in machine
/// coordinates ([cncFilamentSpace]) under [cncLighting], with ground grids
/// and dimensions in their [LineCategory] keys and their labels set by
/// [labelText].
ThermionSceneSetup cncSceneSetup(LabelTextResolver labelText) =>
    ThermionSceneSetup(
      space: cncFilamentSpace,
      lighting: cncLighting,
      // 100 mm behind the default target until the first camera state.
      initialCamera: CameraBasis(
        position: vm.Vector3(100, 100, 80),
        forward: vm.Vector3(0, 1, 0),
        right: vm.Vector3(1, 0, 0),
        up: vm.Vector3(0, 0, 1),
      ),
      initialTarget: vm.Vector3(100, 200, 80),
      dimensionKey: LineCategory.dimension,
      calloutBorderWidth: VisualizerTheme.calloutBorderLineWidth,
      groundLabelText: labelText.forLabel(.groundLabel),
      dimensionLabelText: labelText.forLabel(.dimensionLabel),
    );

/// Steel grey of the tool indicator: a bright silver-grey base.
const _toolColor = Color(0xFF_E0_E4_E8);

/// Metallic factor of the tool indicator. High metallic surfaces rely on
/// environment reflections; with low IBL intensity the diffuse component
/// dominates, so it stays at 0.7 to keep the tool visible under
/// directional lighting.
const _toolMetallic = 0.7;

/// Roughness of the tool indicator.
const _toolRoughness = 0.35;

/// Returns a converter that draws a CNC scene: in machine coordinates
/// ([cncFilamentSpace]), lines packed by their [LineCategory], meshes in
/// the tool indicator material, and ground grid lines faded with their
/// fill, which draws through [groundFillMaterialService]. [styles]
/// defaults to the classic theme.
ThermionObjectConverter cncObjectConverter(
  SceneLineService lines,
  ToolIndicatorMaterialService toolIndicatorMaterials, {
  required BillboardRasterizer rasterizer,
  required GroundFillMaterialService groundFillMaterialService,
  SceneStyleResolver? styles,
  BillboardMaterialService? billboardMaterialService,
}) => ThermionObjectConverter(
  lines,
  space: cncFilamentSpace,
  rasterizer: rasterizer,
  styles: styles ?? VisualizerTheme.createTheme(.classic),
  packLines: packSceneLines,
  meshMaterial: (category, {opacity = 1.0}) => _toolIndicatorMaterial(
    toolIndicatorMaterials,
    category,
    opacity: opacity,
  ),
  shadedMeshMaterial: (category, shading) async => switch (shading) {
    SpinningToolShading() => toolIndicatorMaterials.createSpinningInstance(
      shading,
      category: category,
      color: _toolColor,
      lights: spinningToolLights,
      metallic: _toolMetallic,
      roughness: _toolRoughness,
      lightScale: cncLighting.lights.first.intensity * filamentDefaultExposure,
      environmentScale: cncLighting.iblIntensity * filamentDefaultExposure,
    ),
    _ => null,
  },
  groundFillMaterialService: groundFillMaterialService,
  billboardMaterialService: billboardMaterialService,
);

/// The exposure of Filament's default camera, which the scene keeps: f/16,
/// 1/125 s, ISO 100. Lit materials see each light's intensity times this,
/// so the spinning tool's material, which lights itself, scales by it too.
const filamentDefaultExposure =
    1 / (_exposureCalibration * _aperture * _aperture / _shutterSeconds);

/// Filament's exposure calibration constant, and its default camera's
/// aperture (f-number) and shutter time. At ISO 100 the sensitivity term
/// is 1.
const _exposureCalibration = 1.2;
const _aperture = 16.0;
const _shutterSeconds = 1 / 125;

/// Toward each of [cncLighting]'s key, fill and rim lights, in tool
/// coordinates, scaled by its intensity over the key light's, for the
/// spinning tool's material, which lights itself.
final ToolLights spinningToolLights = () {
  final [key, fill, rim] = cncLighting.lights;
  vm.Vector3 toward(DirectLight light) =>
      cncFilamentSpace.fromFilament(-light.direction).normalized() *
      (light.intensity / key.intensity);
  return (key: toward(key), fill: toward(fill), rim: toward(rim));
}();

/// The tool indicator's lit steel-grey instance for [category] at
/// [opacity], or an unlit one in the same grey until the lit material has
/// loaded.
///
/// Below full opacity the lit instance is translucent, so a holder shows
/// the tool and toolpath behind it.
Future<MaterialInstance<dynamic>?> _toolIndicatorMaterial(
  ToolIndicatorMaterialService materials,
  String category, {
  required double opacity,
}) {
  if (opacity < 1.0) {
    return materials.createTranslucentInstance(
      _toolColor,
      category: category,
      opacity: opacity,
      metallic: _toolMetallic,
      roughness: _toolRoughness,
    );
  }
  return materials.isInitialized
      ? materials.createInstance(
          _toolColor,
          category: category,
          metallic: _toolMetallic,
          roughness: _toolRoughness,
        )
      : ThermionPrimitives.unlitMaterial(
          SceneColor(_toolColor.r, _toolColor.g, _toolColor.b, _toolColor.a),
        );
}
