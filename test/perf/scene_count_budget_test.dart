@Tags(['count-budget'])
library;

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_rendering/rove_rendering.dart';
import 'package:rove_rendering/src/thermion/cnc_scene_drawing.dart';
import 'package:rove_rendering/src/thermion/tool_indicator_material_service.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:thermion_flutter/thermion_flutter.dart'
    show FilamentApp, Geometry, Matrix4, ThermionAsset, ThermionViewer;
import 'package:tech_vis_thermion/tech_vis_thermion.dart'
    show GeometryWorker, GroundFillMaterialService;
import 'package:tech_lines/tech_lines.dart'
    show
        ConsumerStyle,
        LineBatch,
        LineDepthMode,
        LineStyle,
        PackedLines,
        ScreenLineRenderer;
import 'package:vector_math/vector_math_64.dart' as vm;

import '../../tools/generate_reference_program.dart' as reference;
import '../utils/count_baseline.dart';

class _MockViewer extends Mock implements ThermionViewer {}

/// A line renderer that records each batch in [uploads] as the package
/// uploads it: one geometry, with an instance for every further pass.
/// The ground grid style a counting renderer loads.
class _GroundGridStyle implements ConsumerStyle {
  @override
  String get name => 'ground_grid';
}

class _CountingLineRenderer implements ScreenLineRenderer {
  _CountingLineRenderer(this.uploads);

  final _Uploads uploads;

  @override
  Future<ConsumerStyle> loadStyle({
    required String bodyAsset,
    required String edgeAsset,
  }) async => _GroundGridStyle();

  @override
  Future<LineBatch> createPackedBatch(
    PackedLines packed,
    LineStyle style, {
    ConsumerStyle? consumerStyle,
  }) async {
    final passes = switch (style.depthMode) {
      LineDepthMode.onTop => 1,
      LineDepthMode.tested => 2,
      LineDepthMode.hiddenStyled => 3,
    };
    uploads.recordLines(packed, instances: passes - 1);

    return _InertLineBatch(
      [for (var i = 0; i < passes; i++) _InertAsset(uploads)],
      packed,
      uploads,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// A line batch that records its color rewrites in [uploads] and accepts
/// every other call.
class _InertLineBatch implements LineBatch {
  _InertLineBatch(this.assets, PackedLines packed, this.uploads)
    : vertexCount = packed.vertexCount,
      hasVertexColors = packed.hasVertexColors;

  final _Uploads uploads;

  @override
  final List<ThermionAsset<dynamic>> assets;

  @override
  final int vertexCount;

  @override
  final bool hasVertexColors;

  @override
  bool get colorsWritable => true;

  @override
  Future<bool> writeColors(Float32List colors) async {
    uploads.bufferRewrites++;

    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _MockToolIndicatorMaterialService extends Mock
    implements ToolIndicatorMaterialService {}

class _MockCameraDirectorService extends Mock
    implements CameraDirectorService {}

/// A processor that has parsed [text] in the power-on modes.
class _MockGCodeProcessingService extends Mock
    implements GCodeProcessingService {
  _MockGCodeProcessingService(String text)
    : _program = GCodeParser().parseString(text),
      currentParseKey = GCodeParseKey(
        program: GCodeFile(filename: 'reference_program.nc', content: text),
        startDistanceMode: .absolute,
        startUnits: .millimeters,
      );

  final GCodePath _program;

  @override
  final GCodeParseKey currentParseKey;

  @override
  Stream<GCodeProcessingEvent> get events => const Stream.empty();

  @override
  bool get hasValidFile => true;

  @override
  GCodePath? get currentParsedData => _program;
}

/// An input source the test drives by hand.
class _ManualInput implements SceneInputContributor {
  void Function(ScenePatch patch)? _onPatch;

  void push(ScenePatch patch) => _onPatch?.call(patch);

  @override
  void attach(void Function(ScenePatch patch) onPatch) => _onPatch = onPatch;

  @override
  void dispose() => _onPatch = null;
}

class _NoSnapshots implements SceneSnapshots {
  @override
  ExecutionTimeProfile? timeProfileFor(GCodeFile? program) => null;

  @override
  int get feedOverridePercent => fullOverridePercent;

  @override
  int get rapidOverridePercent => fullOverridePercent;

  @override
  bool get isOperational => false;

  @override
  String? get wcsLabel => 'G54';

  @override
  Map<String, ClearanceRoute> get currentRoutes => const {};

  @override
  List<Destination>? get destinations => null;
}

/// An asset that accepts the calls the backend makes and does nothing.
/// An asset that records the transforms set on it in [uploads].
class _InertAsset extends Fake implements ThermionAsset<dynamic> {
  _InertAsset([this.uploads]);

  final _Uploads? uploads;

  @override
  int get entity => 1;

  @override
  Future<void> setTransform(Matrix4 transform, {int? entity}) async =>
      uploads?.transforms++;
}

class _FakeGeometry extends Fake implements Geometry {}

/// A Filament app that hands out entities for category roots and records
/// the transforms set on them in [uploads].
class _TransformApp extends Fake implements FilamentApp<dynamic> {
  _TransformApp(this.uploads);

  final _Uploads uploads;
  var _nextEntity = 1;

  @override
  Future<int> createEntity({bool createTransformComponent = true}) async =>
      _nextEntity++;

  @override
  Future<void> setParent(
    int child,
    int? parent, {
    bool preserveScaling = false,
  }) async {}

  @override
  Future<void> setTransform(int entity, Matrix4 transform) async =>
      uploads.transforms++;
}

/// A backend whose category updates the test can wait for. The scene
/// manager starts them without awaiting.
class _TrackingBackend extends ThermionBackend {
  _TrackingBackend(
    super.viewer, {
    required super.converter,
    super.labelText,
    super.rasterizer,
    super.lines,
    required super.geometryWorker,
    required super.filamentApp,
  }) : super.withViewer();

  final List<Future<void>> _pending = [];

  @override
  Future<void> updateCategory(String name, SceneCategory? category) {
    final update = super.updateCategory(name, category);
    _pending.add(update);

    return update;
  }

  @override
  Future<void> recolorCategory(String name, SceneCategory category) {
    final recolor = super.recolorCategory(name, category);
    _pending.add(recolor);

    return recolor;
  }

  /// Wait for every category update started so far.
  Future<void> settle() async {
    while (_pending.isNotEmpty) {
      final batch = List.of(_pending);
      _pending.clear();
      await Future.wait(batch);
    }
  }
}

/// What the renderer was asked to upload and draw.
class _Uploads {
  /// Geometries uploaded, each with its own vertex buffer.
  int geometries = 0;

  /// Instances drawing from an uploaded geometry's buffers.
  int instances = 0;

  /// Vertices uploaded; an instance uploads none.
  int vertices = 0;

  /// Renderables in the scene: every geometry and every instance.
  int get renderables => geometries + instances;

  /// Vertices uploaded with a color other than white, the color a vertex
  /// gets when nothing resolved one.
  int coloredVertices = 0;

  /// Vertex buffers rewritten in place, as a recolor does.
  int bufferRewrites = 0;

  /// Transforms set, on assets and on category roots alike.
  int transforms = 0;

  void record(Geometry geometry) {
    geometries++;
    vertices += geometry.vertices.length ~/ 3;
    _countColored(geometry.colors);
  }

  void _countColored(List<double> colors) {
    for (var i = 0; i < colors.length; i += 4) {
      if (colors[i] < 1 || colors[i + 1] < 1 || colors[i + 2] < 1) {
        coloredVertices++;
      }
    }
  }

  void recordLines(PackedLines lines, {required int instances}) {
    geometries++;
    this.instances += instances;
    vertices += lines.vertexCount;
    _countColored(lines.colors);
  }

  void reset() {
    geometries = 0;
    instances = 0;
    vertices = 0;
    coloredVertices = 0;
    bufferRewrites = 0;
    transforms = 0;
  }
}

/// The reference program loaded into a scene manager that renders through
/// the Thermion backend and converter over a recording viewer.
class _ReferenceScene {
  _ReferenceScene._(
    this.manager,
    this.backend,
    this.uploads,
    this.worker,
    this.input,
  );

  final SceneManager manager;
  final _TrackingBackend backend;
  final _Uploads uploads;

  /// Builds and recolors the toolpath off the UI isolate.
  final GeometryWorker worker;

  /// Delivers validation results, as envelope checking would.
  final _ManualInput input;

  static Future<_ReferenceScene> load() async {
    final program = reference.referenceProgram();

    final uploads = _Uploads();
    final viewer = _MockViewer();
    when(
      () => viewer.createGeometry(
        any(),
        materialInstances: any(named: 'materialInstances'),
      ),
    ).thenAnswer((invocation) async {
      uploads.record(invocation.positionalArguments.first as Geometry);

      return _InertAsset(uploads);
    });
    when(() => viewer.destroyAsset(any())).thenAnswer((_) async {});

    final lines = cncSceneLines(
      createRenderer: (_, _) async => _CountingLineRenderer(uploads),
    );
    await lines.initialize(viewer, loadBundledMaterial);

    // The scene composes its labels with the renderer's text resolver.
    final labelText = ThermionLabelTextResolver();
    final worker = cncGeometryWorker();
    final backend = _TrackingBackend(
      viewer,
      converter: cncObjectConverter(
        lines,
        _MockToolIndicatorMaterialService(),
        rasterizer: labelText,
        groundFillMaterialService: GroundFillMaterialService(
          groundFillMaterialAsset,
        ),
      ),
      labelText: labelText,
      rasterizer: labelText,
      lines: lines,
      geometryWorker: worker,
      filamentApp: _TransformApp(uploads),
    );

    final input = _ManualInput();
    final manager = SceneManager(
      [input],
      _NoSnapshots(),
      _MockCameraDirectorService(),
      _MockGCodeProcessingService(program),
      labelText,
    );
    // The app shell sets the theme before any program loads.
    manager.setVisualizerTheme(VisualizerTheme.createTheme(.classic));
    // The manager composes its first scene in a microtask.
    await Future<void>.delayed(Duration.zero);
    manager.updateWorkCoordinateOffset(vm.Vector3(-150, -100, -40));

    manager.registerBackend(backend);
    await backend.settle();

    return _ReferenceScene._(manager, backend, uploads, worker, input);
  }
}

void main() {
  setUpAll(() {
    registerFallbackValue(_FakeGeometry());
    registerFallbackValue(_InertAsset());
    registerFallbackValue(const Color(0xFFFFFFFF));
  });

  /// @spec §spec:frame-budget-ratchet — count tier: the reference program's renderables, vertices, and work-offset uploads
  group('Scene count budget', () {
    late CountBaseline baseline;
    late _ReferenceScene scene;
    late int renderables;
    late int vertices;
    late int workOffsetUploads;
    late int workOffsetTransforms;
    late int coloredVertices;
    late int loadProgramTransfers;
    late int recolorProgramTransfers;
    late int recolorUploads;
    late int recolorRewrites;

    setUpAll(() async {
      baseline = CountBaseline.load();
      scene = await _ReferenceScene.load();
      renderables = scene.uploads.renderables;
      vertices = scene.uploads.vertices;
      coloredVertices = scene.uploads.coloredVertices;
      loadProgramTransfers = scene.worker.programTransfers;

      // Touch off: move the work origin with the program loaded.
      scene.uploads.reset();
      scene.manager.updateWorkCoordinateOffset(vm.Vector3(-120, -80, -35));
      await scene.backend.settle();
      workOffsetUploads = scene.uploads.geometries;
      workOffsetTransforms = scene.uploads.transforms;

      // Validation finds violations: the toolpath recolors.
      scene.uploads.reset();
      final transfersBefore = scene.worker.programTransfers;
      scene.input.push(
        const ValidationPatch(
          envelopeStatus: null,
          violatingMotionIndices: {0, 1, 2},
        ),
      );
      await scene.backend.settle();
      recolorProgramTransfers = scene.worker.programTransfers - transfersBefore;
      recolorUploads = scene.uploads.geometries;
      recolorRewrites = scene.uploads.bufferRewrites;
    });

    tearDownAll(() async {
      scene.manager.dispose();
      await scene.worker.dispose();
    });

    test('the reference program has at least 120,000 segments', () {
      expect(reference.referenceRasterSegments, greaterThanOrEqualTo(120000));
    });

    /// @spec §spec:scene-composition — the toolpath's per-vertex colors come from the visualizer theme
    test('the toolpath is uploaded in its theme colors', () {
      expect(coloredVertices, greaterThan(vertices ~/ 2));
    });

    test('renderables for the reference program hold to the baseline', () {
      baseline.check('scene.reference.renderables', renderables);
    });

    test('vertices for the reference program hold to the baseline', () {
      baseline.check('scene.reference.vertices', vertices);
    });

    /// @spec §spec:frame-budget — a work-offset change moves geometry rather than rebuilding it
    test('geometry uploads on a work-offset change hold to the baseline', () {
      baseline.check(
        'scene.work_offset_change.geometry_uploads',
        workOffsetUploads,
      );
    });

    /// @spec §spec:reference-frame-transforms — a work-offset change is one transform per program-frame category
    test('transforms set on a work-offset change hold to the baseline', () {
      baseline.check(
        'scene.work_offset_change.transform_updates',
        workOffsetTransforms,
      );
    });

    /// @spec §spec:off-isolate-geometry — the program crosses to the geometry worker once per load
    test('program transfers to the geometry worker on load hold to the '
        'baseline', () {
      baseline.check('scene.reference.program_transfers', loadProgramTransfers);
    });

    /// @spec §spec:off-isolate-geometry — a recolor sends only the changed inputs to the geometry worker
    test('program transfers on a violation recolor hold to the baseline', () {
      baseline.check(
        'scene.violation_recolor.program_transfers',
        recolorProgramTransfers,
      );
    });

    /// @spec §spec:off-isolate-geometry — a recolor rewrites colors in place
    test('a violation recolor rewrites the toolpath colors', () {
      expect(recolorRewrites, greaterThan(0));
    });

    test('geometry uploads on a violation recolor hold to the baseline', () {
      baseline.check(
        'scene.violation_recolor.geometry_uploads',
        recolorUploads,
      );
    });
  });
}
