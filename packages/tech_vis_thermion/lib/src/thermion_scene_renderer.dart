import 'dart:async';
import 'dart:math' as math;

import 'package:logging/logging.dart';
import 'package:meta/meta.dart' show visibleForTesting;
import 'package:tech_lines/tech_lines.dart'
    show
        AssetLoader,
        LineBatch,
        LineCap,
        LineDepthMode,
        LineSegments,
        LineStyle,
        LinearRgba,
        packLineSegments;
import 'package:tech_vis/tech_vis.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'billboard_drawing.dart';
import 'billboard_metadata.dart';
import 'billboard_placement.dart';
import 'billboard_rasterizer.dart';
import 'ground_fade.dart';
import 'line_packing.dart';
import 'measurement_frames.dart';
import 'scene_entity_registry.dart';
import 'scene_line_service.dart';
import 'thermion_object_converter.dart';
import 'thermion_scene_setup.dart';

final _log = Logger('ThermionSceneRenderer');

/// The asset loader of a renderer built over an existing viewer, which
/// loads no materials.
Future<Uint8List> _noAssets(String key) =>
    throw StateError('a renderer over an existing viewer loads no asset $key');

/// A viewer factory for a renderer built over an existing viewer, which
/// never creates one.
Future<ThermionViewer> _noViewer() =>
    throw StateError('a renderer over an existing viewer creates no viewer');

/// Draws a scene of `tech_vis` primitives with Thermion and Filament.
///
/// Converts each category through the converter of its
/// [ThermionSceneServices], and draws every frame: billboards facing the
/// camera, callout labels with their leaders and borders, markers at their
/// pixel diameter, movable segments, dimension segment pools and ground
/// grids. Each category hangs under a root entity of its own, which its
/// transform places (§spec:reference-frame-transforms).
///
/// Every placement is computed by `tech_vis` in the scene's coordinates,
/// under the convention of the setup's [FilamentSpace], and converts to
/// Filament's space as it is handed to the engine.
class ThermionSceneRenderer implements SceneRenderer {
  /// A renderer that creates its viewer with [createViewer] on
  /// [initialize] and loads its materials through [loadAsset].
  ///
  /// [loadAsset] returns an asset's bytes by its key and rejects a material
  /// Filament cannot parse. [filamentApp] stands in for the running
  /// Filament app.
  ThermionSceneRenderer({
    required Future<ThermionViewer> Function() createViewer,
    required AssetLoader loadAsset,
    required ThermionSceneServices services,
    required ThermionSceneSetup setup,
    required SceneStyleResolver styles,
    FilamentApp<dynamic>? filamentApp,
  }) : this._(
         createViewer: createViewer,
         loadAsset: loadAsset,
         services: services,
         setup: setup,
         styles: styles,
         filamentApp: filamentApp,
       );

  /// A renderer over an existing [viewer], treated as initialized, for a
  /// caller that makes its own viewer, and so tests
  /// can drive scene updates and frames without the Filament runtime.
  ThermionSceneRenderer.withViewer(
    ThermionViewer viewer, {
    required ThermionSceneServices services,
    required ThermionSceneSetup setup,
    required SceneStyleResolver styles,
    FilamentApp<dynamic>? filamentApp,
  }) : this._(
         createViewer: _noViewer,
         loadAsset: _noAssets,
         viewer: viewer,
         services: services,
         setup: setup,
         styles: styles,
         filamentApp: filamentApp,
       );

  ThermionSceneRenderer._({
    required Future<ThermionViewer> Function() createViewer,
    required AssetLoader loadAsset,
    required ThermionSceneServices services,
    required ThermionSceneSetup setup,
    required SceneStyleResolver styles,
    required FilamentApp<dynamic>? filamentApp,
    ThermionViewer? viewer,
  }) : _createViewer = createViewer,
       _loadAsset = loadAsset,
       _viewer = viewer,
       _initialized = viewer != null,
       _services = services,
       _setup = setup,
       _styles = styles,
       _filamentAppOverride = filamentApp,
       _camera = setup.initialCamera,
       _cameraTarget = setup.initialTarget.clone(),
       _billboards = ThermionBillboardPlacer(
         convention: setup.space.convention,
         toEngine: setup.space.transform,
       );

  /// Far plane of the camera's projection.
  static const _farPlane = 10000.0;

  /// Highest Filament render priority. Filament priorities run 0–7 with 0
  /// the default; callout ranks start at 1, so every callout draws above
  /// priority-0 scene geometry.
  static const _maxCalloutPriority = 7;

  /// Least change in a callout's opacity that updates its chrome.
  static const _calloutOpacityStep = 0.01;

  /// The canonical unit segment (0,0,0) → (1,0,0). Leaders, borders and
  /// movable segments draw it under a per-frame transform that maps it onto
  /// their actual endpoints.
  static final _unitSegment = LineSegments(
    endpoints: Float32List.fromList([0, 0, 0, 1, 0, 0]),
  );

  final Future<ThermionViewer> Function() _createViewer;

  // Loads every material asset, checked against this build's Filament.
  final AssetLoader _loadAsset;

  final ThermionSceneServices _services;
  final ThermionSceneSetup _setup;
  final FilamentApp<dynamic>? _filamentAppOverride;

  ThermionViewer? _viewer;
  bool _initialized;

  // Centralized entity handle tracking.
  final SceneEntityRegistry<ThermionAsset<dynamic>> _registry =
      SceneEntityRegistry<ThermionAsset<dynamic>>();

  // Camera reference
  Camera<dynamic>? _activeCamera;

  // Places every billboard but a callout's label each frame, in its
  // category's frame, keyed by the category's name.
  final ThermionBillboardPlacer<String> _billboards;

  // Each callout label, placed at the end of its leader each frame, and
  // its category. A callout's per-frame transforms are local to that
  // category's frame, so they are computed in it.
  final Map<ThermionAsset<dynamic>, ({BillboardMetadata meta, String category})>
  _callouts = {};

  // Each callout whose label is live text, by callout id.
  final Map<String, _LiveCallout> _liveCallouts = {};

  // The newest text set for each callout, by callout id. It outlives the
  // callout's category, so a callout rebuilt later draws the newest text.
  final Map<String, String> _calloutTexts = {};

  // Depth-ordering: last-applied Filament render priorities per callout,
  // and the generation of callout assets they were applied to. Skips
  // setPriority calls only when both are unchanged, so the assets of a
  // rebuilt callout take its priority (§spec:memoized-derivations).
  Map<String, int> _lastCalloutPriorities = {};
  int _prioritizedCalloutAssets = 0;

  // Counts every change to the set of callout assets: a label tracked or
  // forgotten, or its leader and border built.
  int _calloutAssets = 0;

  // Per-callout line batches and chrome color for per-frame opacity
  // updates, stored when the leaders are created.
  final Map<String, List<LineBatch>> _calloutBatches = {};
  final Map<String, SceneColor> _calloutColors = {};

  // Last-applied opacity per callout to avoid redundant material updates.
  final Map<String, double> _lastCalloutOpacity = {};

  /// Text waiting for the redraw in flight to finish, by callout id. Only
  /// the newest of each callout is kept.
  final Map<String, String> _queuedCalloutTexts = {};

  /// The redraw loop in flight, or null when idle.
  Future<void>? _calloutRedraw;

  // Global serialization lock. Prevents overlapping updateCategory() calls
  // from racing on shared registry state (double-destroy crash). Every
  // category shares the registry, so the lock is global, not per-category.
  Future<void>? _updateLock;

  // Ground planes and dimensions, rebuilt every frame from the camera,
  // keyed by the category that owns them.
  final Map<String, List<_GroundState>> _groundPlanes = {};
  final Map<String, List<_DimensionState>> _dimensions = {};

  // The latest ground grid redraw, which a frame starts without awaiting.
  Future<void>? _pendingGroundRebuild;

  // Point the camera looks at, in the scene's coordinates.
  vm.Vector3 _cameraTarget;

  // Each category's root transform entity. Every asset of a category is a
  // child of its root, so placing the category in world space is one
  // transform (§spec:reference-frame-transforms).
  final Map<String, ThermionEntity> _categoryRoots = {};

  // Each placed category's transform in the scene's coordinates, and its
  // inverse, which expresses the camera in the category's frame. A
  // category missing here sits at the identity.
  final Map<String, ({vm.Matrix4 transform, vm.Matrix4 inverse})>
  _categoryTransforms = {};

  // The last-drawn assets of each category that stands above its origin
  // (SceneCategory.standsAboveOrigin), and whether the latest frame viewed
  // it from below. A category missing from the second map has not been
  // ordered since it was built.
  final Map<String, List<ThermionAsset<dynamic>>> _standing = {};
  final Map<String, bool> _viewedFromBelow = {};

  // Each category's own line batches, for in-place vertex color updates.
  final Map<String, List<LineBatchAssets>> _lineBatches = {};

  // The program each category was last built from. A recolor writes onto
  // that geometry, so it applies only to the same program.
  final Map<String, LineProgram<Object?, Object?>> _builtPrograms = {};

  // The latest request number per category. A build that finishes after
  // a newer request for its category was made is dropped.
  final Map<String, int> _latestRequest = {};

  // Each category's movable segments, by category name.
  final Map<String, _MovableSegments> _movableSegments = {};

  // The endpoints and opacity last set on each category's movable segments
  // since the category was last requested. A rebuild in flight lands with
  // them, so an update made while it builds is not lost.
  final Map<String, List<(vm.Vector3, vm.Vector3)>> _newestEndpoints = {};
  final Map<String, double> _newestOpacity = {};

  // Camera position and axes in the scene's coordinates, for billboard
  // sizing and orientation. Updated in setCameraState.
  CameraBasis _camera;

  // The vertical field of view and aspect the engine camera projects with,
  // and the pixel scale the lines draw at, as last applied. Applying them
  // costs an engine call, so a frame applies only what changed.
  double? _projectedFov;
  double? _projectedAspect;
  double? _pixelScale;

  /// Resolver of every key-based color and line width.
  SceneStyleResolver _styles;

  /// The viewer, once created.
  ThermionViewer? get viewer => _viewer;

  /// The most recent ground grid redraw. A test awaits it to observe how the
  /// redraw ends.
  @visibleForTesting
  Future<void>? get pendingGroundRebuild => _pendingGroundRebuild;

  /// The callout redraw in flight, which an update starts without awaiting,
  /// or null when none is. A test awaits it to observe how the redraw ends.
  @visibleForTesting
  Future<void>? get pendingCalloutTextUpdate => _calloutRedraw;

  @override
  bool get isInitialized => _initialized;

  @override
  ViewCamera? get viewCamera => _initialized
      ? ViewCamera(camera: _camera, target: _cameraTarget.clone())
      : null;

  /// The Filament app that owns the transform hierarchy, or null when
  /// there is none: a test renderer given none leaves its assets
  /// unparented in the scene's space.
  FilamentApp<dynamic>? get _app =>
      _filamentAppOverride ?? FilamentApp.instance;

  SceneLineService get _lines => _services.lines;
  ThermionObjectConverter get _converter => _services.converter;

  /// Sets the resolver of every key-based color and line width.
  ///
  /// Label text styles and backgrounds belong to the rasterizer, which the
  /// app restyles itself before it hands over the resolver of the same
  /// theme. A ground grid is keyed by the resolver it was drawn under, so
  /// another resolver redraws it in the new palette and label style.
  @override
  void setStyleResolver(SceneStyleResolver resolver) {
    _styles = resolver;
    _converter.styles = resolver;
  }

  @override
  Future<bool> initialize() async {
    final totalStopwatch = Stopwatch()..start();
    final phaseStopwatch = Stopwatch();
    final phaseTimes = <String, int>{};
    void phase(String name) {
      phaseTimes[name] = phaseStopwatch.elapsedMilliseconds;
      phaseStopwatch
        ..reset()
        ..start();
    }

    try {
      phaseStopwatch.start();
      // Phase: viewer — engine, render thread, ubershader, swapchain
      final viewer = await _createViewer();
      _viewer = viewer;
      phase('viewer');

      // Phase: material — line, mesh, ground fill and billboard materials
      await _lines.initialize(viewer, _loadAsset);
      await _services.meshMaterials.initialize(_loadAsset);
      await _services.groundFills.initialize(_loadAsset);
      await _services.billboardMaterials.initialize(_loadAsset);
      phase('material');

      // Phase: config — rendering, background color, post-processing
      await viewer.setRendering(true);
      await viewer.setBackgroundColor(0.0, 0.0, 0.0, 0.0);
      await viewer.setPostProcessing(false);
      phase('config');

      // Phase: light — directional lights (may trigger PSO compile)
      final lighting = _setup.lighting;
      for (final light in lighting.lights) {
        await viewer.addDirectLight(light);
      }
      phase('light');

      // Phase: ibl — image-based lighting for ambient fill
      final ibl = lighting.iblAsset;
      if (ibl != null) {
        try {
          await viewer.loadIbl(ibl, intensity: lighting.iblIntensity);
        } on Exception catch (e) {
          _log.warning(
            'IBL loading failed (non-fatal, falling back to direct lights '
            'only): $e',
          );
        }
      }
      phase('ibl');

      // Phase: camera. Each frame hands the lens it projects through.
      _activeCamera = await viewer.getActiveCamera();
      phase('camera');

      _initialized = true;
      phaseTimes['scene'] = 0;

      _log.info(
        'Thermion init: ${totalStopwatch.elapsedMilliseconds}ms total '
        '(${_breakdown(phaseTimes)})',
      );

      return true;
    } on Exception catch (e, stackTrace) {
      _log.severe(
        'Thermion initialization failed after '
        '${totalStopwatch.elapsedMilliseconds}ms (${_breakdown(phaseTimes)})',
        e,
        stackTrace,
      );

      return false;
    }
  }

  static String _breakdown(Map<String, int> phaseTimes) =>
      phaseTimes.entries.map((e) => '${e.key}: ${e.value}ms').join(', ');

  /// Packs [category]'s lines, building its program lines with the
  /// program line builder, then replaces the category under the update
  /// lock.
  ///
  /// The build runs outside the lock, so the drawing isolate keeps
  /// rendering and a newer request for the same category can start
  /// building meanwhile. When one has, this build is stale and is dropped;
  /// the newer one replaces the category (§spec:off-isolate-geometry).
  @override
  Future<void> updateCategory(String name, SceneCategory? category) async {
    if (_viewer == null) return;
    final isStale = _startRequest(name);

    // Without program lines the build still yields once, so requests made
    // in the same turn leave only the newest to apply.
    final programLines = _programLinesOf(category);
    final builder = _services.programLines;
    // A category without program lines no longer needs its program.
    if (programLines == null) builder.release(name);
    final programBatches = await (programLines == null
        ? Future.value(const <PackedLineBatch>[])
        : builder.build(name, programLines));
    if (programBatches == null || isStale()) return;
    final packed = [...programBatches, ..._converter.packOwnLines(category)];
    await _serialized(() async {
      if (isStale()) return;
      await _updateCategoryImpl(name, category, packed);
    });
  }

  /// Records a new request for [name], returning whether a newer one has
  /// been made since.
  bool Function() _startRequest(String name) {
    final request = (_latestRequest[name] ?? 0) + 1;
    _latestRequest[name] = request;
    // The category requested carries the endpoints and opacity as of now.
    _newestEndpoints.remove(name);
    _newestOpacity.remove(name);

    return () => _latestRequest[name] != request;
  }

  /// Returns the lines [category] builds with the program line builder, or
  /// null when it holds none.
  static ProgramLinesElement<Object?, Object?>? _programLinesOf(
    SceneCategory? category,
  ) => category?.elements
      .whereType<ProgramLinesElement<Object?, Object?>>()
      .firstOrNull;

  /// Runs [update] once no other category update is in flight.
  ///
  /// Serializes ALL category updates globally, because every category
  /// shares the entity registry and the line service.
  Future<void> _serialized(Future<void> Function() update) async {
    if (_viewer == null) return;

    while (_updateLock != null) {
      await _updateLock;
    }
    final completer = Completer<void>();
    _updateLock = completer.future;
    try {
      await update();
    } finally {
      completer.complete();
      if (identical(_updateLock, completer.future)) {
        _updateLock = null;
      }
    }
  }

  /// Moves the root of the category [name], one transform for all of its
  /// assets, which keep their own transforms. A category built later starts
  /// at [transform].
  @override
  void setCategoryTransform(String name, vm.Matrix4 transform) {
    if (_categoryTransforms[name]?.transform == transform) return;
    _categoryTransforms[name] = (
      transform: transform.clone(),
      inverse: vm.Matrix4.inverted(transform),
    );
    final app = _app;
    final root = _categoryRoots[name];
    if (_viewer == null || app == null || root == null) return;
    unawaited(app.setTransform(root, _setup.space.placement(transform)));
  }

  @override
  void setCategoryProgress(
    String name,
    double? cursor, {
    double? windowEnd,
    SceneColor? windowGlow,
  }) {
    unawaited(
      _lines.setProgress(
        name,
        cursor ?? progressOff,
        windowEnd: windowEnd ?? progressOff,
        glowColor: windowGlow == null
            ? windowGlowColor
            : linearRgbaOf(windowGlow),
      ),
    );
  }

  /// Makes [assets] children of [category]'s root, creating the root at
  /// the category's transform on first use.
  ///
  /// Every category has a root, so a transform that arrives after the
  /// category is built moves it like one that arrived before.
  Future<void> _adopt(
    String category,
    Iterable<ThermionAsset<dynamic>> assets,
  ) async {
    final app = _app;
    if (app == null || assets.isEmpty) return;
    var root = _categoryRoots[category];
    if (root == null) {
      root = await app.createEntity();
      _categoryRoots[category] = root;
      final placed = _categoryTransforms[category];
      if (placed != null) {
        await app.setTransform(root, _setup.space.placement(placed.transform));
      }
    }
    final parent = root;
    await Future.wait([
      for (final asset in assets) app.setParent(asset.entity, parent),
    ]);
  }

  /// Places [category]'s [billboards] each frame in its frame: a callout's
  /// label at the end of its leader, any other with [_billboards].
  void _trackBillboards(
    String category,
    Map<ThermionAsset<dynamic>, BillboardMetadata> billboards,
  ) {
    for (final MapEntry(key: asset, value: meta) in billboards.entries) {
      if (meta.isCallout) {
        _callouts[asset] = (meta: meta, category: category);
        _calloutAssets++;
      } else {
        _billboards.add(asset, meta.billboard, category);
      }
    }
  }

  /// Stops placing [asset] each frame, and forgets the leader chrome of the
  /// callout it labels. A rebuild draws new chrome, which has to take the
  /// callout's opacity even when that is the opacity last applied.
  void _forgetBillboard(ThermionAsset<dynamic> asset) {
    _billboards.remove(asset);
    final calloutId = _callouts.remove(asset)?.meta.calloutId;
    if (calloutId == null) return;
    _calloutAssets++;
    _calloutBatches.remove(calloutId);
    _calloutColors.remove(calloutId);
    _lastCalloutOpacity.remove(calloutId);
  }

  /// Returns the camera expressed in [category]'s frame. The category's
  /// transform is rigid, so sizes and distances are those in world space.
  CameraBasis _cameraIn(String category) {
    final inverse = _categoryTransforms[category]?.inverse;
    if (inverse == null) return _camera;

    return CameraBasis(
      position: inverse.transformed3(_camera.position),
      forward: inverse.rotated3(_camera.forward),
      right: inverse.rotated3(_camera.right),
      up: inverse.rotated3(_camera.up),
    );
  }

  /// The colors of program lines come from the program line builder,
  /// which holds their program, so the recolor sends only the inputs and
  /// receives only colors. When they no longer fit the built layout, the
  /// category is rebuilt. Lines whose program is not the one built, such
  /// as a program still loading, are built rather than recolored, so
  /// their colors never land on the previous program's geometry.
  @override
  Future<void> recolorCategory(String name, SceneCategory category) async {
    if (_viewer == null) return;
    final programLines = _programLinesOf(category);
    bool isBuilt() =>
        programLines == null || _builtPrograms[name] == programLines.program;
    if (!isBuilt()) return updateCategory(name, category);
    final isStale = _startRequest(name);

    final programColors = await (programLines == null
        ? Future.value(const <LineBatchColors>[])
        : _services.programLines.recolor(name, programLines));
    if (programColors == null || isStale()) return;
    final colors = [
      ...programColors,
      for (final batch in _converter.packOwnLines(category)) batch.colorsOnly,
    ];
    String? fallback;
    await _serialized(() async {
      if (isStale()) return;
      fallback = isBuilt()
          ? await _rewriteLineColors(name, colors)
          : 'program changed';
    });
    // A newer request replaces the category itself.
    if (fallback == null || isStale()) return;
    _log.fine('recolor falls back to a rebuild: $fallback (category $name)');
    await updateCategory(name, category);
  }

  /// Writes [packed] into the vertex buffers built for [name], returning
  /// null once written. When the line layout differs or a buffer is not
  /// writable, nothing is written and the reason is returned.
  ///
  /// The writes go out together: Thermion copies each one's data when it
  /// is issued and applies them in order on its render thread.
  Future<String?> _rewriteLineColors(
    String name,
    List<LineBatchColors> packed,
  ) async {
    final built = _lineBatches[name];
    if (built == null) return 'no lines built';
    final drawn = [
      for (final batch in packed)
        if (batch.vertexCount > 0) batch,
    ];
    if (drawn.length != built.length) return 'batch count changed';

    for (var i = 0; i < drawn.length; i++) {
      if (drawn[i].vertexCount != built[i].vertexCount) {
        return 'batch vertex count changed';
      }
      // A batch that starts or stops drawing vertex colors needs a new
      // material parameter as well.
      if (drawn[i].hasVertexColors != built[i].hasVertexColors) {
        return 'batch vertex colors changed';
      }
      if (!built[i].batch.colorsWritable) return 'vertex buffer not writable';
    }

    await Future.wait([
      for (var i = 0; i < drawn.length; i++)
        built[i].batch.writeColors(drawn[i].colors),
    ]);

    return null;
  }

  /// Replaces the category [name] with [category], under serialization.
  ///
  /// [packed] holds the category's line batches, built beforehand.
  Future<void> _updateCategoryImpl(
    String name,
    SceneCategory? category,
    List<PackedLineBatch> packed,
  ) async {
    await _tearDownCategory(name);

    final convertStopwatch = Stopwatch()..start();
    final result = await _converter.convertCategory(
      _viewer!,
      category,
      categoryName: name,
      packedLines: packed,
    );
    convertStopwatch.stop();

    _log.fine(
      'Thermion updateCategory "$name": '
      '${result.assets.length} assets created '
      '(${result.billboardMetadata.length} billboards) '
      'in ${convertStopwatch.elapsedMilliseconds}ms',
    );

    // Markers keep their pixel diameter with a transform each frame.
    for (final MapEntry(key: asset, value: marker) in result.markers.entries) {
      _registry.register(
        SceneEntityHandle(
          asset: asset,
          category: name,
          updateType: .marker,
          metadata: marker,
        ),
      );
    }

    // Register remaining assets with default (no per-frame update) type.
    // Markers are skipped, so no asset is registered, and destroyed, twice.
    for (final asset in result.assets) {
      if (result.markers.containsKey(asset)) continue;
      _registry.register(
        SceneEntityHandle(asset: asset, category: name, updateType: .none),
      );
    }

    _trackBillboards(name, result.billboardMetadata);
    if ((category?.standsAboveOrigin ?? false) && result.lastDrawn.isNotEmpty) {
      _standing[name] = result.lastDrawn;
    }

    // Built in the category's own frame, under the root that places it.
    _lineBatches[name] = result.lineBatches;
    final programLines = _programLinesOf(category);
    if (programLines != null) _builtPrograms[name] = programLines.program;
    await _adopt(name, result.assets);

    await _createCallouts(name, result);

    // Ground planes redraw on the first frame; dimensions draw from a
    // segment pool made now.
    if (result.groundPlanes.isNotEmpty) {
      _groundPlanes[name] = [
        for (final element in result.groundPlanes)
          _GroundState(
            GroundGridTracker(element),
            fade: GroundFadeParameters.ofElement(element, _setup.space),
            materialCategory: '$name/ground/${element.id}',
          ),
      ];
    }
    if (result.dimensions.isNotEmpty) {
      _dimensions[name] = [
        for (final element in result.dimensions)
          await _createDimensionState(element, category: name),
      ];
    }

    // The category's movable segments, registered under it, so the sweep
    // above destroyed the ones they replace.
    final movable = category?.elements
        .whereType<MovableSegmentsElement>()
        .firstOrNull;
    if (movable != null && movable.segments.isNotEmpty) {
      await _createMovableSegments(name, movable);
    }
  }

  /// Destroys every asset of the category [name] and forgets its per-frame
  /// state.
  Future<void> _tearDownCategory(String name) async {
    // Stop rebuilding this category's ground planes and dimensions. Their
    // assets are registered under the category, so the sweep below
    // destroys them; each ground grid's fill instances are tracked under a
    // category of the grid's own, released once the geometry is gone.
    final oldGrounds = _groundPlanes.remove(name) ?? const <_GroundState>[];
    _dimensions.remove(name);
    _standing.remove(name);
    _viewedFromBelow.remove(name);

    // Destroy old assets for this category via registry
    final oldAssets = _registry.clearCategory(name);

    // Forget this category's live callouts, and drop their queued text,
    // before any asset is destroyed. A redraw resumes between the awaits
    // below, and a texture left in place there is already destroyed.
    _liveCallouts.removeWhere((id, callout) {
      if (callout.category != name) return false;
      _queuedCalloutTexts.remove(id);
      return true;
    });
    // Forget every asset before destroying any. Destroying a line batch's
    // uploaded geometry destroys its other passes too, and a destroyed
    // asset cannot be hashed. Line batches are destroyed through the line
    // service, which frees their material instances with them.
    final otherAssets = <ThermionAsset<dynamic>>[];
    for (final asset in oldAssets) {
      _forgetBillboard(asset);
      if (_lines.batchOf(asset) == null) otherAssets.add(asset);
    }
    await _destroyLineBatchesOf(oldAssets);
    await _lines.destroyCategory(name);
    var oldAssetsDestroyed = true;
    for (final asset in otherAssets) {
      try {
        await _viewer!.destroyAsset(asset);
      } on Exception catch (e) {
        oldAssetsDestroyed = false;
        _log.severe('Failed to destroy asset in category $name', e);
      }
    }

    // The old instances go once their geometry has. If any geometry
    // survived, a renderable may still use them, so they wait for dispose.
    final meshMaterials = _services.meshMaterials;
    if (oldAssetsDestroyed) {
      await meshMaterials.destroyCategoryInstances(name);
    } else {
      meshMaterials.clearCategoryInstances(name);
    }
    for (final ground in oldGrounds) {
      final drawn = ground.drawnCategory;
      if (drawn == null) continue;
      await _lines.destroyCategory(drawn);
      await _releaseGroundFills(drawn, destroyed: oldAssetsDestroyed);
    }

    _lineBatches.remove(name);
    _builtPrograms.remove(name);
    _movableSegments.remove(name);
  }

  /// Destroys the ground fill instances drawn under [drawnCategory] when
  /// their geometry was [destroyed], and otherwise leaves them for dispose.
  Future<void> _releaseGroundFills(
    String drawnCategory, {
    required bool destroyed,
  }) async {
    final fills = _services.groundFills;
    if (destroyed) {
      await fills.destroyCategoryInstances(drawnCategory);
    } else {
      fills.clearCategoryInstances(drawnCategory);
    }
  }

  /// Draws the leader and border of each callout of [result], built for
  /// the category [name], and tracks its live text.
  ///
  /// Callout assets are also in `result.assets` and were registered with
  /// no per-frame update and no object id. Each is registered again here
  /// with its object id for its lifecycle.
  Future<void> _createCallouts(
    String name,
    ThermionCategoryResult result,
  ) async {
    for (final entry in result.billboardMetadata.entries) {
      if (!entry.value.isCallout) continue;
      final calloutId = entry.value.calloutId;
      if (calloutId == null) {
        _log.warning('Callout billboard has null calloutId — skipping');
        continue;
      }

      _trackLiveCallout(
        calloutId,
        entry.value,
        result.calloutBillboardResults[calloutId]?.texture,
        category: name,
      );

      // Replace the generic entry with a properly tagged one.
      _registry
        ..removeByAsset(name, entry.key)
        ..register(
          SceneEntityHandle(
            asset: entry.key,
            category: name,
            updateType: .billboard,
            objectId: 'callout_billboard_$calloutId',
          ),
        );

      await _createLeaderAssets(
        calloutId: calloutId,
        category: name,
        color: _styles.colorOf(entry.value.chromeKey),
        leaderWidth: entry.value.leaderStyle.lineWidth,
      );
    }
  }

  /// Destroys the line batches that drew any of [assets], each once.
  Future<void> _destroyLineBatchesOf(
    Iterable<ThermionAsset<dynamic>> assets,
  ) async {
    final batches = <LineBatch>{
      for (final asset in assets) ?_lines.batchOf(asset),
    };
    for (final batch in batches) {
      try {
        await _lines.destroyBatch(batch);
      } on Exception catch (e) {
        _log.severe('Failed to destroy line batch', e);
      }
    }
  }

  /// Uploads one unit segment batch for [category].
  Future<LineBatch?> _createUnitSegment({
    required String category,
    required double widthPixels,
    required SceneColor color,
    LineDepthMode depthMode = LineDepthMode.tested,
    LineCap cap = LineCap.round,
  }) => _lines.createBatch(
    packLineSegments(_unitSegment, widthPixels: widthPixels),
    LineStyle(
      widthPixels: widthPixels,
      color: linearRgbaOf(color),
      depthMode: depthMode,
      cap: cap,
    ),
    category: category,
  );

  /// Creates one callout leader or border segment and registers it.
  ///
  /// Callouts draw on top of the scene in the transparent pass, so
  /// Filament render priority alone orders them against each other. Returns
  /// the batch for per-frame opacity updates, or null when the line
  /// materials are not loaded.
  Future<LineBatch?> _createCalloutSegment({
    required String objectId,
    required String category,
    required EntityUpdateType updateType,
    required double lineWidthPx,
    required SceneColor color,
    LineCap cap = LineCap.round,
  }) async {
    final batch = await _createUnitSegment(
      category: category,
      widthPixels: lineWidthPx,
      color: color,
      depthMode: LineDepthMode.onTop,
      cap: cap,
    );
    if (batch == null) return null;
    for (final asset in batch.assets) {
      _registry.register(
        SceneEntityHandle(
          asset: asset,
          category: category,
          updateType: updateType,
          objectId: objectId,
        ),
      );
    }

    return batch;
  }

  /// Creates the segment pool of [element], registered and placed under
  /// [category].
  ///
  /// The pool holds a unit segment batch for every line the dimension can
  /// emit. Each frame moves the segments onto its lines and hides the
  /// rest. Its label is made on the first frame that shows it.
  Future<_DimensionState> _createDimensionState(
    DimensionElement element, {
    required String category,
  }) async {
    final color = _styles.colorOf(_setup.dimensionKey);
    final slots = <_SegmentSlot>[];
    for (var i = 0; i < DimensionElement.maxLines; i++) {
      final batch = await _createUnitSegment(
        category: category,
        widthPixels: const DimensionStyle().lineWidth,
        color: color,
      );
      if (batch == null) continue;
      for (final asset in batch.assets) {
        _registry.register(
          SceneEntityHandle(
            asset: asset,
            category: category,
            updateType: .dimensionSegment,
            objectId: 'dimension_${element.id}_$i',
          ),
        );
      }
      slots.add(_SegmentSlot(batch));
    }
    await _adopt(category, [for (final slot in slots) ...slot.batch.assets]);

    return _DimensionState(element, slots: slots);
  }

  /// Creates persistent unit line segment assets for the leader lines and
  /// border of a callout.
  ///
  /// Each asset is a single quad representing a line from (0,0,0) to
  /// (1,0,0). Each frame, its transform maps this canonical geometry to the
  /// segment's actual position.
  Future<void> _createLeaderAssets({
    required String calloutId,
    required String category,
    required SceneColor color,
    required double leaderWidth,
  }) async {
    if (_viewer == null) return;

    try {
      final batches = <LineBatch>[];

      // Leader line segments (angled + horizontal)
      for (final id in [
        'leader_angled_$calloutId',
        'leader_horizontal_$calloutId',
      ]) {
        final batch = await _createCalloutSegment(
          objectId: id,
          category: category,
          updateType: .leaderSegment,
          lineWidthPx: leaderWidth,
          color: color,
        );
        if (batch != null) batches.add(batch);
      }

      // Border segments (top, right, bottom, left). Square caps close the
      // corners where two sides meet.
      for (final side in ['top', 'right', 'bottom', 'left']) {
        final batch = await _createCalloutSegment(
          objectId: 'border_${side}_$calloutId',
          category: category,
          updateType: .borderSegment,
          lineWidthPx: _setup.calloutBorderWidth,
          color: color,
          cap: LineCap.square,
        );
        if (batch != null) batches.add(batch);
      }

      // Positioned each frame in the callout's frame, like the callout.
      await _adopt(category, [for (final batch in batches) ...batch.assets]);
      _calloutAssets++;

      // Store the batches and color for per-frame opacity updates.
      if (batches.isNotEmpty) {
        _calloutBatches[calloutId] = batches;
        _calloutColors[calloutId] = color;
      }
    } on Exception catch (e) {
      _log.severe('Failed to create callout leader assets: $e');
    }
  }

  /// Returns a Filament transform that maps the canonical unit line
  /// segment (0,0,0)→(1,0,0) to the segment [from]→[to].
  ///
  /// The Filament vertex shader applies this model transform to both
  /// the position attribute and CUSTOM0 (other endpoint), so screen-space
  /// width calculations work correctly.
  Matrix4 _segmentTransform(vm.Vector3 from, vm.Vector3 to) =>
      _setup.space.transform(lineSegmentTransform(from, to));

  @override
  void setCameraState({
    required vm.Vector3 position,
    required vm.Vector3 target,
  }) {
    if (!_initialized) return;

    // The camera sits where the scene puts it, so the side the scene looks
    // from is the side the frame shows. The basis is built in the scene's
    // convention, so a top view keeps the convention's screen up. Its up
    // axis is what lookAt needs, so the Filament camera and the billboards
    // share one basis.
    final space = _setup.space;
    _camera = CameraBasis.lookAt(
      position: position,
      target: target,
      convention: space.convention,
    );
    _cameraTarget = target.clone();
    final camera = _activeCamera;
    if (camera == null) return;
    final filamentPos = space.point(position);
    final filamentTarget = space.point(target);
    final up = space.point(_camera.up);

    camera.lookAt(
      Vector3(filamentPos.x, filamentPos.y, filamentPos.z),
      focus: Vector3(filamentTarget.x, filamentTarget.y, filamentTarget.z),
      up: Vector3(up.x, up.y, up.z),
    );
  }

  @override
  void prepareFrame(FrameContext context) {
    if (!_initialized || _viewer == null) return;

    // Place movable segments at their stored endpoints.
    final movableSegments = _registry.byUpdateType(.movableSegment);
    if (movableSegments.isNotEmpty) _placeMovableSegments(movableSegments);

    // Project through the frame's lens and viewport, and draw lines at its
    // pixel scale, when either differs from what the engine holds.
    final size = context.viewportSize;
    final fov = context.verticalFovRadians;
    final height = math.max(size.y, 1.0);
    final camera = _activeCamera;
    if (camera != null) {
      final aspect = size.x / height;
      // A viewport with no width or an unbounded one has no projection,
      // so the engine keeps the last one until the view has area again.
      final projectable = aspect.isFinite && aspect > 0;
      if (projectable && (fov != _projectedFov || aspect != _projectedAspect)) {
        _projectedFov = fov;
        _projectedAspect = aspect;
        unawaited(
          camera.setProjectionFromVerticalFieldOfView(
            vm.degrees(fov),
            kNear,
            _farPlane,
            aspect,
          ),
        );
      }
      final dpr = context.devicePixelRatio;
      if (dpr != _pixelScale) {
        _pixelScale = dpr;
        // Filament sizes lines from its own target resolution, so only the
        // logical-to-target scale goes to the line renderer.
        unawaited(_lines.setPixelScale(dpr));
      }
    }

    // Keep each billboard facing the camera at its pixel height.
    _billboards.placeAll(
      cameraIn: _cameraIn,
      verticalFovRadians: fov,
      viewportHeight: height,
    );
    if (_callouts.isNotEmpty) _updateCalloutTransforms(fov, height);
    if (_standing.isNotEmpty) _orderStandingCategories();

    // Keep each marker at its diameter in screen pixels.
    final markers = _registry.byUpdateType(.marker);
    if (markers.isNotEmpty) _updateMarkerTransforms(markers, fov, height);

    // Rebuild the ground grids and dimensions for this camera.
    _updateMeasurements(fov, size.x, height);
  }

  /// Rebuilds every ground grid and dimension from the camera, seen
  /// through a lens of [fov] radians onto a [width] by [height] viewport.
  ///
  /// A ground grid redraws only when its step changes, since its lines lie
  /// at fixed world positions for a step. A dimension moves its segment
  /// pool onto this frame's lines and places its label. Each works in its
  /// category's frame, as its assets are placed.
  void _updateMeasurements(double fov, double width, double height) {
    for (final MapEntry(key: category, value: grounds)
        in _groundPlanes.entries) {
      final camera = _cameraIn(category);
      final target = _targetIn(category);
      for (final ground in grounds) {
        final grid = ground.tracker.frame(
          camera: camera,
          target: target,
          verticalFovRadians: fov,
          viewportHeight: height,
          text: _setup.groundLabelText,
          style: _styles,
        );
        if (grid == null) continue;
        ground.tracker.drawing(grid, style: _styles);
        _redrawGround(category, ground, grid);
      }
    }

    if (_dimensions.isEmpty) return;
    final viewport = vm.Vector2(width, height);
    for (final MapEntry(key: category, value: dimensions)
        in _dimensions.entries) {
      for (final dimension in dimensions) {
        _placeDimension(category, dimension, fov, viewport);
      }
    }
  }

  /// Returns the camera target expressed in [category]'s frame, as
  /// [_cameraIn] expresses the camera.
  vm.Vector3 _targetIn(String category) =>
      _categoryTransforms[category]?.inverse.transformed3(_cameraTarget) ??
      _cameraTarget;

  /// Redraws [ground]'s grid as [grid], after any redraw in flight. The
  /// newest grid wins.
  void _redrawGround(String category, _GroundState ground, GroundGrid grid) {
    ground.pending = grid;
    if (ground.redrawing) return;
    ground.redrawing = true;
    _pendingGroundRebuild = _serialized(
      () => _drainGroundRedraws(category, ground),
    );
  }

  /// Draws [ground]'s pending grids until none is left, each with the fill
  /// under it, swapping each in for the assets of the one before.
  ///
  /// Runs under the update lock, so a category teardown waits for it. A
  /// ground plane whose category was torn down before the lock was taken
  /// draws nothing. Each redraw tracks its line batches and fill instances
  /// under a category of its own, so the one before it releases its own
  /// alone.
  Future<void> _drainGroundRedraws(String category, _GroundState ground) async {
    try {
      for (var grid = ground.pending; grid != null; grid = ground.pending) {
        ground.pending = null;
        final viewer = _viewer;
        if (viewer == null ||
            !(_groundPlanes[category]?.contains(ground) ?? false)) {
          return;
        }

        final drawing = ground.nextCategory();
        final result = await _converter.convertCategory(
          viewer,
          SceneCategory(
            name: category,
            elements: [for (final p in grid.primitives) PrimitiveElement(p)],
          ),
          categoryName: drawing,
          groundFade: ground.fade,
        );
        final fill = await _converter.convertGroundFill(
          viewer,
          ground.tracker.element,
          fade: ground.fade,
          categoryName: drawing,
        );

        final assets = [...result.assets, ?fill];
        for (final asset in assets) {
          _registry.register(
            SceneEntityHandle(
              asset: asset,
              category: category,
              updateType: .none,
            ),
          );
        }
        _trackBillboards(category, result.billboardMetadata);
        await _adopt(category, assets);

        final old = ground.assets;
        final oldCategory = ground.drawnCategory;
        ground
          ..assets = assets
          ..drawnCategory = drawing;
        await _releaseGround(viewer, category, old, oldCategory);
      }
    } on Exception catch (e) {
      _log.severe('Failed to redraw ground grid: $e');
    } finally {
      ground.redrawing = false;
    }
  }

  /// Destroys a superseded ground grid's [assets], drawn under
  /// [drawnCategory], and then its fill instances.
  Future<void> _releaseGround(
    ThermionViewer viewer,
    String category,
    List<ThermionAsset<dynamic>> assets,
    String? drawnCategory,
  ) async {
    for (final asset in assets) {
      _registry.removeByAsset(category, asset);
      _forgetBillboard(asset);
    }
    final others = [
      for (final asset in assets)
        if (_lines.batchOf(asset) == null) asset,
    ];
    await _destroyLineBatchesOf(assets);
    var destroyed = true;
    for (final asset in others) {
      try {
        await viewer.destroyAsset(asset);
      } on Exception catch (e) {
        destroyed = false;
        _log.severe('Failed to destroy ground grid asset', e);
      }
    }
    if (drawnCategory == null) return;
    await _lines.destroyCategory(drawnCategory);
    await _releaseGroundFills(drawnCategory, destroyed: destroyed);
  }

  /// Moves [dimension]'s segment pool onto this frame's lines, hides the
  /// segments it leaves empty, and places its label, all in [category]'s
  /// frame, seen through a lens of [fov] radians onto [viewport].
  void _placeDimension(
    String category,
    _DimensionState dimension,
    double fov,
    vm.Vector2 viewport,
  ) {
    final space = _setup.space;
    final camera = _cameraIn(category);
    final frame = DimensionFrame.of(
      dimension.element.build(
        camera: camera,
        verticalFovRadians: fov,
        viewportSize: viewport,
        text: _setup.dimensionLabelText,
      ),
    );
    for (var i = 0; i < dimension.slots.length; i++) {
      final slot = dimension.slots[i];
      final transform = frame.segmentTransform(i);
      final shown = transform != null;
      if (shown != slot.visible) {
        slot.visible = shown;
        unawaited(slot.batch.setVisible(shown));
      }
      if (transform == null) continue;
      unawaited(slot.batch.setTransform(space.transform(transform)));
    }

    final label = frame.label;
    final labelAsset = dimension.label;
    if (label == null) {
      // Collapse the quad to a point until the dimension shows again.
      labelAsset?.setTransform(
        space.transform(vm.Matrix4.zero()..setEntry(3, 3, 1)),
      );
      return;
    }
    if (labelAsset == null) {
      _createDimensionLabel(category, dimension, label.content);
      return;
    }
    final worldUnitsPerPixel = ScreenSpaceUtils.worldUnitsPerPixelAt(
      label.anchor,
      camera,
      fov,
      viewport.y,
    );
    if (worldUnitsPerPixel == null) return;
    labelAsset.setTransform(
      space.transform(
        billboardPlacement(
          label,
          camera,
          worldUnitsPerPixel,
          convention: space.convention,
        ),
      ),
    );
  }

  /// Makes [dimension]'s label from [content] once, under the update lock.
  ///
  /// The value text is fixed for the dimension's points, so one texture
  /// serves every frame.
  void _createDimensionLabel(
    String category,
    _DimensionState dimension,
    BillboardContent content,
  ) {
    if (dimension.labelRequested) return;
    dimension.labelRequested = true;
    unawaited(
      _serialized(() async {
        final viewer = _viewer;
        if (viewer == null ||
            !(_dimensions[category]?.contains(dimension) ?? false)) {
          return;
        }
        try {
          final result = await _converter.createDimensionLabel(
            viewer,
            content,
            _setup.dimensionKey,
          );
          if (result == null) return;
          _registry.register(
            SceneEntityHandle(
              asset: result.asset,
              category: category,
              updateType: .none,
              objectId: 'dimension_label_${dimension.element.id}',
            ),
          );
          await _adopt(category, [result.asset]);
          dimension.label = result.asset;
        } on Exception catch (e) {
          _log.severe('Failed to create dimension label: $e');
        }
      }),
    );
  }

  /// Sets each marker's transform from `MarkerFactory.transform`, which
  /// scales its unit sphere to its pixel diameter at its depth, through a
  /// lens of [fov] radians.
  void _updateMarkerTransforms(
    List<SceneEntityHandle<ThermionAsset<dynamic>>> handles,
    double fov,
    double viewportHeight,
  ) {
    final cameras = <String, CameraBasis>{};
    for (final handle in handles) {
      final marker = handle.metadata! as MarkerPrimitive;
      // A marker's transform is local to its category's root.
      final camera = cameras[handle.category] ??= _cameraIn(handle.category);
      final transform = MarkerFactory.transform(
        marker,
        camera,
        fov,
        viewportHeight,
      );
      if (transform == null) continue; // On or behind the camera plane.
      handle.asset.setTransform(_setup.space.transform(transform));
    }
  }

  /// Places every callout's label and leader for the current camera.
  ///
  /// A callout's label keeps its content's height in screen pixels at the
  /// end of a leader rebuilt from its anchor. Its anchor and transforms are
  /// local to its category's root, so each is computed with the camera
  /// expressed in its category's frame. The camera sees through a lens of
  /// [fov] radians.
  void _updateCalloutTransforms(double fov, double viewportHeight) {
    final cameras = <String, CameraBasis>{};

    // Collect callout distances for depth-ordering and opacity.
    final calloutDistances = <String, double>{};

    for (final MapEntry(key: asset, value: (:meta, :category))
        in _callouts.entries) {
      final billboard = meta.billboard;
      final anchor = billboard.anchor;
      final camera = cameras[category] ??= _cameraIn(category);

      // Size by depth along the view axis, not straight-line distance:
      // distance oversizes off-axis callouts by 1/cos of their angle.
      // Null means the anchor is behind the camera.
      final worldUnitsPerPixel = ScreenSpaceUtils.worldUnitsPerPixelAt(
        anchor,
        camera,
        fov,
        viewportHeight,
      );
      if (worldUnitsPerPixel == null) continue;

      // The quad is one unit tall, so this keeps the content's pixel height.
      final scale = billboard.content.heightPixels * worldUnitsPerPixel;

      final calloutId = meta.calloutId!;
      // The opacity fade and draw order use straight-line distance.
      final distance = ScreenSpaceUtils.calculateCameraDistance(
        camera.position,
        anchor,
      );
      calloutDistances[calloutId] = distance;
      final opacity = computeCalloutOpacity(distance) * billboard.opacity;
      _updateCalloutBillboard(
        asset,
        meta,
        (scale: scale, worldUnitsPerPixel: worldUnitsPerPixel),
        opacity,
        camera,
      );
      _applyCalloutOpacity(calloutId, opacity);
    }

    // Depth-order callouts: farthest behind, closest on top.
    _updateCalloutPriorities(calloutDistances);
  }

  /// Rebuilds a callout's leader from its anchor, places the label at the
  /// leader's end, and moves the leader and border segments onto it.
  ///
  /// `computeCalloutLeaderGeometry`, `createCalloutLeaderLines`, and
  /// `createCalloutLabel` give the geometry; only the Thermion asset
  /// placement happens here.
  void _updateCalloutBillboard(
    ThermionAsset<dynamic> asset,
    BillboardMetadata meta,
    ({double scale, double worldUnitsPerPixel}) size,
    double opacity,
    CameraBasis camera,
  ) {
    final billboard = meta.billboard;
    final quadrant = meta.calloutQuadrant;
    final calloutId = meta.calloutId!;
    final scale = size.scale;

    final leader = computeCalloutLeaderGeometry(
      anchor: billboard.anchor,
      cameraRight: camera.right,
      cameraUp: camera.up,
      worldUnitsPerPixel: size.worldUnitsPerPixel,
      quadrant: quadrant,
      style: meta.leaderStyle,
    );

    // The label is a viewer-facing billboard at the leader's end. Its quad
    // carries the label's alignment, so the transform's origin is the
    // label's anchor.
    final label = createCalloutLabel(
      leader: leader,
      quadrant: quadrant,
      content: billboard.content,
      key: billboard.key,
      opacity: opacity,
    );
    asset.setTransform(
      _setup.space.transform(
        billboardTransform(
          position: label.anchor,
          camera: camera,
          scale: scale,
        ),
      ),
    );

    // Each persistent leader segment's canonical (0,0,0)→(1,0,0) geometry
    // is mapped onto the leader by its transform alone.
    final [angled, horizontal] = createCalloutLeaderLines(
      leader: leader,
      key: billboard.key,
      opacity: opacity,
    );
    final angledId = 'leader_angled_$calloutId';
    final horizontalId = 'leader_horizontal_$calloutId';
    for (final h in _registry.byUpdateType(.leaderSegment)) {
      if (h.objectId == angledId) {
        h.asset.setTransform(_segmentTransform(angled.start, angled.end));
      } else if (h.objectId == horizontalId) {
        h.asset.setTransform(
          _segmentTransform(horizontal.start, horizontal.end),
        );
      }
    }

    // Position border segments around the billboard quad.
    final borderHandles = _registry.byUpdateType(.borderSegment);
    if (borderHandles.isEmpty) return;

    // Lift the border slightly toward the camera so its segments don't
    // z-fight with the label quad (which has depthWrite disabled).
    const borderZOffset = 0.001;
    final content = billboard.content;
    final corners = calloutLabelCorners(
      labelEdge: label.anchor,
      quadrant: quadrant,
      aspectRatio: content.widthPixels / content.heightPixels,
      scale: scale,
      camera: camera,
      towardViewer: borderZOffset,
    );
    final bl = corners.bottomLeft;
    final br = corners.bottomRight;
    final tr = corners.topRight;
    final tl = corners.topLeft;
    final sides = {
      'border_top_$calloutId': (tl, tr),
      'border_right_$calloutId': (tr, br),
      'border_bottom_$calloutId': (br, bl),
      'border_left_$calloutId': (bl, tl),
    };

    for (final h in borderHandles) {
      final side = sides[h.objectId];
      if (side == null) continue;
      h.asset.setTransform(_segmentTransform(side.$1, side.$2));
    }
  }

  /// Draws each category that stands above its origin after the rest of
  /// the translucent scene while the camera is above the origin, and
  /// before it while the camera is below (§spec:tool-activity-glyphs).
  ///
  /// Filament orders translucent renderables as wholes, so a fixed order
  /// is right from one side only. The camera crossing the origin's height
  /// flips it, which costs engine calls on that frame only.
  void _orderStandingCategories() {
    final viewer = _viewer!;
    final up = _setup.space.convention.up.index;
    for (final MapEntry(key: name, value: assets) in _standing.entries) {
      final below = _cameraIn(name).position[up] < 0;
      if (_viewedFromBelow[name] == below) continue;
      _viewedFromBelow[name] = below;
      final priority = below
          ? ThermionObjectConverter.translucentMeshUndersidePriority
          : ThermionObjectConverter.translucentMeshPriority;
      for (final asset in assets) {
        unawaited(viewer.setPriority(asset.entity, priority));
      }
    }
  }

  /// Applies Filament render priorities to callouts by distance.
  ///
  /// Uses [drawRanksByDistance] to sort by distance (farthest = lowest
  /// priority = renders behind closer callouts). Depth culling is disabled
  /// on all callout materials so they ignore the opaque-pass depth buffer;
  /// priority is the sole mechanism for inter-callout ordering.
  void _updateCalloutPriorities(Map<String, double> calloutDistances) {
    final viewer = _viewer;
    if (viewer == null || calloutDistances.isEmpty) return;

    final priorities = drawRanksByDistance(
      calloutDistances,
      maxRank: _maxCalloutPriority,
    );
    if (_prioritizedCalloutAssets == _calloutAssets &&
        _mapEquals(priorities, _lastCalloutPriorities)) {
      return;
    }
    _lastCalloutPriorities = priorities;
    _prioritizedCalloutAssets = _calloutAssets;

    // Apply priority to billboard + leader assets for each callout.
    for (final MapEntry(key: calloutId, value: priority)
        in priorities.entries) {
      // Billboard
      for (final bEntry in _callouts.entries) {
        if (bEntry.value.meta.calloutId == calloutId) {
          viewer.setPriority(bEntry.key.entity, priority);
          break;
        }
      }

      // Leader line segments
      final angledId = 'leader_angled_$calloutId';
      final horizontalId = 'leader_horizontal_$calloutId';
      for (final h in _registry.byUpdateType(.leaderSegment)) {
        if (h.objectId == angledId || h.objectId == horizontalId) {
          viewer.setPriority(h.asset.entity, priority);
        }
      }

      // Border segments
      final borderSuffix = '_$calloutId';
      for (final h in _registry.byUpdateType(.borderSegment)) {
        final id = h.objectId ?? '';
        if (id.startsWith('border_') && id.endsWith(borderSuffix)) {
          viewer.setPriority(h.asset.entity, priority);
        }
      }
    }
  }

  /// Returns whether two priority maps hold the same entries.
  static bool _mapEquals(Map<String, int> a, Map<String, int> b) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) return false;
    }

    return true;
  }

  /// Applies a callout's opacity to its leader and border lines.
  ///
  /// [opacity] is [computeCalloutOpacity] of the anchor's distance times the
  /// callout's own opacity. Sets it as the alpha of the callout's chrome
  /// color on every batch, and skips the update if opacity hasn't changed
  /// by [_calloutOpacityStep].
  void _applyCalloutOpacity(String calloutId, double opacity) {
    final batches = _calloutBatches[calloutId];
    if (batches == null || batches.isEmpty) return;

    final lastOpacity = _lastCalloutOpacity[calloutId];
    if (lastOpacity != null &&
        (opacity - lastOpacity).abs() < _calloutOpacityStep) {
      return;
    }
    _lastCalloutOpacity[calloutId] = opacity;

    // The colour is stored with the batches, so a batch has one.
    final chrome = linearRgbaOf(_calloutColors[calloutId]!);
    final color = LinearRgba(chrome.r, chrome.g, chrome.b, opacity);
    for (final batch in batches) {
      unawaited(batch.setColor(color));
    }
  }

  /// Tracks the callout [calloutId] of [category] for in-place text
  /// redraws when its label is live text drawn into [texture], and draws
  /// the newest text set for it when that differs from the built label.
  void _trackLiveCallout(
    String calloutId,
    BillboardMetadata meta,
    Texture<dynamic>? texture, {
    required String category,
  }) {
    final content = meta.billboard.content;
    final rasterizer = _services.rasterizer;
    // The converter allocated the texture at this size.
    final size = rasterizer.liveTextureSize(content);
    if (texture == null || size == null) return;
    _liveCallouts[calloutId] = (
      texture: texture,
      size: size,
      content: content,
      key: meta.billboard.key,
      category: category,
    );
    // Text newer than the build redraws in place; the rasterizer reads the
    // built content's text, so the renderer never reads the app's type.
    final text = _calloutTexts[calloutId];
    if (text != null && text != rasterizer.textOf(content)) {
      _queueCalloutText(calloutId, text);
    }
  }

  @override
  void updateCalloutText(String calloutId, String text) {
    if (_calloutTexts[calloutId] == text) return;
    _calloutTexts[calloutId] = text;
    if (_liveCallouts.containsKey(calloutId)) {
      _queueCalloutText(calloutId, text);
    }
  }

  /// Queues [text] for the callout [calloutId] and starts redrawing when
  /// idle.
  ///
  /// One redraw in flight; newer text replaces whatever is queued, so
  /// redraws neither overlap nor fall behind (§spec:live-label-textures).
  void _queueCalloutText(String calloutId, String text) {
    _queuedCalloutTexts[calloutId] = text;
    _calloutRedraw ??= _drainCalloutRedraws();
  }

  /// Redraws queued text until none is left, one redraw at a time.
  Future<void> _drainCalloutRedraws() async {
    try {
      while (_queuedCalloutTexts.isNotEmpty) {
        final MapEntry(key: calloutId, value: text) =
            _queuedCalloutTexts.entries.first;
        _queuedCalloutTexts.remove(calloutId);
        await _updateCalloutTextureInPlace(calloutId, text);
      }
    } finally {
      _calloutRedraw = null;
    }
  }

  /// Updates the label of the callout [calloutId] by rendering new pixels
  /// into its existing GPU texture via `setImage()`.
  ///
  /// The texture, material binding, and quad geometry remain unchanged, so
  /// there is no destroy/create cycle. Rendering the pixels is asynchronous,
  /// though, and the category that owns the callout can be torn down or
  /// rebuilt meanwhile; the pixels are then for a texture that is gone, and
  /// the update is dropped.
  Future<void> _updateCalloutTextureInPlace(
    String calloutId,
    String text,
  ) async {
    final callout = _liveCallouts[calloutId];
    if (callout == null || _viewer == null) return;

    try {
      final image = await _services.rasterizer.rasterize(
        callout.content,
        key: callout.key,
        styles: _styles,
        size: callout.size,
        text: text,
      );

      if (image == null ||
          !identical(callout.texture, _liveCallouts[calloutId]?.texture)) {
        return;
      }

      await ThermionBillboards.writeImage(callout.texture, image);
    } on Exception catch (e) {
      _log.severe('Failed to update callout texture in-place: $e');
    }
  }

  @override
  void dispose() {
    unawaited(_services.programLines.dispose());
    final viewer = _viewer;
    if (viewer != null) {
      // Forget the tracked assets; disposing the viewer destroys them.
      _registry.clear();
      _billboards.clear();
      _callouts.clear();
      _liveCallouts.clear();
      _calloutTexts.clear();
      _queuedCalloutTexts.clear();
      _lastCalloutPriorities = {};
      _calloutBatches.clear();
      _calloutColors.clear();
      _lastCalloutOpacity.clear();
      _groundPlanes.clear();
      _dimensions.clear();
      _lineBatches.clear();
      _builtPrograms.clear();
      final roots = List.of(_categoryRoots.values);
      _categoryRoots.clear();

      _viewer = null;
      unawaited(_releaseRenderer(viewer, roots));
    }

    // A later viewer's camera starts with nothing applied.
    _activeCamera = null;
    _projectedFov = null;
    _projectedAspect = null;
    _pixelScale = null;
    _initialized = false;
  }

  /// Releases the renderer's native resources in the order Filament
  /// requires: it refuses to destroy a material instance a renderable still
  /// uses, or a material while an instance of it lives. The line service
  /// destroys its batches, their instances and its materials while the
  /// viewer lives; disposing the viewer destroys the other assets, then the
  /// category roots they hung under go, then the mesh materials destroy
  /// their instances and material, and the ground fill materials theirs.
  Future<void> _releaseRenderer(
    ThermionViewer viewer,
    List<ThermionEntity> roots,
  ) async {
    await _lines.dispose();
    await viewer.dispose();
    final app = _app;
    if (app != null) {
      for (final root in roots) {
        await app.destroyEntity(root);
      }
    }
    await _services.meshMaterials.dispose();
    await _services.groundFills.dispose();
  }

  /// Creates one unit segment per segment of [element], placed each
  /// frame from the stored endpoints.
  ///
  /// Follows the same canonical unit-line pattern as leader lines:
  /// geometry created once and placed by its transform each frame.
  Future<void> _createMovableSegments(
    String category,
    MovableSegmentsElement element,
  ) async {
    if (_viewer == null) return;
    final newest = _newestEndpoints[category];
    final segments = _MovableSegments(
      endpoints: newest != null && newest.length == element.segments.length
          ? newest
          : [
              for (final segment in element.segments)
                (segment.start, segment.end),
            ],
      color: _styles.colorOf(element.key),
      opacity: _newestOpacity[category] ?? element.opacity,
    );
    _movableSegments[category] = segments;
    final widthPixels = _styles.lineStyleOf(element.key).widthPixels;

    try {
      for (var i = 0; i < element.segments.length; i++) {
        final batch = await _createUnitSegment(
          category: category,
          widthPixels: widthPixels,
          color: segments.color,
        );
        if (batch == null) return;

        // Register each pass with the segment index for per-frame
        // transform lookup.
        for (final asset in batch.assets) {
          _registry.register(
            SceneEntityHandle(
              asset: asset,
              category: category,
              updateType: .movableSegment,
              objectId: element.segments[i].id,
              metadata: i,
            ),
          );
        }
      }
      if (segments.opacity != 1.0) {
        await _lines.dimCategory(category, segments.color, segments.opacity);
      }
    } on Exception catch (e) {
      _log.severe('Failed to create movable segments of $category: $e');
    }
  }

  /// Scales the RGB of the segments' color by [opacity], which matches true
  /// opacity over a black background.
  @override
  void setCategoryOpacity(String name, double opacity) {
    _newestOpacity[name] = opacity;
    final segments = _movableSegments[name];
    if (segments == null) {
      // A caller sets the opacity of a category whether or not it holds
      // segments at the moment, so this is routine.
      _log.fine('Category opacity unsupported: $name');
      return;
    }
    if (opacity == segments.opacity) return;
    segments.opacity = opacity;

    unawaited(_lines.dimCategory(name, segments.color, opacity));
  }

  @override
  void updateLineEndpoints(
    String name,
    List<(vm.Vector3, vm.Vector3)> endpoints,
  ) {
    _newestEndpoints[name] = endpoints;
    final segments = _movableSegments[name];
    if (segments == null) {
      _log.warning('Line endpoint update unsupported: $name');
      return;
    }
    if (endpoints.length != segments.endpoints.length) {
      _log.warning(
        'Endpoint update count mismatch: '
        '${endpoints.length} vs ${segments.endpoints.length}',
      );

      return;
    }
    // The caller builds a fresh list for every update, so the renderer
    // keeps it rather than copying it on each position report.
    segments.endpoints = endpoints;
  }

  /// Places each movable segment of [handles] at its stored endpoints,
  /// converted to Filament space.
  void _placeMovableSegments(
    List<SceneEntityHandle<ThermionAsset<dynamic>>> handles,
  ) {
    for (final handle in handles) {
      final endpoints = _movableSegments[handle.category]?.endpoints;
      final index = handle.metadata! as int;
      if (endpoints == null || index >= endpoints.length) continue;

      final (start, end) = endpoints[index];
      handle.asset.setTransform(_segmentTransform(start, end));
    }
  }
}

/// The movable segments of one category: where each is placed, and the
/// color and opacity they draw at.
class _MovableSegments {
  _MovableSegments({
    required this.endpoints,
    required this.color,
    required this.opacity,
  });

  /// Start and end of each segment, replaced by each endpoint update.
  List<(vm.Vector3, vm.Vector3)> endpoints;

  /// The color the segments draw in at full opacity.
  final SceneColor color;

  /// Last-applied opacity, to skip redundant material updates.
  double opacity;
}

/// A callout whose label redraws in place: the texture its label draws
/// into, the texture's size in pixels, and the callout's category
/// (§spec:live-label-textures).
typedef _LiveCallout = ({
  Texture<dynamic> texture,
  BillboardTextureSize size,
  BillboardContent content,
  Object? key,
  String category,
});

/// A ground plane the renderer redraws when its step changes.
class _GroundState {
  _GroundState(
    this.tracker, {
    required this.fade,
    required this.materialCategory,
  });

  final GroundGridTracker tracker;

  /// Where the grid's line style and its fill fade it out, per pixel.
  final GroundFadeParameters fade;

  /// Prefix of the categories each redraw tracks its line batches and
  /// fill instances under, apart from the owning category.
  final String materialCategory;

  int _generation = 0;

  /// The category of the grid on screen, or null before the first draw.
  String? drawnCategory;

  /// Returns a fresh category for the next redraw, so releasing the one
  /// before it leaves the new grid's batches and instances alone.
  String nextCategory() => '$materialCategory#${_generation++}';

  /// Assets of the grid and its fill on screen.
  List<ThermionAsset<dynamic>> assets = const [];

  /// The newest grid waiting to be drawn.
  GroundGrid? pending;

  /// Whether a redraw is queued or running.
  bool redrawing = false;
}

/// A dimension's segment pool and label.
class _DimensionState {
  _DimensionState(this.element, {required this.slots});

  final DimensionElement element;
  final List<_SegmentSlot> slots;

  /// The value text, once made.
  ThermionAsset<dynamic>? label;

  /// Whether the label has been asked for.
  bool labelRequested = false;
}

/// One pool segment: a unit segment batch placed each frame.
class _SegmentSlot {
  _SegmentSlot(this.batch);

  final LineBatch batch;

  /// Whether the segment shows; segments start shown.
  bool visible = true;
}
