import 'package:logging/logging.dart';
import 'package:tech_lines/tech_lines.dart'
    show ConsumerStyle, LineBatch, LineStyle;
import 'package:tech_vis/tech_vis.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'billboard_drawing.dart';
import 'billboard_material_service.dart';
import 'billboard_metadata.dart';
import 'billboard_rasterizer.dart';
import 'filament_space.dart';
import 'ground_fade.dart';
import 'ground_fill_material_service.dart';
import 'line_packing.dart';
import 'primitive_drawing.dart';
import 'scene_line_service.dart';

final _log = Logger('ThermionObjectConverter');

/// Returns the material instance a mesh of [category] draws in at
/// [opacity], or null when none can be made.
typedef MeshMaterialFactory =
    Future<MaterialInstance<dynamic>?> Function(
      String category, {
      double opacity,
    });

/// Returns the material instance a shaded mesh of [category] draws in,
/// made from its [shading], or null when none can be made.
typedef ShadedMeshMaterialFactory =
    Future<MaterialInstance<dynamic>?> Function(
      String category,
      Object shading,
    );

/// Converts a [SceneCategory] into Thermion geometry.
///
/// Draws each `tech_vis` primitive kind as the package's renderer guide
/// states: a line at a constant width in screen pixels, a quad as a filled
/// face, a billboard as rasterized content on a quad sized by its reported
/// content, a marker as the shared sphere mesh placed by a per-frame
/// transform, and a mesh as given. A callout's label and leader are placed
/// every frame by the caller, and a model is a glTF file.
///
/// Every primitive is in the scene's declared space, which the converter's
/// [FilamentSpace] maps to Filament; the conversion happens there alone.
class ThermionObjectConverter {
  final SceneLineService _lines;
  final FilamentSpace _space;
  final MeshMaterialFactory _meshMaterial;
  final ShadedMeshMaterialFactory? _shadedMeshMaterial;
  final LineBatchPacker _pack;
  final GroundFillMaterialService _groundFillMaterialService;
  final BillboardMaterialService _billboardMaterialService;
  final BillboardRasterizer _rasterizer;

  /// Resolver of every key-based color: line batches, quads, markers, the
  /// ground fill, and the key colors [_rasterizer] reads for labels.
  SceneStyleResolver styles;

  /// A converter into [space] that packs its own lines with [packLines]
  /// and draws them through the line service, meshes in the material
  /// [meshMaterial] makes, and ground fills through
  /// [groundFillMaterialService], each in the colors [styles] gives.
  ///
  /// Under a ground fade, the line batches [packLines] marks
  /// [PackedLineBatch.fadesWithGround] draw in the ground grid style.
  ThermionObjectConverter(
    this._lines, {
    required FilamentSpace space,
    required BillboardRasterizer rasterizer,
    required this.styles,
    required LineBatchPacker packLines,
    required MeshMaterialFactory meshMaterial,
    ShadedMeshMaterialFactory? shadedMeshMaterial,
    required GroundFillMaterialService groundFillMaterialService,
    BillboardMaterialService? billboardMaterialService,
  }) : _space = space,
       _rasterizer = rasterizer,
       _meshMaterial = meshMaterial,
       _shadedMeshMaterial = shadedMeshMaterial,
       _pack = packLines,
       _groundFillMaterialService = groundFillMaterialService,
       _billboardMaterialService =
           billboardMaterialService ?? BillboardMaterialService();

  /// Convert a [SceneCategory] into Thermion assets via the viewer
  ///
  /// Returns a [ThermionCategoryResult] containing all created assets
  /// for lifecycle management. Returns empty result if category is null
  /// or has no elements.
  ///
  /// [packedLines] are the category's line batches: its program lines',
  /// then [packOwnLines]. When not given, only its own lines are packed
  /// here. The caller builds program lines off its drawing isolate and
  /// movable segments one by one, so this skips both elements.
  ///
  /// With a [groundFade], ground grid lines draw in the line service's
  /// ground grid style, which fades them per pixel as it sets.
  Future<ThermionCategoryResult> convertCategory(
    ThermionViewer viewer,
    SceneCategory? category, {
    required String categoryName,
    List<PackedLineBatch>? packedLines,
    GroundFadeParameters? groundFade,
  }) async {
    if (category == null || category.elements.isEmpty) {
      return const ThermionCategoryResult([]);
    }

    final assets = <ThermionAsset<dynamic>>[];
    final lastDrawn = <ThermionAsset<dynamic>>[];

    // Group elements by kind for batch processing. Lines arrive packed, from
    // the geometry worker and [packOwnLines].
    final quads = <QuadPrimitive>[];
    final billboards = <BillboardPrimitive>[];
    final markers = <MarkerPrimitive>[];
    final meshes = <MeshPrimitive>[];
    final shadedMeshes = <ShadedMeshElement>[];
    final callouts = <CalloutElement>[];
    final models = <ModelElement>[];
    final groundPlanes = <GroundPlaneElement>[];
    final dimensions = <DimensionElement>[];

    for (final element in category.elements) {
      switch (element) {
        case PrimitiveElement(:final primitive):
          switch (primitive) {
            case LinePrimitive():
              break;
            case QuadPrimitive():
              quads.add(primitive);
            case BillboardPrimitive():
              billboards.add(primitive);
            case MarkerPrimitive():
              markers.add(primitive);
            case MeshPrimitive():
              meshes.add(primitive);
          }
        case ShadedMeshElement():
          shadedMeshes.add(element);
        case CalloutElement():
          callouts.add(element);
        case ModelElement():
          models.add(element);
        case GroundPlaneElement():
          groundPlanes.add(element);
        case DimensionElement():
          dimensions.add(element);
        case ProgramLinesElement() || MovableSegmentsElement():
          break;
      }
    }

    // Upload the category's own lines (program lines and line primitives)
    // by batch.
    var lineBatches = const <LineBatchAssets>[];
    try {
      lineBatches = await _uploadLines(
        viewer,
        packedLines ?? packOwnLines(category),
        categoryName,
        groundFade: groundFade,
        lastDrawn: lastDrawn,
      );
      assets.addAll(_assetsOf(lineBatches));
    } on Exception catch (e) {
      _log.severe('Failed to convert line primitives: $e');
    }

    // The scene composes a model's box, label, ground plane and dimensions
    // as elements of their own (§spec:model-bounds), so a model draws its
    // file alone.
    final assetsByObjectId = <String, ThermionAsset<dynamic>>{};
    for (final model in models) {
      try {
        final asset = await _convertModel(viewer, model);
        assets.add(asset);
        assetsByObjectId[model.id] = asset;
      } on Exception catch (e) {
        _log.severe('Failed to convert model ${model.id}: $e');
      }
    }

    for (final quad in quads) {
      try {
        final asset = await _convertQuad(viewer, quad);
        if (asset != null) assets.add(asset);
      } on Exception catch (e) {
        _log.severe('Failed to convert quad: $e');
      }
    }

    final markerAssets = <ThermionAsset<dynamic>, MarkerPrimitive>{};
    for (final marker in markers) {
      try {
        final asset = await _convertMarker(viewer, marker);
        if (asset != null) {
          assets.add(asset);
          markerAssets[asset] = marker;
        }
      } on Exception catch (e) {
        _log.severe('Failed to convert marker: $e');
      }
    }

    for (final mesh in meshes) {
      try {
        final asset = await _convertMesh(viewer, mesh, categoryName);
        if (asset == null) continue;
        assets.add(asset);
        if (mesh.opacity < 1.0) lastDrawn.add(asset);
      } on Exception catch (e) {
        _log.severe('Failed to convert mesh ${mesh.key}: $e');
      }
    }

    for (final shaded in shadedMeshes) {
      try {
        final asset = await _convertShadedMesh(viewer, shaded, categoryName);
        if (asset == null) continue;
        assets.add(asset);
        lastDrawn.add(asset);
      } on Exception catch (e) {
        _log.severe('Failed to convert shaded mesh ${shaded.id}: $e');
      }
    }

    final billboardMetadata = <ThermionAsset<dynamic>, BillboardMetadata>{};
    for (final billboard in billboards) {
      try {
        final asset = await _convertBillboard(viewer, billboard);
        if (asset != null) {
          assets.add(asset);
          billboardMetadata[asset] = BillboardMetadata(billboard: billboard);
        }
      } on Exception catch (e) {
        _log.severe('Failed to convert billboard: $e');
      }
    }

    final calloutResults = <String, BillboardConversionResult>{};
    for (final callout in callouts) {
      try {
        final result = await _convertCallout(viewer, callout);
        if (result != null) {
          assets.add(result.asset);
          assetsByObjectId[callout.id] = result.asset;
          billboardMetadata[result.asset] = result.metadata;
          calloutResults[callout.id] = result;
        }
      } on Exception catch (e) {
        _log.severe('Failed to convert callout ${callout.id}: $e');
      }
    }

    return ThermionCategoryResult(
      assets,
      assetsByObjectId: assetsByObjectId,
      billboardMetadata: billboardMetadata,
      markers: markerAssets,
      calloutBillboardResults: calloutResults,
      lineBatches: lineBatches,
      groundPlanes: groundPlanes,
      dimensions: dimensions,
      lastDrawn: lastDrawn,
    );
  }

  /// Filament render priority of the ground fill.
  ///
  /// Filament sorts translucent renderables by priority before depth,
  /// from 0 (drawn first) to 7 (drawn last), with 4 the default
  /// (`RenderableManager::Builder::priority`). At 0 the fill draws before
  /// every other translucent renderable, so the grid lines, the blended
  /// line edges, and the callouts all blend over it. Opaque geometry draws
  /// before any translucent geometry whatever its priority, and the fill
  /// depth-tests against it, so models and opaque line bodies are
  /// unaffected.
  static const groundFillPriority = 0;

  /// Render priority of a translucent mesh, the last of Filament's 0–7.
  ///
  /// Filament orders translucent renderables as wholes, by priority and
  /// then by distance, not per pixel. A translucent mesh beside a long
  /// translucent line batch would otherwise draw before or after it as
  /// the camera orbits, so the lines behind it flicker between dimmed and
  /// drawn over it. Drawn after every line style's default priority, the
  /// mesh blends over the translucent lines behind it, and depth-tests
  /// against the opaque line bodies in front of it. Lines in front of it
  /// need it drawn first instead, which
  /// [SceneCategory.standsAboveOrigin] arranges for a view from below.
  static const translucentMeshPriority = 7;

  /// Render priority of what draws at [translucentMeshPriority] while the
  /// camera views its category from below (§spec:tool-activity-glyphs).
  ///
  /// The toolpath's lines are too thin to reach the opaque pass, so none
  /// writes depth, and priority alone orders them against a translucent
  /// mesh. From below, the lines lie between the camera and the tool, so
  /// the tool draws first and the lines blend over it. It draws after the
  /// ground fill, at 0, so the order stays fixed rather than falling to
  /// Filament's distance sort against a quad the size of the grid.
  static const translucentMeshUndersidePriority = 1;

  /// Draw the faint fill under [element]'s grid: one quad over its patch
  /// in the ground fill material, which fades it out as [fade] sets, the
  /// fade the grid lines take.
  ///
  /// The fill tints in the color [styles] gives the element's fill key,
  /// whose alpha is the fill's opacity. Returns null when the fill
  /// material is unavailable.
  Future<ThermionAsset<dynamic>?> convertGroundFill(
    ThermionViewer viewer,
    GroundPlaneElement element, {
    required GroundFadeParameters fade,
    required String categoryName,
  }) async {
    final material = await _groundFillMaterialService.createInstance(
      styles.colorOf(element.fillKey),
      category: categoryName,
      fade: fade,
    );
    if (material == null) return null;

    final geometry = Geometry(
      Float32List.fromList([
        for (final corner in groundFillCorners(element, _space.convention))
          ..._space.point(corner).storage,
      ]),
      Uint16List.fromList(const [0, 1, 2, 0, 2, 3]),
    );
    final asset = await viewer.createGeometry(
      geometry,
      materialInstances: [material],
    );
    await viewer.setPriority(asset.entity, groundFillPriority);

    return asset;
  }

  /// Create the value text of a dimension: [content] rasterized by the
  /// rasterizer on a quad whose origin is its bottom-left corner.
  ///
  /// The caller places it every frame with `billboardPlacement`, which
  /// carries the alignment, because a dimension's text changes alignment
  /// when it falls back to a leader. Depth culling is off, so the value
  /// stays legible where it crosses the model.
  Future<BillboardAsset?> createDimensionLabel(
    ThermionViewer viewer,
    BillboardContent content,
    Object? key,
  ) async {
    return _createBillboard(
      viewer,
      BillboardPrimitive(
        content: content,
        anchor: vm.Vector3.zero(),
        alignment: vm.Vector2.zero(),
        key: key,
      ),
      disableDepthCulling: true,
    );
  }

  /// Rasterize [billboard]'s content and draw it as a quad of the
  /// content's reported size, through [ThermionBillboards.create].
  ///
  /// With a [size], the content draws into a texture of that size, which
  /// a live callout redraws in place. Returns null when the content has no
  /// height, the rasterizer does not draw it, the billboard material did
  /// not load, or no Filament app is running.
  Future<BillboardAsset?> _createBillboard(
    ThermionViewer viewer,
    BillboardPrimitive billboard, {
    BillboardTextureSize? size,
    bool disableDepthCulling = false,
  }) async {
    final content = billboard.content;
    if (content.heightPixels <= 0) {
      _log.warning('billboard content has no height, skipping billboard');
      return null;
    }
    final material = _billboardMaterialService.material;
    if (material == null) {
      _log.warning(
        'billboard material not loaded, skipping billboard creation',
      );
      return null;
    }
    try {
      final image = await _rasterizer.rasterize(
        content,
        key: billboard.key,
        styles: styles,
        size: size,
      );
      if (image == null) {
        _log.warning('billboard content not rasterized, skipping billboard');
        return null;
      }

      final asset = await ThermionBillboards.create(
        viewer: viewer,
        material: material,
        billboard: billboard,
        image: image,
        disableDepthCulling: disableDepthCulling,
      );
      if (asset == null) {
        _log.warning('FilamentApp not available, skipping billboard creation');
      }

      return asset;
    } on Exception catch (e) {
      _log.severe('Failed to create billboard for ${content.value}: $e');
      return null;
    }
  }

  /// Packs the screen-space lines of [category]'s own line primitives with
  /// the converter's line packer. Its program lines, built off the drawing
  /// isolate, go before them.
  List<PackedLineBatch> packOwnLines(SceneCategory? category) =>
      category == null
      ? const []
      : _pack([
          for (final element in category.elements)
            if (element case PrimitiveElement(
              primitive: final LinePrimitive line,
            ))
              line,
        ]);

  /// Every asset of [batches], every pass alike.
  static Iterable<ThermionAsset<dynamic>> _assetsOf(
    List<LineBatchAssets> batches,
  ) => batches.expand((batch) => batch.assets);

  /// Upload packed line batches through the line renderer, each in its
  /// category's theme color at the batch's opacity, every line
  /// [LinePrimitive.widthPixels] wide on screen at any depth.
  ///
  /// With a [groundFade], the batches that fade with the ground draw in the
  /// ground grid style with the fade's parameters, so the style fades them
  /// per pixel. Without the style loaded, they draw unfaded.
  Future<List<LineBatchAssets>> _uploadLines(
    ThermionViewer viewer,
    List<PackedLineBatch> packed,
    String categoryName, {
    GroundFadeParameters? groundFade,
    List<ThermionAsset<dynamic>>? lastDrawn,
  }) async {
    final fadeValues = groundFade?.values;
    final batches = <LineBatchAssets>[];
    for (final batch in packed) {
      if (batch.vertexCount == 0) continue;
      final color = styles.colorOf(batch.key);
      final fade = batch.fadesWithGround ? fadeValues : null;
      final ConsumerStyle? style = fade == null ? null : _lines.groundGridStyle;
      final priority =
          styles.lineStyleOf(batch.key).priority ?? LineStyle.defaultPriority;
      final lines = await _lines.createBatch(
        batch.lines,
        LineStyle(
          widthPixels: 1,
          color: linearRgbaOf(color),
          opacity: batch.opacity,
          // Lines behind a progress cursor fade rather than darken, and the
          // window glows rather than brightens: darkening and brightening
          // each lose contrast against one of the light and dark themes.
          progressDim: 1,
          progressBoost: 1,
          progressFade: traveledFade,
          priority: priority,
        ),
        category: categoryName,
        carriesProgress: batch.carriesProgress,
        consumerStyle: style,
      );
      if (lines == null) {
        _log.warning('line materials unavailable, lines not drawn');
        break;
      }
      if (fade != null && style != null) {
        for (final MapEntry(:key, :value) in fade.entries) {
          await lines.setStyleParameter(key, value);
        }
      }
      batches.add(LineBatchAssets(lines));
      if (priority == translucentMeshPriority) lastDrawn?.addAll(lines.assets);
    }

    return batches;
  }

  /// Draws a quad as a filled face through its four corners, in the color
  /// its key resolves to at its opacity.
  Future<ThermionAsset<dynamic>?> _convertQuad(
    ThermionViewer viewer,
    QuadPrimitive quad,
  ) => ThermionPrimitives.drawQuad(
    viewer,
    quad,
    styles.colorOf(quad.key),
    space: _space,
  );

  /// Draws a marker as its shared unit-sphere mesh, in the color its key
  /// resolves to at its opacity.
  ///
  /// The caller sets its transform every frame from
  /// `MarkerFactory.transform`, which keeps it at its diameter in screen
  /// pixels; until the first frame it sits at its position at unit scale.
  Future<ThermionAsset<dynamic>?> _convertMarker(
    ThermionViewer viewer,
    MarkerPrimitive marker,
  ) => ThermionPrimitives.drawMarker(
    viewer,
    marker,
    styles.colorOf(marker.key),
    space: _space,
  );

  /// Convert a mesh to Thermion geometry, drawn as given in the material
  /// the mesh material factory makes.
  ///
  /// The mesh uploads in the declared space as given. Its local transform
  /// converts it to Filament through [FilamentSpace], once, at the origin;
  /// its category's root then moves it in Filament space.
  Future<ThermionAsset<dynamic>?> _convertMesh(
    ThermionViewer viewer,
    MeshPrimitive primitive,
    String categoryName,
  ) async {
    final geometry = ThermionPrimitives.meshGeometry(primitive.mesh);
    final material = await _meshMaterial(
      categoryName,
      opacity: primitive.opacity,
    );
    if (material == null) {
      _log.warning('Failed to create mesh material; skipping ${primitive.key}');

      return null;
    }

    final asset = await viewer.createGeometry(
      geometry,
      materialInstances: [material],
    );
    await asset.setTransform(_space.transform(vm.Matrix4.identity()));
    if (primitive.opacity < 1.0) {
      await viewer.setPriority(asset.entity, translucentMeshPriority);
    }

    return asset;
  }

  /// Converts a shaded mesh into a Thermion asset, in the material the
  /// shaded-mesh factory makes from its shading, placed as [_convertMesh]
  /// places a mesh.
  Future<ThermionAsset<dynamic>?> _convertShadedMesh(
    ThermionViewer viewer,
    ShadedMeshElement element,
    String categoryName,
  ) async {
    final material = await _shadedMeshMaterial?.call(
      categoryName,
      element.shading,
    );
    if (material == null) {
      _log.warning(
        'Failed to create shaded mesh material; skipping ${element.id}',
      );

      return null;
    }

    final asset = await viewer.createGeometry(
      ThermionPrimitives.meshGeometry(element.mesh),
      materialInstances: [material],
    );
    await asset.setTransform(_space.transform(vm.Matrix4.identity()));
    // A shaded mesh blends, so it draws with the translucent meshes.
    await viewer.setPriority(asset.entity, translucentMeshPriority);

    return asset;
  }

  /// Convert a model element by loading the glTF file.
  ///
  /// glTF models are authored in Y-up coordinates, which matches Filament's
  /// native Y-up coordinate system, so no rotation is needed. The model
  /// scales by its scale and moves to its position, converted to Filament
  /// through [FilamentSpace].
  Future<ThermionAsset<dynamic>> _convertModel(
    ThermionViewer viewer,
    ModelElement model,
  ) async {
    // Thermion expects asset:// URI prefix for Flutter assets
    final uri = model.assetPath.startsWith('asset://')
        ? model.assetPath
        : 'asset://${model.assetPath}';
    final asset = await viewer.loadGltf(uri);

    final scale = model.scale;
    final transform = vm.Matrix4.identity();
    if (scale != 1.0) {
      transform.scaleByVector3(vm.Vector3(scale, scale, scale));
    }
    transform.setTranslation(_space.point(model.position));
    await asset.setTransform(transform);

    return asset;
  }

  /// Convert a billboard to a textured quad of its content's reported
  /// size, with its alignment point at the quad's origin.
  ///
  /// The rasterizer turns the content into pixels. The caller places and
  /// scales the quad every frame, facing the viewer or lying in its plane.
  Future<ThermionAsset<dynamic>?> _convertBillboard(
    ThermionViewer viewer,
    BillboardPrimitive billboard,
  ) async => (await _createBillboard(viewer, billboard))?.asset;

  /// Convert a callout's label to a viewer-facing textured quad.
  ///
  /// The caller's per-frame callout update places the label at the end of
  /// the leader and positions the leader lines.
  ///
  /// A label whose text is live, such as the machine position callout's,
  /// draws into a texture of the size the rasterizer gives it, so the
  /// caller can redraw its text in place.
  Future<BillboardConversionResult?> _convertCallout(
    ThermionViewer viewer,
    CalloutElement callout,
  ) async {
    final content = callout.label;
    final billboard = BillboardPrimitive(
      content: content,
      anchor: callout.anchor,
      alignment: calloutAnchorAlignment(callout.quadrant),
      key: callout.key,
      opacity: callout.opacity,
    );
    final result = await _createBillboard(
      viewer,
      billboard,
      size: _rasterizer.liveTextureSize(content),
      disableDepthCulling: true,
    );

    if (result == null) return null;

    return BillboardConversionResult(
      asset: result.asset,
      texture: result.texture,
      metadata: BillboardMetadata.callout(
        billboard: billboard,
        calloutId: callout.id,
        calloutQuadrant: callout.quadrant,
        leaderStyle: callout.leaderStyle,
        chromeKey: callout.chromeKey,
      ),
    );
  }
}

/// Result of converting a [SceneCategory] to Thermion assets
class ThermionCategoryResult {
  /// All assets for bulk cleanup (destroy on category update).
  final List<ThermionAsset<dynamic>> assets;

  /// Model and callout assets keyed by their element id.
  ///
  /// Line assets are batched (many primitives → one asset per category)
  /// and are not included here — they remain accessible only via [assets].
  final Map<String, ThermionAsset<dynamic>> assetsByObjectId;

  /// Billboard metadata for per-frame placement updates.
  final Map<ThermionAsset<dynamic>, BillboardMetadata> billboardMetadata;

  /// Marker assets and the marker each draws, for the per-frame transform
  /// that keeps a marker at its pixel diameter.
  final Map<ThermionAsset<dynamic>, MarkerPrimitive> markers;

  /// Callout billboard results keyed by calloutId.
  /// Carries texture handles for in-place pixel updates (MPos callout).
  final Map<String, BillboardConversionResult> calloutBillboardResults;

  /// The category's own line batches, in packing order, for in-place
  /// vertex color updates.
  final List<LineBatchAssets> lineBatches;

  /// The category's ground planes, which the caller rebuilds every frame.
  final List<GroundPlaneElement> groundPlanes;

  /// The category's dimensions, which the caller rebuilds every frame.
  final List<DimensionElement> dimensions;

  /// The assets drawn at [ThermionObjectConverter.translucentMeshPriority]:
  /// translucent and shaded meshes, and every pass of a line batch styled
  /// at it. The caller moves them to
  /// [ThermionObjectConverter.translucentMeshUndersidePriority] while the
  /// camera views the category from below.
  final List<ThermionAsset<dynamic>> lastDrawn;

  const ThermionCategoryResult(
    this.assets, {
    this.assetsByObjectId = const {},
    this.billboardMetadata = const {},
    this.markers = const {},
    this.calloutBillboardResults = const {},
    this.lineBatches = const [],
    this.groundPlanes = const [],
    this.dimensions = const [],
    this.lastDrawn = const [],
  });
}

/// Result of billboard creation: the Thermion asset plus tracking metadata
class BillboardConversionResult {
  final ThermionAsset<dynamic> asset;
  final Texture<dynamic>? texture;
  final BillboardMetadata metadata;

  const BillboardConversionResult({
    required this.asset,
    this.texture,
    required this.metadata,
  });
}

/// One packed line batch as the line renderer uploaded it.
final class LineBatchAssets {
  const LineBatchAssets(this.batch);

  final LineBatch batch;

  /// Every pass of the batch; the first uploaded the buffers.
  List<ThermionAsset<dynamic>> get assets => batch.assets;

  int get vertexCount => batch.vertexCount;

  bool get hasVertexColors => batch.hasVertexColors;
}
