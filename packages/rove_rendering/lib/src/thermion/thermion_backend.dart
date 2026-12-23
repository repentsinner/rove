import 'dart:async';
import 'dart:io' show Platform;

import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:material_ui/material_ui.dart' hide Texture;
import 'package:tech_lines/tech_lines.dart' show AssetLoader;
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:tech_vis_thermion/tech_vis_thermion.dart';
import 'package:thermion_flutter/thermion_flutter.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../visualizer_theme.dart';
import 'cnc_scene_drawing.dart';
import 'gpu_frame_time.dart';
import 'thermion_label_text_resolver.dart';
import 'tool_indicator_material_service.dart';

/// Creates the viewer through Thermion's Flutter plugin.
Future<ThermionViewer> _createFlutterViewer() {
  // Pin Vulkan on Linux. Thermion defaults Linux to OpenGL, whose
  // presentation path hands Flutter the GL-rendered texture without
  // compensating for GL's bottom-left origin, so the whole viewport
  // renders vertically mirrored. Vulkan (top-left origin, and where
  // upstream's Linux work is focused) renders correctly. Every other
  // platform keeps thermion's default: Windows already defaults to
  // Vulkan; macOS/iOS are Metal-only; Android is GL-only.
  if (Platform.isLinux) {
    ThermionFlutterPlugin.instance.setOptions(
      const ThermionFlutterOptions(
        nativeOptions: NativeOptions(backend: Backend.VULKAN),
      ),
    );
  }

  return ThermionFlutterPlugin.createViewer();
}

/// The CNC scene's renderer: a [ThermionSceneRenderer] over the CNC
/// scene's coordinates, lights, line source and materials, shown through a
/// Flutter texture widget.
///
/// It creates the viewer through Thermion's Flutter plugin and reports the
/// GPU time of recent frames. The drawing itself is the scene renderer's.
class ThermionBackend implements CncSceneRendererBackend {
  /// A backend that loads its materials through [loadAsset] and sets
  /// labels with [labelText], rasterizing them with it.
  ///
  /// [loadAsset] returns an asset's bytes by its key and rejects a material
  /// Filament cannot parse, as `loadBundledMaterial` does. The app passes
  /// the resolver the scene composer measures with, so a label is drawn at
  /// the size it was composed at. Defaults to a resolver in the classic
  /// theme.
  ThermionBackend({
    required AssetLoader loadAsset,
    ThermionLabelTextResolver? labelText,
  })
    // One resolver for both roles, so measuring and rasterizing share it.
    : this._(
         _assemble(
           loadAsset: loadAsset,
           labels: labelText ?? ThermionLabelTextResolver(),
         ),
       );

  /// A backend over an existing [viewer], treated as initialized, so tests
  /// can drive scene updates and frames without the Filament runtime.
  /// [filamentApp] stands in for the running Filament app, and the
  /// material services for the ones the backend would load.
  @visibleForTesting
  ThermionBackend.withViewer(
    ThermionViewer viewer, {
    required ThermionObjectConverter converter,
    FilamentApp<dynamic>? filamentApp,
    SceneLineService? lines,
    ToolIndicatorMaterialService? toolIndicatorMaterials,
    GroundFillMaterialService? groundFillMaterials,
    LabelTextResolver? labelText,
    BillboardRasterizer? rasterizer,
    GeometryWorker? geometryWorker,
  }) : this._(
         _assemble(
           viewer: viewer,
           converter: converter,
           filamentApp: filamentApp,
           lines: lines,
           toolIndicatorMaterials: toolIndicatorMaterials,
           groundFillMaterials: groundFillMaterials,
           labelText: labelText,
           rasterizer: rasterizer,
           geometryWorker: geometryWorker,
         ),
       );

  /// A backend that creates its viewer with [createViewer] on
  /// [initialize], so tests can drive the setup without the Flutter
  /// plugin. The other parameters stand in as in [ThermionBackend.withViewer].
  @visibleForTesting
  ThermionBackend.withViewerFactory(
    Future<ThermionViewer> Function() createViewer, {
    required AssetLoader loadAsset,
    required ThermionObjectConverter converter,
    FilamentApp<dynamic>? filamentApp,
    SceneLineService? lines,
    ToolIndicatorMaterialService? toolIndicatorMaterials,
    GroundFillMaterialService? groundFillMaterials,
  }) : this._(
         _assemble(
           loadAsset: loadAsset,
           createViewer: createViewer,
           converter: converter,
           filamentApp: filamentApp,
           lines: lines,
           toolIndicatorMaterials: toolIndicatorMaterials,
           groundFillMaterials: groundFillMaterials,
         ),
       );

  /// A backend over the [parts] its public constructors assemble. The
  /// public constructors stay generative, so a test backend can extend
  /// this class.
  ThermionBackend._(_BackendParts parts)
    : labelText = parts.labelText,
      _filamentAppOverride = parts.filamentApp,
      _renderer = parts.renderer;

  /// Returns the parts of a backend: one label text resolver, shared with
  /// the CNC renderer built over it. A backend given a
  /// [viewer] starts initialized. [labels] stands in for whichever of
  /// [labelText] and [rasterizer] is not given.
  static _BackendParts _assemble({
    AssetLoader? loadAsset,
    Future<ThermionViewer> Function() createViewer = _createFlutterViewer,
    ThermionViewer? viewer,
    ThermionObjectConverter? converter,
    FilamentApp<dynamic>? filamentApp,
    SceneLineService? lines,
    ToolIndicatorMaterialService? toolIndicatorMaterials,
    GroundFillMaterialService? groundFillMaterials,
    ThermionLabelTextResolver? labels,
    LabelTextResolver? labelText,
    BillboardRasterizer? rasterizer,
    GeometryWorker? geometryWorker,
  }) {
    final text = labelText ?? labels ?? ThermionLabelTextResolver();

    return (
      labelText: text,
      filamentApp: filamentApp,
      renderer: _cncRenderer(
        loadAsset: loadAsset,
        createViewer: createViewer,
        viewer: viewer,
        services: _cncServices(
          converter: converter,
          lines: lines ?? cncSceneLines(),
          toolIndicatorMaterials:
              toolIndicatorMaterials ?? ToolIndicatorMaterialService(),
          groundFillMaterials:
              groundFillMaterials ??
              GroundFillMaterialService(groundFillMaterialAsset),
          rasterizer: rasterizer ?? labels ?? ThermionLabelTextResolver(),
          geometryWorker: geometryWorker ?? cncGeometryWorker(),
        ),
        setup: cncSceneSetup(text),
        filamentApp: filamentApp,
      ),
    );
  }

  /// Frames of timing Filament's renderer keeps. Its history queue holds
  /// 16 frames and a read returns at most 15, because the newest frame is
  /// still in flight. `Renderer.getMaxFrameHistorySize()` reports 32, which
  /// is not what the queue holds.
  static const gpuFrameHistoryCapacity = 16;

  static const _nanosecondsPerMicrosecond = 1000;

  /// Sets label text for the labels the renderer composes: ground grid
  /// coordinates and dimension values.
  final LabelTextResolver labelText;

  final FilamentApp<dynamic>? _filamentAppOverride;
  final ThermionSceneRenderer _renderer;

  /// The scene renderer this backend wraps, whose in-flight redraws tests
  /// await.
  @visibleForTesting
  ThermionSceneRenderer get renderer => _renderer;

  @override
  bool get isInitialized => _renderer.isInitialized;

  @override
  ViewCamera? get viewCamera => _renderer.viewCamera;

  /// The Filament app, or null when there is none.
  FilamentApp<dynamic>? get _app =>
      _filamentAppOverride ?? FilamentApp.instance;

  /// Returns the services that draw a CNC scene. The converter defaults to
  /// the CNC scene's, over the same line and material services.
  static ThermionSceneServices _cncServices({
    required ThermionObjectConverter? converter,
    required SceneLineService lines,
    required ToolIndicatorMaterialService toolIndicatorMaterials,
    required GroundFillMaterialService groundFillMaterials,
    required BillboardRasterizer rasterizer,
    required GeometryWorker geometryWorker,
  }) {
    final billboards = BillboardMaterialService();

    return ThermionSceneServices(
      converter:
          converter ??
          cncObjectConverter(
            lines,
            toolIndicatorMaterials,
            rasterizer: rasterizer,
            groundFillMaterialService: groundFillMaterials,
            billboardMaterialService: billboards,
          ),
      lines: lines,
      meshMaterials: toolIndicatorMaterials,
      groundFills: groundFillMaterials,
      billboardMaterials: billboards,
      rasterizer: rasterizer,
      programLines: geometryWorker,
    );
  }

  /// Returns the renderer of a CNC scene: over [viewer] when given, and
  /// otherwise one that creates its viewer with [createViewer].
  static ThermionSceneRenderer _cncRenderer({
    required AssetLoader? loadAsset,
    required Future<ThermionViewer> Function() createViewer,
    required ThermionViewer? viewer,
    required ThermionSceneServices services,
    required ThermionSceneSetup setup,
    required FilamentApp<dynamic>? filamentApp,
  }) {
    final styles = VisualizerTheme.createTheme(.classic);

    return viewer == null
        ? ThermionSceneRenderer(
            createViewer: createViewer,
            loadAsset: loadAsset!,
            services: services,
            setup: setup,
            styles: styles,
            filamentApp: filamentApp,
          )
        : ThermionSceneRenderer.withViewer(
            viewer,
            services: services,
            setup: setup,
            styles: styles,
            filamentApp: filamentApp,
          );
  }

  @override
  Future<bool> initialize() => _renderer.initialize();

  @override
  void setStyleResolver(SceneStyleResolver resolver) =>
      _renderer.setStyleResolver(resolver);

  @override
  Future<void> updateCategory(String name, SceneCategory? category) =>
      _renderer.updateCategory(name, category);

  @override
  Future<void> recolorCategory(String name, SceneCategory category) =>
      _renderer.recolorCategory(name, category);

  @override
  void setCategoryTransform(String name, vm.Matrix4 transform) =>
      _renderer.setCategoryTransform(name, transform);

  @override
  void setCategoryProgress(
    String name,
    double? cursor, {
    double? windowEnd,
    SceneColor? windowGlow,
  }) => _renderer.setCategoryProgress(
    name,
    cursor,
    windowEnd: windowEnd,
    windowGlow: windowGlow,
  );

  @override
  void setCategoryOpacity(String name, double opacity) =>
      _renderer.setCategoryOpacity(name, opacity);

  @override
  void updateLineEndpoints(
    String name,
    List<(vm.Vector3, vm.Vector3)> endpoints,
  ) => _renderer.updateLineEndpoints(name, endpoints);

  @override
  void setCameraState({
    required vm.Vector3 position,
    required vm.Vector3 target,
  }) => _renderer.setCameraState(position: position, target: target);

  @override
  void prepareFrame(FrameContext context) => _renderer.prepareFrame(context);

  @override
  void updateCalloutText(String calloutId, String text) =>
      _renderer.updateCalloutText(calloutId, text);

  @override
  void dispose() => _renderer.dispose();

  // ignore: avoid-unused-parameters
  void renderToCanvas(Canvas canvas, Size size) {
    throw UnsupportedError(
      'ThermionBackend uses widget rendering, not canvas rendering',
    );
  }

  /// Builds the rendered view: a spinner until the viewer exists, then the
  /// viewer's widget. The composition root hands this to the visualizer.
  Widget buildWidget() {
    final viewer = _renderer.viewer;
    if (viewer == null) {
      return const ColoredBox(
        color: Colors.black,
        child: Center(child: CircularProgressIndicator()),
      );
    }

    return ThermionWidget(viewer: viewer);
  }

  /// GPU time for the most recent frames the renderer drew, newest first.
  ///
  /// Filament reports a frame's GPU time a few frames after drawing it and
  /// returns fewer than [gpuFrameHistoryCapacity] frames, so a caller
  /// sampling across a run reads more often than that many frames take and
  /// drops frame ids it has seen. Frames
  /// the GPU has not timed are left out, as are frames a software backend
  /// reports as zero. Empty until the renderer exists.
  Future<List<GpuFrameTime>> recentGpuFrameTimes() async {
    final app = _app;
    if (app == null) return const [];

    final history = await app.getFrameInfoHistory(
      count: gpuFrameHistoryCapacity,
    );

    return [
      for (final frame in history)
        if (frame.gpuFrameDurationInNanos case final nanos? when nanos > 0)
          GpuFrameTime(
            frameId: frame.frameId,
            duration: Duration(
              microseconds: nanos ~/ _nanosecondsPerMicrosecond,
            ),
          ),
    ];
  }
}

/// The parts a backend's constructors share: one label text resolver, and
/// the renderer that labels through it.
typedef _BackendParts = ({
  LabelTextResolver labelText,
  FilamentApp<dynamic>? filamentApp,
  ThermionSceneRenderer renderer,
});
