import 'package:tech_lines/tech_lines.dart' show AssetLoader;
import 'package:tech_vis/tech_vis.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'billboard_material_service.dart';
import 'billboard_rasterizer.dart';
import 'filament_space.dart';
import 'line_packing.dart';
import 'scene_line_service.dart';
import 'thermion_object_converter.dart';

/// Builds and recolors the lines of a category's [ProgramLinesElement],
/// keyed by the category, such as on a background isolate
/// (§spec:off-isolate-geometry).
abstract interface class ProgramLineBuilder {
  /// Builds and packs [lines] for the category [key], or returns null when
  /// a newer request for [key], its release or disposal superseded it.
  Future<List<PackedLineBatch>?> build(
    String key,
    ProgramLinesElement<Object?, Object?> lines,
  );

  /// Returns the colors of [lines] for the category [key], packed as their
  /// last build was, or null when superseded as [build] is.
  Future<List<LineBatchColors>?> recolor(
    String key,
    ProgramLinesElement<Object?, Object?> lines,
  );

  /// Forgets the program of the category [key].
  void release(String key);

  /// Stops building and releases every program.
  Future<void> dispose();
}

/// Material instances a renderer tracks by category and releases with the
/// category's geometry.
abstract interface class CategoryMaterials {
  /// Loads the material through [loadAsset].
  Future<void> initialize(AssetLoader loadAsset);

  /// Destroys the instances made for [category], whose geometry is gone.
  Future<void> destroyCategoryInstances(String category);

  /// Forgets the instances made for [category] without destroying them,
  /// because geometry that may still use them survived. Disposal destroys
  /// them.
  void clearCategoryInstances(String category);

  /// Destroys every instance and the material.
  Future<void> dispose();
}

/// The services a [ThermionSceneRenderer] draws through.
final class ThermionSceneServices {
  const ThermionSceneServices({
    required this.converter,
    required this.lines,
    required this.meshMaterials,
    required this.groundFills,
    required this.billboardMaterials,
    required this.rasterizer,
    required this.programLines,
  });

  /// Converts each category's elements to Filament geometry. It draws
  /// through the services below.
  final ThermionObjectConverter converter;

  /// Draws every line, and holds each category's progress.
  final SceneLineService lines;

  /// The material of the meshes the converter draws.
  final CategoryMaterials meshMaterials;

  /// The material of ground fills.
  final CategoryMaterials groundFills;

  /// The material of billboards.
  final BillboardMaterialService billboardMaterials;

  /// Turns label content into pixels, for a live callout's in-place redraw.
  final BillboardRasterizer rasterizer;

  /// Builds each category's program lines.
  final ProgramLineBuilder programLines;
}

/// The lights of a scene, in Filament's space.
final class ThermionLighting {
  const ThermionLighting({
    required this.lights,
    this.iblAsset,
    this.iblIntensity = 0,
  });

  /// The direct lights, added in order.
  final List<DirectLight> lights;

  /// Path of the image-based light, or null for none.
  final String? iblAsset;

  /// Intensity of the image-based light.
  final double iblIntensity;
}

/// What a [ThermionSceneRenderer] takes from the scene it draws: its
/// space, lights and first camera, and the keys and text of the measurement
/// chrome it composes itself.
final class ThermionSceneSetup {
  ThermionSceneSetup({
    required this.space,
    required this.lighting,
    required this.initialCamera,
    required this.initialTarget,
    required this.dimensionKey,
    required this.calloutBorderWidth,
    required this.groundLabelText,
    required this.dimensionLabelText,
  });

  /// The mapping from the scene's convention to Filament.
  final FilamentSpace space;

  /// The scene's lights.
  final ThermionLighting lighting;

  /// The camera until the first camera state arrives.
  final CameraBasis initialCamera;

  /// The point the camera looks at until the first camera state arrives.
  final vm.Vector3 initialTarget;

  /// The key dimension lines draw in.
  final Object? dimensionKey;

  /// Line width of a callout's border, in pixels.
  final double calloutBorderWidth;

  /// Sets ground grid labels.
  final TextResolver groundLabelText;

  /// Sets dimension values.
  final TextResolver dimensionLabelText;
}
