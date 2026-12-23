import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart' hide Material, Texture;
import 'package:rove_rendering/rove_rendering.dart';
import 'package:rove_rendering/src/color_space.dart';
import 'package:rove_rendering/src/thermion/cnc_scene_drawing.dart';
import 'package:rove_rendering/src/thermion/filament_space.dart';
import 'package:rove_rendering/src/thermion/scene_line_data.dart';
import 'package:rove_rendering/src/thermion/tool_indicator_material_service.dart';
import 'package:tech_lines/tech_lines.dart'
    show ConsumerStyle, LineBatch, LineStyle, LinearRgba, ScreenLineRenderer;
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:tech_vis_thermion/tech_vis_thermion.dart';
import 'package:thermion_flutter/thermion_flutter.dart'
    show
        FilamentApp,
        FrameTimingInfo,
        Geometry,
        Material,
        MaterialInstance,
        Matrix4,
        PixelDataFormat,
        PixelDataType,
        Texture,
        ThermionAsset,
        ThermionViewer,
        VertexBuffer;
import 'package:vector_math/vector_math_64.dart' as vm;

/// The vertical field of view of the app's lens, a 28 mm lens on a 24 mm
/// sensor, which each frame hands the backend.
final _lens = 2 * math.atan(24 / (2 * 28));

// ignore_for_file: prefer_const_constructors

/// An asset that behaves like Thermion's once destroyed: reading its native
/// handle throws, and hashing it reads the handle.
class _DestroyableAsset implements ThermionAsset<dynamic> {
  bool destroyed = false;

  @override
  int get hashCode {
    if (destroyed) throw StateError('Asset has been destroyed.');
    return identityHashCode(this);
  }

  @override
  bool operator ==(Object other) => identical(this, other);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// A viewer whose asset destruction marks the asset destroyed and then waits
/// on [release], holding a category teardown open mid-flight.
class _GatedViewer implements ThermionViewer {
  final release = Completer<void>();
  final destroyStarted = Completer<void>();

  @override
  Future<void> destroyAsset(ThermionAsset<dynamic> asset) async {
    if (asset is _DestroyableAsset) asset.destroyed = true;
    if (!destroyStarted.isCompleted) destroyStarted.complete();
    await release.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// An asset that accepts every call and does nothing.
class _InertAsset implements ThermionAsset<dynamic> {
  @override
  int get entity => 1;

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// A Filament app that reports a fixed frame history and records the
/// count each history read asked for.
class _FrameHistoryApp implements FilamentApp<dynamic> {
  _FrameHistoryApp(this.history);

  final List<FrameTimingInfo> history;
  final requestedCounts = <int>[];

  @override
  Future<List<FrameTimingInfo>> getFrameInfoHistory({int count = 1}) async {
    requestedCounts.add(count);
    return history.take(count).toList();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// A material whose instances and destruction append to [log].
class _LoggingMaterial implements Material<dynamic> {
  _LoggingMaterial(this.name, this.log);

  final String name;
  final List<String> log;

  @override
  Future<MaterialInstance<dynamic>> createInstance() async =>
      _LoggingInstance('$name instance', log);

  @override
  Future<void> destroy() async => log.add('destroy $name');

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// An instance that accepts every parameter and logs its destruction.
class _LoggingInstance implements MaterialInstance<dynamic> {
  _LoggingInstance(this.name, this.log);

  final String name;
  final List<String> log;

  @override
  Future<void> destroy() async => log.add('destroy $name');

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// A viewer whose disposal, which destroys its assets, appends to [log].
class _LoggingViewer implements ThermionViewer {
  _LoggingViewer(this.log);

  final List<String> log;

  @override
  Future<void> dispose() async => log.add('dispose viewer');

  @override
  Future<void> destroyAsset(ThermionAsset<dynamic> asset) async =>
      log.add('destroy asset');

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// A line batch that records what is written to it.
class _FakeLineBatch implements LineBatch {
  _FakeLineBatch(this.assets, {this.log});

  @override
  final List<ThermionAsset<dynamic>> assets;

  final List<String>? log;

  @override
  int vertexCount = 4;

  @override
  bool hasVertexColors = true;

  @override
  bool colorsWritable = true;

  final List<Float32List> writes = [];

  /// Each colour set on the whole batch, in order.
  final List<LinearRgba> colors = [];

  @override
  Future<void> setColor(LinearRgba color) async => colors.add(color);

  /// Each progress set on the batch, in order.
  final List<(double, double)> progress = [];

  @override
  Future<void> setProgress(double cursor, {double windowEnd = -1}) async =>
      progress.add((cursor, windowEnd));

  /// When set, color writes complete only once it does.
  Future<void>? gate;

  int destroyCalls = 0;

  @override
  Future<bool> writeColors(Float32List colors) async {
    writes.add(colors);
    await gate;

    return true;
  }

  @override
  Future<void> destroy() async {
    destroyCalls++;
    log?.add('destroy line batch');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// The ground grid style a fake line renderer loads.
class _GroundGridStyle implements ConsumerStyle {
  @override
  String get name => 'ground_grid';
}

/// A line renderer that hands out fake batches of one asset each: an
/// inert one, or with [placed] one that records its transform.
class _FakeLineRenderer implements ScreenLineRenderer {
  _FakeLineRenderer([this.log, this.placed = false]);

  final List<String>? log;
  final bool placed;
  final List<_FakeLineBatch> batches = [];

  @override
  Future<LineBatch> createPackedBatch(
    Object? packed,
    Object? style, {
    ConsumerStyle? consumerStyle,
  }) async {
    final batch = _FakeLineBatch([
      if (placed) _PlacedAsset() else _InertAsset(),
    ], log: log);
    batches.add(batch);

    return batch;
  }

  @override
  Future<ConsumerStyle> loadStyle({
    required String bodyAsset,
    required String edgeAsset,
  }) async => _GroundGridStyle();

  @override
  Future<void> dispose() async => log?.add('dispose line renderer');

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// A line service over a [_FakeLineRenderer], initialized.
Future<SceneLineService> _fakeLines(_FakeLineRenderer renderer) async {
  final lines = cncSceneLines(createRenderer: (_, _) async => renderer);
  await lines.initialize(_InertViewer(), loadBundledMaterial);

  return lines;
}

/// A converter that builds each category as one line batch, as the real
/// converter does for a category of lines.
class _OneLineConverter implements ThermionObjectConverter {
  _OneLineConverter(this.lines, {this.carriesProgress = false});

  final SceneLineService lines;

  /// Whether the batch carries per-vertex progress, as a toolpath does.
  final bool carriesProgress;

  @override
  Future<ThermionCategoryResult> convertCategory(
    ThermionViewer viewer,
    SceneCategory? category, {
    required String categoryName,
    List<PackedLineBatch>? packedLines,
    GroundFadeParameters? groundFade,
  }) async {
    final packed = packSceneLines([
      LinePrimitive(
        start: vm.Vector3.zero(),
        end: vm.Vector3(1, 0, 0),
        widthPixels: 1,
        key: LineCategory.xAxis,
      ),
    ]).single;
    final batch = await lines.createBatch(
      packed.lines,
      const LineStyle(widthPixels: 1, color: LinearRgba(1, 1, 1)),
      category: categoryName,
      carriesProgress: carriesProgress,
    );

    return ThermionCategoryResult(
      batch!.assets,
      lineBatches: [LineBatchAssets(batch)],
    );
  }

  @override
  List<PackedLineBatch> packOwnLines(SceneCategory? category) =>
      _packOwnSceneLines(category);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// A viewer that records each asset it destroys and accepts every other
/// call.
class _RecordingViewer implements ThermionViewer {
  final destroyed = <ThermionAsset<dynamic>>[];

  @override
  Future<void> destroyAsset(ThermionAsset<dynamic> asset) async {
    destroyed.add(asset);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// A converter for ground planes and dimensions: returns [result] for
/// every category, [fillAsset] for every fill, and records the fade each
/// drew with.
class _MeasuringConverter implements ThermionObjectConverter {
  _MeasuringConverter(this.result);

  ThermionCategoryResult result;

  /// Each category converted, in order.
  final calls = <SceneCategory?>[];

  /// The ground fade each conversion drew with, in order.
  final groundFades = <GroundFadeParameters?>[];

  /// The fade each ground fill drew with, in order.
  final fillFades = <GroundFadeParameters>[];

  /// What each ground fill converts to.
  ThermionAsset<dynamic>? fillAsset;

  @override
  SceneStyleResolver styles = VisualizerTheme.createTheme(.classic);

  @override
  Future<ThermionCategoryResult> convertCategory(
    ThermionViewer viewer,
    SceneCategory? category, {
    required String categoryName,
    List<PackedLineBatch>? packedLines,
    GroundFadeParameters? groundFade,
  }) async {
    calls.add(category);
    groundFades.add(groundFade);

    return result;
  }

  @override
  Future<ThermionAsset<dynamic>?> convertGroundFill(
    ThermionViewer viewer,
    GroundPlaneElement element, {
    required GroundFadeParameters fade,
    required String categoryName,
  }) async {
    fillFades.add(fade);

    return fillAsset;
  }

  @override
  Future<BillboardAsset?> createDimensionLabel(
    ThermionViewer viewer,
    BillboardContent content,
    Object? key,
  ) async => null;

  @override
  List<PackedLineBatch> packOwnLines(SceneCategory? category) =>
      _packOwnSceneLines(category);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// A line batch that records whether it shows and where it was placed.
class _PoolBatch extends _FakeLineBatch {
  _PoolBatch() : super([_InertAsset()]);

  bool? visible;
  Matrix4? transform;

  @override
  Future<void> setVisible(bool visible) async => this.visible = visible;

  @override
  Future<void> setTransform(Matrix4 transform) async =>
      this.transform = transform;
}

/// A line renderer that hands out [_PoolBatch]es and keeps them.
class _PoolRenderer extends _FakeLineRenderer {
  final pool = <_PoolBatch>[];

  @override
  Future<LineBatch> createPackedBatch(
    Object? packed,
    Object? style, {
    ConsumerStyle? consumerStyle,
  }) async {
    final batch = _PoolBatch();
    pool.add(batch);

    return batch;
  }
}

/// A viewer that accepts every call and does nothing.
/// A style resolver that gives every key one [color], one pixel wide.
class _OneColorResolver implements SceneStyleResolver {
  const _OneColorResolver(this.color);

  final SceneColor color;

  @override
  SceneColor colorOf(Object? key) => color;

  @override
  SceneLineStyle lineStyleOf(Object? key) =>
      const SceneLineStyle(widthPixels: 1);
}

class _InertViewer implements ThermionViewer {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// A texture that counts the images written to it.
class _RecordingTexture implements Texture<dynamic> {
  int setImageCalls = 0;

  @override
  Future<void> setImage(
    int level,
    Uint8List buffer,
    int width,
    int height,
    PixelDataFormat format,
    PixelDataType type, {
    int depth = 1,
    int xOffset = 0,
    int yOffset = 0,
    int zOffset = 0,
  }) async {
    setImageCalls++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// A texture whose image writes wait on [release], holding a callout
/// redraw in flight.
class _GatedTexture extends _RecordingTexture {
  Completer<void> release = Completer<void>();

  /// Completes when a write reaches the texture.
  Completer<void> writing = Completer<void>();

  @override
  Future<void> setImage(
    int level,
    Uint8List buffer,
    int width,
    int height,
    PixelDataFormat format,
    PixelDataType type, {
    int depth = 1,
    int xOffset = 0,
    int yOffset = 0,
    int zOffset = 0,
  }) async {
    await super.setImage(level, buffer, width, height, format, type);
    if (!writing.isCompleted) writing.complete();
    await release.future;
  }
}

/// A vertex buffer that records the data written to it.
class _RecordingVertexBuffer implements VertexBuffer {
  bool writable = true;
  final List<(int, Float32List)> writes = [];

  /// When set, writes complete only once it does.
  Future<void>? gate;

  @override
  bool get supportsSetBufferAt => writable;

  @override
  Future<void> setBufferAt(
    int bufferIndex,
    TypedData data, {
    int byteOffset = 0,
  }) async {
    writes.add((bufferIndex, data as Float32List));
    await gate;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// An asset that records its last transform and owns a recording vertex
/// buffer.
class _PlacedAsset implements ThermionAsset<dynamic> {
  static var _nextEntity = 1;

  Matrix4? transform;
  final buffer = _RecordingVertexBuffer();

  @override
  final int entity = _nextEntity++;

  @override
  Future<void> setTransform(Matrix4 transform, {int? entity}) async =>
      this.transform = transform;

  @override
  VertexBuffer? getVertexBuffer({int primitiveIndex = 0}) => buffer;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// A viewer that counts geometry uploads and accepts everything else.
class _CountingViewer implements ThermionViewer {
  int geometriesCreated = 0;

  @override
  Future<ThermionAsset<dynamic>> createGeometry(
    Geometry geometry, {
    List<MaterialInstance<dynamic>>? materialInstances,
    bool addToScene = true,
  }) async {
    geometriesCreated++;

    return _PlacedAsset();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// A Filament app that keeps a transform hierarchy: each entity's parent
/// and the last local transform set on it.
class _TransformApp implements FilamentApp<dynamic> {
  var _nextEntity = 1000;

  /// Each child's parent.
  final parents = <int, int?>{};

  /// The last local transform set on each entity.
  final transforms = <int, Matrix4>{};

  /// Transforms set so far.
  int transformCalls = 0;

  @override
  Future<int> createEntity({bool createTransformComponent = true}) async =>
      _nextEntity++;

  @override
  Future<void> setParent(
    int child,
    int? parent, {
    bool preserveScaling = false,
  }) async => parents[child] = parent;

  @override
  Future<void> setTransform(int entity, Matrix4 transform) async {
    transformCalls++;
    transforms[entity] = transform.clone();
  }

  /// The world transform of [entity], whose local transform is [local].
  Matrix4 worldOf(int entity, Matrix4 local) {
    final parent = parents[entity];
    final parentTransform = parent == null ? null : transforms[parent];

    return parentTransform == null ? local : parentTransform.multiplied(local);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// A converter that returns whatever [result] holds.
class _ScriptedConverter implements ThermionObjectConverter {
  _ScriptedConverter(this.result);

  ThermionCategoryResult result;

  /// Categories converted so far.
  int conversions = 0;

  @override
  Future<ThermionCategoryResult> convertCategory(
    ThermionViewer viewer,
    SceneCategory? category, {
    required String categoryName,
    List<PackedLineBatch>? packedLines,
    GroundFadeParameters? groundFade,
  }) async {
    conversions++;

    return result;
  }

  @override
  List<PackedLineBatch> packOwnLines(SceneCategory? category) =>
      _packOwnSceneLines(category);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// A converter that uploads one fake line batch per packed batch it is
/// given.
class _PackedLinesConverter implements ThermionObjectConverter {
  /// The batches of the last conversion.
  List<PackedLineBatch> packed = const [];

  /// One uploaded batch per packed batch of the last conversion.
  List<_FakeLineBatch> batches = const [];

  /// Categories converted so far.
  int conversions = 0;

  @override
  Future<ThermionCategoryResult> convertCategory(
    ThermionViewer viewer,
    SceneCategory? category, {
    required String categoryName,
    List<PackedLineBatch>? packedLines,
    GroundFadeParameters? groundFade,
  }) async {
    conversions++;
    packed = packedLines ?? const [];
    batches = [
      for (final batch in packed)
        _FakeLineBatch([_InertAsset()])
          ..vertexCount = batch.vertexCount
          ..hasVertexColors = batch.hasVertexColors,
    ];

    return ThermionCategoryResult(
      [for (final batch in batches) ...batch.assets],
      lineBatches: [for (final batch in batches) LineBatchAssets(batch)],
    );
  }

  @override
  List<PackedLineBatch> packOwnLines(SceneCategory? category) =>
      _packOwnSceneLines(category);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// The scene converter's own lines of [category], as the fake converters
/// pack them for the backend.
List<PackedLineBatch> _packOwnSceneLines(SceneCategory? category) =>
    category == null
    ? const []
    : packSceneLines([
        for (final element in category.elements)
          if (element case PrimitiveElement(
            primitive: final LinePrimitive line,
          ))
            line,
      ]);

void main() {
  /// @spec §spec:renderer-architecture — ThermionBackend implements CncSceneRendererBackend (primary renderer)
  group('ThermionBackend', () {
    late ThermionBackend backend;

    setUp(() {
      backend = ThermionBackend(loadAsset: loadBundledMaterial);
    });

    tearDown(() {
      backend.dispose();
    });

    test('isInitialized is false before initialize()', () {
      expect(backend.isInitialized, false);
    });

    test('renderToCanvas throws UnsupportedError', () {
      expect(
        () => backend.renderToCanvas(Canvas(PictureRecorder()), Size.zero),
        throwsA(
          isA<UnsupportedError>().having(
            (e) => e.message,
            'message',
            isNotNull,
          ),
        ),
      );
    });

    test('buildWidget returns loading indicator before initialization', () {
      final widget = backend.buildWidget();

      expect(
        widget,
        isA<ColoredBox>().having((w) => w.color, 'color', isNotNull),
      );
    });

    test('updateCategory is safe before initialization', () async {
      final category = SceneCategory(
        name: 'static',
        elements: [
          PrimitiveElement(
            LinePrimitive(
              start: vm.Vector3.zero(),
              end: vm.Vector3(1, 0, 0),
              widthPixels: 1,
              key: LineCategory.xAxis,
            ),
          ),
        ],
      );

      // Should not throw — returns early when viewer is null
      await backend.updateCategory('static', category);

      // Backend still not initialized (no viewer)
      expect(backend.isInitialized, false);
    });

    test('setCameraState is safe before initialization', () {
      // Should not throw
      backend.setCameraState(
        position: vm.Vector3(100, 100, 80),
        target: vm.Vector3.zero(),
      );
    });

    test('prepareFrame is safe before initialization', () {
      // Should not throw
      backend.prepareFrame(
        FrameContext(
          viewportSize: vm.Vector2(1024, 768),
          devicePixelRatio: 1.0,
          verticalFovRadians: _lens,
        ),
      );
    });

    test('dispose is safe before initialization', () {
      // Should not throw
      backend.dispose();
      expect(backend.isInitialized, false);
    });

    test('implements CncSceneRendererBackend with setStyleResolver()', () {
      final CncSceneRendererBackend abstractBackend = backend;
      final theme = VisualizerTheme.createTheme(VisualizerThemeVariant.classic);
      // Should not throw — sets theme on uninitialized backend
      abstractBackend.setStyleResolver(theme);
    });

    test('a style resolver reaches the converter and leaves the label '
        'styling to the rasterizer', () {
      final labelText = ThermionLabelTextResolver();
      final converter = cncObjectConverter(
        cncSceneLines(),
        ToolIndicatorMaterialService(),
        rasterizer: labelText,
        groundFillMaterialService: GroundFillMaterialService(
          groundFillMaterialAsset,
        ),
      );
      final backend = ThermionBackend.withViewer(
        _InertViewer(),
        converter: converter,
        labelText: labelText,
        rasterizer: labelText,
      );
      final classic = labelText.theme;
      final theme = VisualizerTheme.createTheme(.highContrast);

      backend.setStyleResolver(theme);
      expect(converter.styles, same(theme));
      expect(labelText.theme, same(classic));

      const resolver = _OneColorResolver(SceneColor(0.2, 0.4, 0.6, 1));
      backend.setStyleResolver(resolver);
      expect(converter.styles, same(resolver));
      expect(labelText.theme, same(classic));
    });
  });

  group('ThermionBackend category teardown', () {
    test(
      'a frame during teardown does not touch the destroyed callout',
      () async {
        final callout = _DestroyableAsset();
        final viewer = _GatedViewer();
        final converter = _ScriptedConverter(
          ThermionCategoryResult(
            [callout],
            billboardMetadata: {callout: _mPosCalloutMetadata()},
          ),
        );
        final backend = ThermionBackend.withViewer(
          viewer,
          converter: converter,
        );
        await backend.updateCategory('machine', null);

        // Rebuild the category that owns the callout, and hold the teardown
        // open after its billboard is destroyed.
        converter.result = const ThermionCategoryResult([]);
        final rebuild = backend.updateCategory('machine', null);
        await viewer.destroyStarted.future;

        // The frame ticker runs between the teardown's awaits.
        expect(
          () => backend.prepareFrame(
            FrameContext(
              viewportSize: vm.Vector2(800, 600),
              devicePixelRatio: 1,
              verticalFovRadians: _lens,
            ),
          ),
          returnsNormally,
        );

        viewer.release.complete();
        await rebuild;
      },
    );
  });

  group('ThermionBackend callout text update', () {
    const calloutId = 'machine_position_callout';
    late _GatedTexture texture;
    late _ScriptedConverter converter;
    late ThermionBackend backend;

    /// The result of converting a category with one live-text callout,
    /// whose label draws into [texture].
    ThermionCategoryResult calloutResult(Texture<dynamic> texture) {
      final callout = _InertAsset();
      final metadata = _mPosCalloutMetadata();
      return ThermionCategoryResult(
        [callout],
        billboardMetadata: {callout: metadata},
        calloutBillboardResults: {
          calloutId: BillboardConversionResult(
            asset: callout,
            texture: texture,
            metadata: metadata,
          ),
        },
      );
    }

    setUp(() async {
      texture = _GatedTexture()..release.complete();
      converter = _ScriptedConverter(calloutResult(texture));
      backend = ThermionBackend.withViewer(
        _InertViewer(),
        converter: converter,
      );
      await backend.updateCategory('tool', null);
    });

    test('new callout text is written to the texture', () async {
      backend.updateCalloutText(calloutId, 'X:1');

      await expectLater(backend.renderer.pendingCalloutTextUpdate, completes);
      expect(texture.setImageCalls, 1);
    });

    /// @spec §spec:live-label-textures — one redraw in flight, newest text wins, every change drawn
    test('updates during a redraw draw only the newest text next', () async {
      texture.release = Completer<void>();
      backend.updateCalloutText(calloutId, 'X:1');
      final first = backend.renderer.pendingCalloutTextUpdate;

      // Two more updates arrive while the first redraw is in flight.
      backend
        ..updateCalloutText(calloutId, 'X:2')
        ..updateCalloutText(calloutId, 'X:3');
      expect(
        identical(backend.renderer.pendingCalloutTextUpdate, first),
        isTrue,
      );

      texture.release.complete();
      await backend.renderer.pendingCalloutTextUpdate;

      // The first text and the newest one, not the one in between.
      expect(texture.setImageCalls, 2);
    });

    test('an update after a redraw finishes is drawn', () async {
      backend.updateCalloutText(calloutId, 'X:1');
      await backend.renderer.pendingCalloutTextUpdate;
      backend.updateCalloutText(calloutId, 'X:2');
      await backend.renderer.pendingCalloutTextUpdate;

      expect(texture.setImageCalls, 2);
    });

    test('an update with unchanged text starts no redraw', () async {
      backend.updateCalloutText(calloutId, 'X:1');
      await backend.renderer.pendingCalloutTextUpdate;
      backend.updateCalloutText(calloutId, 'X:1');

      expect(backend.renderer.pendingCalloutTextUpdate, isNull);
      expect(texture.setImageCalls, 1);
    });

    test('text queued when its callout is torn down is dropped', () async {
      texture.release = Completer<void>();
      backend.updateCalloutText(calloutId, 'X:1');
      await texture.writing.future;
      backend.updateCalloutText(calloutId, 'X:2');
      final update = backend.renderer.pendingCalloutTextUpdate;

      converter.result = const ThermionCategoryResult([]);
      final teardown = backend.updateCategory('tool', null);
      texture.release.complete();
      await teardown;
      await update;

      // The redraw in flight had already written; the queued one is gone.
      expect(texture.setImageCalls, 1);
    });

    test(
      'an update in flight when its callout is torn down is dropped',
      () async {
        // An update starts rendering new callout text and does not wait
        // for it.
        backend.updateCalloutText(calloutId, 'X:1');
        final update = backend.renderer.pendingCalloutTextUpdate;
        expect(update, isNotNull);

        // The callout's category is rebuilt before the text finishes
        // rendering.
        converter.result = const ThermionCategoryResult([]);
        await backend.updateCategory('tool', null);

        await expectLater(update, completes);
        expect(texture.setImageCalls, 0);
      },
    );

    test('text set before its callout is built is drawn once it is', () async {
      converter.result = const ThermionCategoryResult([]);
      await backend.updateCategory('tool', null);
      backend.updateCalloutText(calloutId, 'X:1');
      expect(backend.renderer.pendingCalloutTextUpdate, isNull);

      final rebuilt = _RecordingTexture();
      converter.result = calloutResult(rebuilt);
      await backend.updateCategory('tool', null);
      await backend.renderer.pendingCalloutTextUpdate;

      expect(rebuilt.setImageCalls, 1);
    });

    test('a callout built with the newest text is not redrawn', () async {
      converter.result = const ThermionCategoryResult([]);
      await backend.updateCategory('tool', null);
      // The text the callout's label is built with.
      backend.updateCalloutText(calloutId, 'MPos');

      final rebuilt = _RecordingTexture();
      converter.result = calloutResult(rebuilt);
      await backend.updateCategory('tool', null);

      expect(backend.renderer.pendingCalloutTextUpdate, isNull);
      expect(rebuilt.setImageCalls, 0);
    });
  });

  /// @spec §spec:reference-frame-transforms — a category transform moves the category's root, not its assets
  group('ThermionBackend category transforms', () {
    late _PlacedAsset line;
    late _PlacedAsset marker;
    late _PlacedAsset label;
    late _ScriptedConverter converter;
    late _TransformApp app;
    late _CountingViewer viewer;
    late ThermionBackend backend;

    setUp(() async {
      line = _PlacedAsset();
      marker = _PlacedAsset();
      label = _PlacedAsset();
      app = _TransformApp();
      viewer = _CountingViewer();
      converter = _ScriptedConverter(
        ThermionCategoryResult(
          [line, marker, label],
          billboardMetadata: {
            label: BillboardMetadata(
              billboard: BillboardPrimitive(
                content: const BillboardContent(
                  value: LabelText('Pause', LabelType.poiLabel),
                  widthPixels: 64,
                  heightPixels: 16,
                ),
                anchor: vm.Vector3(0, 200, 0),
                key: LineCategory.poiPause,
              ),
            ),
          },
          markers: {
            marker: MarkerFactory.create(
              position: vm.Vector3(0, 200, 0),
              convention: cncConvention,
              key: LineCategory.poiPause,
            ),
          },
        ),
      );
      backend = ThermionBackend.withViewer(
        viewer,
        converter: converter,
        filamentApp: app,
      );
      await backend.updateCategory('gcode', null);
    });

    /// Places [category] at [translation], in CNC coordinates.
    void place(String category, vm.Vector3 translation) => backend
        .setCategoryTransform(category, vm.Matrix4.translation(translation));

    test('parents every asset of a category under one root', () {
      final root = app.parents[line.entity];

      expect(root, isNotNull);
      expect(app.parents[marker.entity], root);
      expect(app.parents[label.entity], root);
    });

    test('moves the root with one transform and leaves the assets', () {
      line.transform = null;
      app.transformCalls = 0;

      place('gcode', vm.Vector3(10, 20, 30));

      // CNC (10, 20, 30) is Filament (10, 30, -20).
      final root = app.parents[line.entity]!;
      expect(app.transformCalls, 1);
      expect(app.transforms[root]?.getTranslation(), vm.Vector3(10, 30, -20));
      expect(line.transform, isNull);
      expect(viewer.geometriesCreated, 0);
    });

    test('a category with no transform sits in world space', () async {
      place('gcode', vm.Vector3(10, 20, 30));
      final axis = _PlacedAsset();
      converter.result = ThermionCategoryResult([axis]);

      await backend.updateCategory('static', null);

      final local = Matrix4.identity();
      expect(app.worldOf(axis.entity, local), local);
    });

    test('a transform set after the category was built moves it', () async {
      final tool = _PlacedAsset();
      converter.result = ThermionCategoryResult([tool]);
      await backend.updateCategory('tool', null);

      place('tool', vm.Vector3(1, 2, 3));

      final root = app.parents[tool.entity]!;
      expect(app.transforms[root]?.getTranslation(), vm.Vector3(1, 3, -2));
    });

    test('a rotation carries over to Filament space', () {
      // A quarter turn about CNC Z turns CNC X onto CNC Y, which is
      // Filament -Z.
      backend.setCategoryTransform('gcode', vm.Matrix4.rotationZ(math.pi / 2));

      final root = app.parents[line.entity]!;
      final turned = app.transforms[root]!.transformed3(vm.Vector3(1, 0, 0));
      expect((turned - vm.Vector3(0, 0, -1)).length, closeTo(0, 1e-12));
    });

    test('a second transform replaces the first', () {
      place('gcode', vm.Vector3(10, 20, 30));
      place('gcode', vm.Vector3(1, 2, 3));

      final root = app.parents[line.entity]!;
      expect(app.transforms[root]?.getTranslation(), vm.Vector3(1, 3, -2));
    });

    test('an unchanged transform sets none', () {
      place('gcode', vm.Vector3(10, 20, 30));
      app.transformCalls = 0;

      place('gcode', vm.Vector3(10, 20, 30));

      expect(app.transformCalls, 0);
    });

    test('a rebuilt category goes under the same root', () async {
      place('gcode', vm.Vector3(10, 20, 30));
      final root = app.parents[line.entity]!;
      app.transformCalls = 0;
      final rebuilt = _PlacedAsset();
      converter.result = ThermionCategoryResult([rebuilt]);

      await backend.updateCategory('gcode', null);

      expect(app.parents[rebuilt.entity], root);
      expect(app.transformCalls, 0);
      expect(app.transforms[root]?.getTranslation(), vm.Vector3(10, 30, -20));
    });

    test('a category built after its transform starts at it', () async {
      place('jobEnvelope', vm.Vector3(10, 20, 30));
      final envelope = _PlacedAsset();
      converter.result = ThermionCategoryResult([envelope]);

      await backend.updateCategory('jobEnvelope', null);

      final root = app.parents[envelope.entity]!;
      expect(app.transforms[root]?.getTranslation(), vm.Vector3(10, 30, -20));
    });

    test('a frame leaves the tool indicator where its category transform '
        'places it', () async {
      // The converter uploads the meshes in CNC coordinates and leaves
      // each with the CNC-to-Filament conversion as its local transform.
      final asBuilt = cncFilamentSpace.transform(vm.Matrix4.identity());
      final tool = _PlacedAsset()..transform = asBuilt.clone();
      final nose = _PlacedAsset()..transform = asBuilt.clone();
      converter.result = ThermionCategoryResult([tool, nose]);
      await backend.updateCategory('tool', null);
      final machinePosition = vm.Vector3(10, 20, 30);
      place('tool', machinePosition);

      backend.prepareFrame(
        FrameContext(
          viewportSize: vm.Vector2(800, 600),
          devicePixelRatio: 1,
          verticalFovRadians: _lens,
        ),
      );

      // World = F·T_tool·vertex, so a vertex above the tip in CNC lands
      // above the machine position in CNC.
      final aboveTip = vm.Vector3(0, 0, 1);
      for (final mesh in [tool, nose]) {
        expect(mesh.transform, asBuilt);
        final world = app.worldOf(mesh.entity, mesh.transform!);
        final drawn = world.transformed3(aboveTip);
        final expected = cncFilamentSpace.point(machinePosition + aboveTip);
        expect((drawn - expected).length, closeTo(0, 1e-12));
      }
    });
  });

  /// @spec §spec:renderer-interface — a callout's leader and border draw in
  /// the color its chrome resolves to
  group('ThermionBackend callout chrome', () {
    /// The linear RGB the leader and border of a callout whose chrome is
    /// keyed [chromeKey] draw in, after a frame.
    Future<List<double>> chromeOf(LineCategory chromeKey) async {
      final label = _PlacedAsset();
      final renderer = _FakeLineRenderer(null, true);
      final billboard = BillboardPrimitive(
        content: const BillboardContent(
          value: LabelText('X 0.000', LabelType.calloutLabel),
          widthPixels: 64,
          heightPixels: 16,
        ),
        anchor: vm.Vector3(100, 200, 80),
        key: LineCategory.machinePosition,
      );
      final backend = ThermionBackend.withViewer(
        _CountingViewer(),
        converter: _ScriptedConverter(
          ThermionCategoryResult(
            [label],
            billboardMetadata: {
              label: BillboardMetadata.callout(
                billboard: billboard,
                calloutId: 'callout',
                calloutQuadrant: CalloutQuadrant.topRight,
                leaderStyle: CncLayoutConstants.calloutLeaderStyle,
                chromeKey: chromeKey,
              ),
            },
          ),
        ),
        filamentApp: _TransformApp(),
        lines: await _fakeLines(renderer),
      );

      await backend.updateCategory('machine', null);
      backend.prepareFrame(
        FrameContext(
          viewportSize: vm.Vector2(800, 600),
          devicePixelRatio: 1,
          verticalFovRadians: _lens,
        ),
      );

      final drawn = {
        for (final batch in renderer.batches)
          (batch.colors.last.r, batch.colors.last.g, batch.colors.last.b),
      };
      expect(drawn, hasLength(1), reason: 'one chrome color per callout');
      final (r, g, b) = drawn.single;

      return [r, g, b];
    }

    List<Matcher> linearOf(Color color) {
      final (r, g, b) = colorToLinearRgb(color);

      return [closeTo(r, 1e-9), closeTo(g, 1e-9), closeTo(b, 1e-9)];
    }

    test('the machine position callout draws in its chrome color', () async {
      expect(
        await chromeOf(LineCategory.machinePositionCallout),
        linearOf(VisualizerTheme.mPosCalloutColor),
      );
    });

    test(
      'a destination callout draws in the destination chrome color',
      () async {
        expect(
          await chromeOf(LineCategory.destinationCallout),
          linearOf(VisualizerTheme.destinationCalloutColor),
        );
      },
    );
  });

  group('ThermionBackend callout rebuild', () {
    test('a rebuilt callout takes its chrome opacity again', () async {
      final label = _PlacedAsset();
      final renderer = _FakeLineRenderer(null, true);
      final billboard = BillboardPrimitive(
        content: const BillboardContent(
          value: LabelText('Pause', LabelType.poiLabel),
          widthPixels: 64,
          heightPixels: 16,
        ),
        anchor: vm.Vector3(100, 200, 80),
        key: LineCategory.poiPause,
      );
      final backend = ThermionBackend.withViewer(
        _CountingViewer(),
        converter: _ScriptedConverter(
          ThermionCategoryResult(
            [label],
            billboardMetadata: {
              label: BillboardMetadata.callout(
                billboard: billboard,
                calloutId: 'poi',
                calloutQuadrant: CalloutQuadrant.topRight,
                leaderStyle: CncLayoutConstants.calloutLeaderStyle,
                chromeKey: LineCategory.destinationCallout,
              ),
            },
          ),
        ),
        filamentApp: _TransformApp(),
        lines: await _fakeLines(renderer),
      );
      final frame = FrameContext(
        viewportSize: vm.Vector2(800, 600),
        devicePixelRatio: 1,
        verticalFovRadians: _lens,
      );

      await backend.updateCategory('routes', null);
      backend.prepareFrame(frame);
      final built = renderer.batches.length;

      // Rebuilding draws new leader batches; the camera has not moved, so
      // the callout's opacity is the one the old batches last took.
      await backend.updateCategory('routes', null);
      backend.prepareFrame(frame);

      final rebuilt = renderer.batches.skip(built).toList();
      expect(rebuilt, isNotEmpty);
      for (final batch in rebuilt) {
        expect(batch.colors, isNotEmpty);
      }
    });
  });

  /// @spec §spec:reference-frame-transforms — billboards, markers and callout leaders in a moved frame draw where they would in machine space
  group('ThermionBackend per-frame assets in a moved frame', () {
    final frame = FrameContext(
      viewportSize: vm.Vector2(800, 600),
      devicePixelRatio: 1,
      verticalFovRadians: _lens,
    );
    final translation = vm.Vector3(10, 20, 30);

    /// The world transforms of every asset a category with one billboard
    /// and one marker at [anchor] draws after a frame, with the category
    /// placed by [transform].
    Future<List<Matrix4>> drawnAt({
      required String category,
      required vm.Vector3 anchor,
      vm.Matrix4? transform,
      bool callout = false,
    }) async {
      final label = _PlacedAsset();
      final marker = _PlacedAsset();
      final app = _TransformApp();
      final renderer = _FakeLineRenderer(null, true);
      final billboard = BillboardPrimitive(
        content: const BillboardContent(
          value: LabelText('Pause', LabelType.poiLabel),
          widthPixels: 64,
          heightPixels: 16,
        ),
        anchor: anchor,
        key: LineCategory.poiPause,
      );
      final backend = ThermionBackend.withViewer(
        _CountingViewer(),
        converter: _ScriptedConverter(
          ThermionCategoryResult(
            [label, marker],
            billboardMetadata: {
              label: callout
                  ? BillboardMetadata.callout(
                      billboard: billboard,
                      calloutId: 'poi',
                      calloutQuadrant: CalloutQuadrant.topRight,
                      leaderStyle: CncLayoutConstants.calloutLeaderStyle,
                      chromeKey: LineCategory.destinationCallout,
                    )
                  : BillboardMetadata(billboard: billboard),
            },
            markers: {
              marker: MarkerFactory.create(
                position: anchor,
                convention: cncConvention,
                key: LineCategory.poiPause,
              ),
            },
          ),
        ),
        filamentApp: app,
        lines: await _fakeLines(renderer),
      );
      if (transform != null) backend.setCategoryTransform(category, transform);
      await backend.updateCategory(category, null);
      backend.prepareFrame(frame);

      return [
        for (final asset in [
          label,
          marker,
          for (final batch in renderer.batches) ...batch.assets,
        ])
          app.worldOf(asset.entity, (asset as _PlacedAsset).transform!),
      ];
    }

    void expectSameTransforms(List<Matrix4> actual, List<Matrix4> expected) {
      expect(actual, hasLength(expected.length));
      for (var i = 0; i < actual.length; i++) {
        for (var j = 0; j < 16; j++) {
          expect(actual[i].storage[j], closeTo(expected[i].storage[j], 1e-6));
        }
      }
    }

    test('a billboard and a marker draw where ones at the placed anchor '
        'do', () async {
      final moved = await drawnAt(
        category: 'gcode',
        anchor: vm.Vector3(0, 200, 0),
        transform: vm.Matrix4.translation(translation),
      );
      final placed = await drawnAt(
        category: 'static',
        anchor: vm.Vector3(0, 200, 0) + translation,
      );

      expectSameTransforms(moved, placed);
    });

    test('a billboard in a turned frame draws where one at the placed '
        'anchor does', () async {
      // The turn takes the anchor ahead of the camera, onto CNC +Y.
      final turn = vm.Matrix4.translation(translation)..rotateZ(math.pi / 2);
      final anchor = vm.Vector3(200, 0, 0);
      final moved = await drawnAt(
        category: 'tool',
        anchor: anchor,
        transform: turn,
      );
      final placed = await drawnAt(
        category: 'static',
        anchor: turn.transformed3(anchor.clone()),
      );

      // The label faces the camera, so it carries no trace of the turn. The
      // marker's sphere turns with its frame, which looks the same.
      expectSameTransforms([moved.first], [placed.first]);
    });

    test('a callout and its leaders draw where they would at the placed '
        'anchor', () async {
      final moved = await drawnAt(
        category: 'gcode',
        anchor: vm.Vector3(0, 200, 0),
        transform: vm.Matrix4.translation(translation),
        callout: true,
      );
      final placed = await drawnAt(
        category: 'static',
        anchor: vm.Vector3(0, 200, 0) + translation,
        callout: true,
      );

      // The label, the marker, two leader segments, and four border
      // segments.
      expect(moved, hasLength(8));
      expectSameTransforms(moved, placed);
    });
  });

  /// @spec §spec:reference-frame-transforms — toolpath colors are rewritten in place
  group('ThermionBackend recolor', () {
    late _PlacedAsset core;
    late _PlacedAsset fringe;
    late _FakeLineBatch lines;
    late _CountingViewer viewer;
    late _ScriptedConverter converter;
    late ThermionBackend backend;

    SceneCategory toolpath(SceneColor color, {int segments = 1}) =>
        SceneCategory(
          name: 'gcode',
          elements: [
            for (var i = 0; i < segments; i++)
              PrimitiveElement(
                LinePrimitive(
                  start: vm.Vector3(i.toDouble(), 0, 0),
                  end: vm.Vector3(i + 1.0, 0, 0),
                  widthPixels: 1,
                  key: ToolpathSegmentKey(
                    category: .linearMove,
                    progressEnd: 0,
                    color: color,
                  ),
                ),
                id: 'segment_$i',
              ),
          ],
        );

    setUp(() async {
      core = _PlacedAsset();
      fringe = _PlacedAsset();
      lines = _FakeLineBatch([core, fringe]);
      viewer = _CountingViewer();
      converter = _ScriptedConverter(
        ThermionCategoryResult(
          [core, fringe],
          lineBatches: [LineBatchAssets(lines)],
        ),
      );
      backend = ThermionBackend.withViewer(viewer, converter: converter);
      await backend.updateCategory('gcode', null);
      converter.conversions = 0;
    });

    test('writes the new colors once into the shared vertex buffer', () async {
      await backend.recolorCategory(
        'gcode',
        toolpath(const SceneColor(1, 0, 0, 1)),
      );

      // One write per batch: every pass draws from the uploaded buffer.
      expect(lines.writes, hasLength(1));
      expect(lines.writes.single.sublist(0, 4), [1, 0, 0, 1]);
      expect(converter.conversions, 0);
    });

    test('issues every buffer write before awaiting any', () async {
      final second = _FakeLineBatch([_PlacedAsset()]);
      converter.result = ThermionCategoryResult(
        [core, fringe, ...second.assets],
        lineBatches: [LineBatchAssets(lines), LineBatchAssets(second)],
      );
      await backend.updateCategory('gcode', null);
      final gate = Completer<void>();
      lines.gate = gate.future;
      second.gate = gate.future;

      final recolor = backend.recolorCategory(
        'gcode',
        SceneCategory(
          name: 'gcode',
          elements: [
            for (final category in [
              LineCategory.linearMove,
              LineCategory.rapidMove,
            ])
              PrimitiveElement(
                LinePrimitive(
                  start: vm.Vector3.zero(),
                  end: vm.Vector3(1, 0, 0),
                  widthPixels: 1,
                  key: ToolpathSegmentKey(
                    category: category,
                    progressEnd: 0,
                    color: const SceneColor(1, 0, 0, 1),
                  ),
                ),
              ),
          ],
        ),
      );
      await pumpEventQueue();

      expect(lines.writes, hasLength(1));
      expect(second.writes, hasLength(1));
      gate.complete();
      await recolor;
    });

    test('logs why it rebuilds', () async {
      final records = <LogRecord>[];
      final previousLevel = Logger.root.level;
      addTearDown(() => Logger.root.level = previousLevel);
      Logger.root.level = Level.ALL;
      final subscription = Logger.root.onRecord.listen(records.add);
      addTearDown(subscription.cancel);

      await backend.recolorCategory(
        'gcode',
        toolpath(const SceneColor(1, 0, 0, 1), segments: 2),
      );

      expect(
        records.map((r) => r.message),
        contains(contains('recolor falls back to a rebuild')),
      );
    });

    test('rebuilds when the line layout changed', () async {
      await backend.recolorCategory(
        'gcode',
        toolpath(const SceneColor(1, 0, 0, 1), segments: 2),
      );

      expect(lines.writes, isEmpty);
      expect(converter.conversions, 1);
    });

    test('rebuilds when a buffer is not writable', () async {
      lines.colorsWritable = false;

      await backend.recolorCategory(
        'gcode',
        toolpath(const SceneColor(1, 0, 0, 1)),
      );

      expect(lines.writes, isEmpty);
      expect(converter.conversions, 1);
    });
  });

  /// @spec §spec:off-isolate-geometry — the toolpath is built and recolored on the long-lived geometry worker
  group('ThermionBackend toolpath', () {
    late GeometryWorker worker;
    late _PackedLinesConverter converter;
    late ThermionBackend backend;
    const program = ToolpathProgram(
      text: 'G0 X0 Y0 Z5\nG1 Z-1 F300\nG1 X10 Y0\nG2 X20 Y0 I5 J0\n',
      startDistanceMode: .absolute,
      startUnits: .millimeters,
    );

    SceneCategory category({Set<int> violations = const {}}) => SceneCategory(
      name: 'gcode',
      elements: [
        ToolpathSource(
          program: program,
          style: ToolpathStyle(theme: VisualizerTheme.createTheme(.classic)),
          violatingMotionIndices: violations,
        ),
      ],
    );

    setUp(() async {
      worker = cncGeometryWorker();
      converter = _PackedLinesConverter();
      backend = ThermionBackend.withViewer(
        _CountingViewer(),
        converter: converter,
        geometryWorker: worker,
      );
      await backend.updateCategory('gcode', category());
    });

    tearDown(() async {
      backend.dispose();
      await worker.dispose();
    });

    test('a build uploads the batches the worker packed', () {
      final here = packSceneLines(category().toolpath!.segments());

      expect(converter.packed.map((b) => b.vertexCount), [
        for (final batch in here) batch.vertexCount,
      ]);
      expect(worker.programTransfers, 1);
    });

    test('a recolor writes colors without sending the program again', () async {
      final tinted = category(violations: const {2});

      await backend.recolorCategory('gcode', tinted);

      final expected = packSceneLines(tinted.toolpath!.segments());
      expect(converter.conversions, 1);
      expect(worker.programTransfers, 1);
      for (var i = 0; i < expected.length; i++) {
        expect(converter.batches[i].writes.single, expected[i].lines.colors);
      }
    });

    test(
      'a recolor during a new program\'s load shows the new program',
      () async {
        // The same moves one unit along X: the same batch layout.
        final next = SceneCategory(
          name: 'gcode',
          elements: [
            ToolpathSource(
              program: const ToolpathProgram(
                text: 'G0 X1 Y0 Z5\nG1 Z-1 F300\nG1 X11 Y0\nG2 X21 Y0 I5 J0\n',
                startDistanceMode: .absolute,
                startUnits: .millimeters,
              ),
              style: ToolpathStyle(
                theme: VisualizerTheme.createTheme(.classic),
              ),
            ),
          ],
        );

        final load = backend.updateCategory('gcode', next);
        final recolor = backend.recolorCategory('gcode', next);
        await Future.wait([load, recolor]);

        final expected = packSceneLines(next.toolpath!.segments());
        expect(converter.packed, hasLength(expected.length));
        for (var i = 0; i < expected.length; i++) {
          expect(
            converter.packed[i].lines.positions,
            expected[i].lines.positions,
          );
        }
      },
    );

    test('each frame signature builds its own segments from one program '
        'text', () async {
      const relative = FrameSignature(.work, .work, .startRelative);
      // Z is never named, so every segment ends with Z start-relative.
      const text = 'G0 X0 Y0\nG1 X10 Y0 F300\nG1 X10 Y10\n';
      SceneCategory categoryOf(FrameSignature signature) => SceneCategory(
        name: signature.categoryName,
        elements: [
          ToolpathSource(
            program: ToolpathProgram(
              text: text,
              startDistanceMode: .absolute,
              startUnits: .millimeters,
              signature: signature,
            ),
            style: ToolpathStyle(theme: VisualizerTheme.createTheme(.classic)),
          ),
        ],
      );
      final source = categoryOf(relative).toolpath!;

      await backend.updateCategory(relative.categoryName, categoryOf(relative));

      final expected = packSceneLines(source.segments());
      expect(expected, isNotEmpty);
      expect(converter.packed.map((b) => b.vertexCount), [
        for (final batch in expected) batch.vertexCount,
      ]);
      // One program per category: the work one and the start-relative one.
      expect(worker.programTransfers, 2);
    });

    test('clearing the category releases its program', () async {
      await backend.updateCategory('gcode', null);
      await backend.updateCategory('gcode', category());

      // The worker no longer held the program, so it crossed again.
      expect(worker.programTransfers, 2);
    });

    test('dispose stops the worker', () async {
      expect(worker.isRunning, isTrue);

      backend.dispose();

      expect(worker.isRunning, isFalse);
    });
  });

  /// @spec §spec:renderer-interface — a category of separately placed segments moves and dims in place
  group('ThermionBackend routes', () {
    late _FakeLineRenderer renderer;
    late ThermionBackend backend;
    final frame = FrameContext(
      viewportSize: vm.Vector2(800, 600),
      devicePixelRatio: 1,
      verticalFovRadians: _lens,
    );

    SceneCategory routes(
      List<(vm.Vector3, vm.Vector3)> endpoints, {
      bool dimmed = false,
      String name = CncSceneDescription.routesCategoryName,
    }) => SceneCategory(
      name: name,
      elements: [
        MovableSegmentsElement(
          segments: [
            for (final (i, (start, end)) in endpoints.indexed)
              MovableSegment(id: 'route_d_seg_$i', start: start, end: end),
          ],
          key: LineCategory.routeSegment,
          opacity: CncLayoutConstants.routeOpacity(dimmed: dimmed),
        ),
      ],
    );

    /// The Filament transform that maps the unit segment onto [start] to
    /// [end].
    Matrix4 placing(vm.Vector3 start, vm.Vector3 end) =>
        cncFilamentSpace.transform(lineSegmentTransform(start, end));

    /// The transform of each segment batch's asset, in build order.
    List<Matrix4?> placed() => [
      for (final batch in renderer.batches)
        (batch.assets.single as _PlacedAsset).transform,
    ];

    final a = (vm.Vector3(0, 0, 0), vm.Vector3(10, 0, 0));
    final b = (vm.Vector3(10, 0, 0), vm.Vector3(10, 20, 5));

    setUp(() async {
      renderer = _FakeLineRenderer(null, true);
      backend = ThermionBackend.withViewer(
        _InertViewer(),
        converter: _ScriptedConverter(const ThermionCategoryResult([])),
        lines: await _fakeLines(renderer),
      );
    });

    test('builds one segment per route segment, placed at its endpoints '
        'each frame', () async {
      await backend.updateCategory('routes', routes([a, b]));

      backend.prepareFrame(frame);

      expect(placed(), [placing(a.$1, a.$2), placing(b.$1, b.$2)]);
    });

    test('an endpoint update moves the segments without rebuilding '
        'them', () async {
      await backend.updateCategory('routes', routes([a, b]));
      final moved = [(a.$1, vm.Vector3(5, 5, 5)), (b.$1, vm.Vector3(1, 2, 3))];

      backend
        ..updateLineEndpoints('routes', moved)
        ..prepareFrame(frame);

      expect(renderer.batches, hasLength(2));
      expect(placed(), [
        placing(moved[0].$1, moved[0].$2),
        placing(moved[1].$1, moved[1].$2),
      ]);
    });

    test('an endpoint update of another count is ignored', () async {
      await backend.updateCategory('routes', routes([a, b]));

      backend
        ..updateLineEndpoints('routes', [a])
        ..prepareFrame(frame);

      expect(placed(), [placing(a.$1, a.$2), placing(b.$1, b.$2)]);
    });

    test('a dimmed category draws its segments dimmed, and an opacity '
        'update sets them in place', () async {
      await backend.updateCategory('routes', routes([a], dimmed: true));
      final batch = renderer.batches.single;
      final dimmed = batch.colors.single;

      expect(dimmed.a, 1);
      backend.setCategoryOpacity('routes', 1);
      await pumpEventQueue();

      final undimmed = batch.colors.last;
      expect(
        dimmed.r,
        closeTo(undimmed.r * CncLayoutConstants.dimmedRouteOpacity, 1e-6),
      );
      expect(renderer.batches, hasLength(1));
    });

    test('a rebuild destroys the segments it replaces', () async {
      await backend.updateCategory('routes', routes([a, b]));
      final first = List.of(renderer.batches);

      await backend.updateCategory('routes', routes([a]));

      expect(first.map((batch) => batch.destroyCalls), [1, 1]);
      expect(renderer.batches, hasLength(3));
    });

    test('a category of any name that holds movable segments takes '
        'endpoint updates', () async {
      await backend.updateCategory('probes', routes([a], name: 'probes'));
      final moved = [(b.$1, b.$2)];

      backend
        ..updateLineEndpoints('probes', moved)
        ..prepareFrame(frame);

      expect(placed(), [placing(b.$1, b.$2)]);
    });

    test('updates to a category built as one batch are ignored', () async {
      await backend.updateCategory('routes', routes([a]));
      await backend.updateCategory('static', null);

      backend
        ..updateLineEndpoints('static', [b])
        ..setCategoryOpacity('static', 0.5)
        ..prepareFrame(frame);
      await pumpEventQueue();

      expect(placed(), [placing(a.$1, a.$2)]);
      expect(renderer.batches.single.colors, isEmpty);
    });
  });

  /// @spec §spec:off-isolate-geometry — a build overtaken by newer input is discarded
  group('ThermionBackend stale builds', () {
    test('only the newest of overlapping updates is applied', () async {
      final converter = _ScriptedConverter(const ThermionCategoryResult([]));
      final backend = ThermionBackend.withViewer(
        _CountingViewer(),
        converter: converter,
      );

      final first = backend.updateCategory('gcode', null);
      final second = backend.updateCategory('gcode', null);
      await Future.wait([first, second]);

      expect(converter.conversions, 1);
    });

    test('updates to different categories are all applied', () async {
      final converter = _ScriptedConverter(const ThermionCategoryResult([]));
      final backend = ThermionBackend.withViewer(
        _CountingViewer(),
        converter: converter,
      );

      await Future.wait([
        backend.updateCategory('gcode', null),
        backend.updateCategory('static', null),
      ]);

      expect(converter.conversions, 2);
    });
  });

  /// @spec §spec:renderer-interface — progress is a per-category operation
  group('ThermionBackend category progress', () {
    late _FakeLineRenderer renderer;
    late ThermionBackend backend;

    setUp(() async {
      renderer = _FakeLineRenderer();
      final lines = await _fakeLines(renderer);
      backend = ThermionBackend.withViewer(
        _InertViewer(),
        converter: _OneLineConverter(lines, carriesProgress: true),
        lines: lines,
      );
    });

    test("sends a category's progress to that category's toolpath "
        'alone', () async {
      await backend.updateCategory('gcode', null);
      await backend.updateCategory('gcode_machine', null);
      final [gcode, machine] = renderer.batches;

      backend.setCategoryProgress('gcode', 0.4, windowEnd: 0.6);
      await pumpEventQueue();

      expect(gcode.progress, [(0.4, 0.6)]);
      expect(machine.progress, isEmpty);
    });

    test('turns progress off for a null cursor and window', () async {
      await backend.updateCategory('gcode', null);
      backend.setCategoryProgress('gcode', 0.4, windowEnd: 0.6);

      backend.setCategoryProgress('gcode', null);
      await pumpEventQueue();

      expect(renderer.batches.single.progress.last, (progressOff, progressOff));
    });

    test('gives a category built later the progress set for it', () async {
      backend.setCategoryProgress('gcode', 0.25);

      await backend.updateCategory('gcode', null);

      expect(renderer.batches.single.progress, [(0.25, progressOff)]);
    });

    test('draws a frame from a plain frame context', () {
      final SceneRenderer sceneRenderer = backend;

      sceneRenderer.prepareFrame(
        FrameContext(
          viewportSize: vm.Vector2(800, 600),
          devicePixelRatio: 1,
          verticalFovRadians: _lens,
        ),
      );
    });
  });

  /// @spec §spec:frame-budget — the renderer releases what it creates
  group('ThermionBackend dispose', () {
    test('a category update destroys the old line batches only', () async {
      final log = <String>[];
      final renderer = _FakeLineRenderer(log);
      final lines = await _fakeLines(renderer);
      final backend = ThermionBackend.withViewer(
        _LoggingViewer(log),
        converter: _OneLineConverter(lines),
        lines: lines,
      );
      await backend.updateCategory('gcode', null);
      await backend.updateCategory('static', null);

      await backend.updateCategory('gcode', null);

      // The line service destroys the batch, and with it its assets.
      expect(log, ['destroy line batch']);
      expect(renderer.batches.map((b) => b.destroyCalls), [1, 0, 0]);
    });

    test('releases the line batches while the viewer lives, then the viewer, '
        'then the tool indicator instances and material', () async {
      final log = <String>[];
      final lines = await _fakeLines(_FakeLineRenderer(log));
      final toolIndicator = ToolIndicatorMaterialService.withMaterial(
        _LoggingMaterial('tool', log),
      );
      await toolIndicator.createInstance(Colors.white, category: 'machine');
      final backend = ThermionBackend.withViewer(
        _LoggingViewer(log),
        converter: _ScriptedConverter(const ThermionCategoryResult([])),
        lines: lines,
        toolIndicatorMaterials: toolIndicator,
      );

      backend.dispose();
      await pumpEventQueue();

      expect(log, [
        'dispose line renderer',
        'dispose viewer',
        'destroy tool instance',
        'destroy tool',
      ]);
      expect(backend.isInitialized, false);
    });
  });

  /// @spec §spec:frame-budget-ratchet — the renderer reports its own GPU frame time
  group('ThermionBackend GPU frame times', () {
    ThermionBackend backendOver(FilamentApp<dynamic> app) =>
        ThermionBackend.withViewer(
          _InertViewer(),
          converter: _ScriptedConverter(const ThermionCategoryResult([])),
          filamentApp: app,
        );

    test('reports each measured frame newest first', () async {
      final app = _FrameHistoryApp(const [
        FrameTimingInfo(frameId: 12, gpuFrameDurationInNanos: 2500000),
        FrameTimingInfo(frameId: 11, gpuFrameDurationInNanos: 3000500),
      ]);

      final times = await backendOver(app).recentGpuFrameTimes();

      expect(times, const [
        GpuFrameTime(frameId: 12, duration: Duration(microseconds: 2500)),
        GpuFrameTime(frameId: 11, duration: Duration(microseconds: 3000)),
      ]);
    });

    test('reads the whole history Filament keeps', () async {
      final app = _FrameHistoryApp(const []);

      await backendOver(app).recentGpuFrameTimes();

      // Filament's history queue holds 16 frames, whatever
      // getMaxFrameHistorySize() reports.
      const filamentHistoryQueueLength = 16;
      expect(app.requestedCounts, [filamentHistoryQueueLength]);
    });

    test('skips frames the GPU has not timed', () async {
      final app = _FrameHistoryApp(const [
        FrameTimingInfo(frameId: 3),
        FrameTimingInfo(frameId: 2, gpuFrameDurationInNanos: 0),
        FrameTimingInfo(frameId: 1, gpuFrameDurationInNanos: 1000000),
      ]);

      final times = await backendOver(app).recentGpuFrameTimes();

      expect(times.map((t) => t.frameId), [1]);
    });

    test('reports nothing before the renderer exists', () async {
      expect(
        await ThermionBackend(
          loadAsset: loadBundledMaterial,
        ).recentGpuFrameTimes(),
        isEmpty,
      );
    });
  });

  group('ThermionBackend markers', () {
    test(
      'a frame scales a marker to its pixel diameter at its depth',
      () async {
        final asset = _TransformRecordingAsset();
        final marker = MarkerFactory.create(
          // 100 mm straight ahead of the default camera, which sits at
          // (100, 100, 80) looking along +Y.
          position: vm.Vector3(100, 200, 80),
          convention: cncConvention,
          key: LineCategory.destinationFavorite,
          diameterPixels: 10,
        );
        final backend = ThermionBackend.withViewer(
          _InertViewer(),
          converter: _ScriptedConverter(
            ThermionCategoryResult([asset], markers: {asset: marker}),
          ),
        );
        await backend.updateCategory('routes', null);

        const viewportHeight = 600.0;
        backend.prepareFrame(
          FrameContext(
            viewportSize: vm.Vector2(800, viewportHeight),
            devicePixelRatio: 1,
            verticalFovRadians: _lens,
          ),
        );

        final transform = asset.transforms.last;
        // Filament places the sphere where the CNC point converts to.
        final translation = transform.getTranslation();
        final expected = vm.Vector3(100, 80, -200);
        expect((translation - expected).length, closeTo(0, 1e-9));

        // Its radius is half its pixel diameter at its depth along the view.
        final fov = 2 * math.atan(24 / (2 * 28));
        final worldUnitsPerPixel = 2 * 100 * math.tan(fov / 2) / viewportHeight;
        final radius = transform.getColumn(0).xyz.length;
        expect(radius, closeTo(10 * worldUnitsPerPixel / 2, 1e-9));
      },
    );
  });

  /// @spec §spec:coordinate-system — the tool indicator stands along CNC Z
  group('ThermionBackend tool indicator', () {
    test('the tool category places the CNC-space tool mesh at MPos, '
        'axis up', () async {
      // The converter leaves the mesh with the CNC-to-Filament conversion
      // as its local transform.
      final asset = _PlacedAsset()
        ..transform = cncFilamentSpace.transform(vm.Matrix4.identity());
      final app = _TransformApp();
      final backend = ThermionBackend.withViewer(
        _InertViewer(),
        converter: _ScriptedConverter(ThermionCategoryResult([asset])),
        filamentApp: app,
      );
      await backend.updateCategory('tool', null);

      backend
        ..setCategoryTransform(
          'tool',
          vm.Matrix4.translation(vm.Vector3(10, 20, 30)),
        )
        ..prepareFrame(
          FrameContext(
            viewportSize: vm.Vector2(800, 600),
            devicePixelRatio: 1,
            verticalFovRadians: _lens,
          ),
        );

      // The mesh is built about its tip with its axis along CNC +Z.
      final transform = app.worldOf(asset.entity, asset.transform!);
      final tip = transform.transformed3(vm.Vector3.zero());
      final shank = transform.transformed3(vm.Vector3(0, 0, 1));
      expect(tip, cncFilamentSpace.point(vm.Vector3(10, 20, 30)));
      expect(shank - tip, vm.Vector3(0, 1, 0)); // Filament up.
    });
  });

  /// @spec §spec:model-measurements — the ground grid follows the camera's step
  group('ThermionBackend ground plane', () {
    final ground = cncGroundPlane(
      id: 'g',
      origin: vm.Vector3.zero(),
      patch: const CircularGroundPatch(radius: 200),
    );
    final frame = FrameContext(
      viewportSize: vm.Vector2(800, 600),
      devicePixelRatio: 1,
      verticalFovRadians: _lens,
    );

    test('a frame draws the grid, and redraws it only when its step '
        'changes', () async {
      final converter = _MeasuringConverter(
        ThermionCategoryResult(const [], groundPlanes: [ground]),
      );
      final backend = ThermionBackend.withViewer(
        _InertViewer(),
        converter: converter,
      );
      await backend.updateCategory('background', null);
      backend.setCameraState(
        position: vm.Vector3(0, -300, 300),
        target: vm.Vector3.zero(),
      );

      backend.prepareFrame(frame);
      await backend.renderer.pendingGroundRebuild;

      expect(converter.calls, hasLength(2));
      final grid = _primitivesOf(converter.calls.last);
      expect(grid.whereType<LinePrimitive>().map((l) => l.key).toSet(), {
        LineCategory.groundMinor,
        LineCategory.groundMajor,
      });
      // The grid draws with its patch's fade; the category does not.
      expect(converter.groundFades.first, isNull);
      final fade = converter.groundFades.last!;
      expect(fade.center, vm.Vector3.zero());
      expect(fade.radius, 200);

      // The same view keeps the step, so the grid stays as drawn.
      backend.prepareFrame(frame);
      await backend.renderer.pendingGroundRebuild;
      expect(converter.calls, hasLength(2));

      // A view from far away coarsens the step and redraws the grid.
      backend.setCameraState(
        position: vm.Vector3(0, -5000, 5000),
        target: vm.Vector3.zero(),
      );
      backend.prepareFrame(frame);
      await backend.renderer.pendingGroundRebuild;
      expect(converter.calls, hasLength(3));
    });

    test('a redraw destroys the grid it replaces', () async {
      final converter = _MeasuringConverter(
        ThermionCategoryResult(const [], groundPlanes: [ground]),
      );
      final viewer = _RecordingViewer();
      final backend = ThermionBackend.withViewer(viewer, converter: converter);
      await backend.updateCategory('background', null);
      backend.setCameraState(
        position: vm.Vector3(0, -300, 300),
        target: vm.Vector3.zero(),
      );
      final first = _InertAsset();
      converter.result = ThermionCategoryResult([first]);
      backend.prepareFrame(frame);
      await backend.renderer.pendingGroundRebuild;
      expect(viewer.destroyed, isEmpty);

      converter.result = ThermionCategoryResult([_InertAsset()]);
      backend.setCameraState(
        position: vm.Vector3(0, -5000, 5000),
        target: vm.Vector3.zero(),
      );
      backend.prepareFrame(frame);
      await backend.renderer.pendingGroundRebuild;

      expect(viewer.destroyed, [first]);
    });

    test('tearing down the category destroys the grid and stops '
        'redrawing it', () async {
      final converter = _MeasuringConverter(
        ThermionCategoryResult(const [], groundPlanes: [ground]),
      );
      final viewer = _RecordingViewer();
      final backend = ThermionBackend.withViewer(viewer, converter: converter);
      await backend.updateCategory('background', null);
      backend.setCameraState(
        position: vm.Vector3(0, -300, 300),
        target: vm.Vector3.zero(),
      );

      // The grid converts to one asset.
      final gridAsset = _InertAsset();
      converter.result = ThermionCategoryResult([gridAsset]);
      backend.prepareFrame(frame);
      await backend.renderer.pendingGroundRebuild;

      converter.result = const ThermionCategoryResult([]);
      await backend.updateCategory('background', null);
      expect(viewer.destroyed, contains(gridAsset));

      // A far view would change the step, but the grid is gone.
      final calls = converter.calls.length;
      backend.setCameraState(
        position: vm.Vector3(0, -5000, 5000),
        target: vm.Vector3.zero(),
      );
      backend.prepareFrame(frame);
      await backend.renderer.pendingGroundRebuild;
      expect(converter.calls, hasLength(calls));
    });
  });

  /// @spec §spec:model-measurements — a faint fill under the ground grid
  group('ThermionBackend ground fill', () {
    final ground = cncGroundPlane(
      id: 'g',
      origin: vm.Vector3.zero(),
      patch: const CircularGroundPatch(radius: 200),
    );
    final frame = FrameContext(
      viewportSize: vm.Vector2(800, 600),
      devicePixelRatio: 1,
      verticalFovRadians: _lens,
    );

    test('each grid draw draws the fill with the grid\'s fade, and tearing '
        'the category down destroys it', () async {
      final converter = _MeasuringConverter(
        ThermionCategoryResult(const [], groundPlanes: [ground]),
      );
      final viewer = _RecordingViewer();
      final backend = ThermionBackend.withViewer(viewer, converter: converter);
      await backend.updateCategory('background', null);
      backend.setCameraState(
        position: vm.Vector3(0, -300, 300),
        target: vm.Vector3.zero(),
      );
      final fillAsset = _InertAsset();
      converter
        ..result = const ThermionCategoryResult([])
        ..fillAsset = fillAsset;

      backend.prepareFrame(frame);
      await backend.renderer.pendingGroundRebuild;

      expect(converter.fillFades, hasLength(1));
      expect(converter.fillFades.single, same(converter.groundFades.last));

      await backend.updateCategory('background', null);
      expect(viewer.destroyed, contains(fillAsset));
    });

    /// @spec §spec:memoized-derivations — the grid is keyed by the theme
    /// its palette and label style come from
    test('another theme redraws the grid and fill at the same step', () async {
      final converter = _MeasuringConverter(
        ThermionCategoryResult(const [], groundPlanes: [ground]),
      );
      final backend = ThermionBackend.withViewer(
        _InertViewer(),
        converter: converter,
      );
      await backend.updateCategory('background', null);
      backend.setCameraState(
        position: vm.Vector3(0, -300, 300),
        target: vm.Vector3.zero(),
      );
      converter.result = const ThermionCategoryResult([]);
      backend.prepareFrame(frame);
      await backend.renderer.pendingGroundRebuild;
      final calls = converter.calls.length;

      // The theme drawn changes nothing.
      final theme = VisualizerTheme.createTheme(.highContrast);
      backend.setStyleResolver(theme);
      backend.prepareFrame(frame);
      await backend.renderer.pendingGroundRebuild;
      expect(converter.calls, hasLength(calls + 1));
      backend.setStyleResolver(theme);
      backend.prepareFrame(frame);
      await backend.renderer.pendingGroundRebuild;
      expect(converter.calls, hasLength(calls + 1));

      backend.setStyleResolver(
        VisualizerTheme.createTheme(
          .classic,
          ground: GroundPalette.derive(
            background: const Color(0xFF_FF_FF_FF),
            foreground: const Color(0xFF_3B_3B_3B),
            secondaryText: const Color(0xFF_71_71_71),
          ),
        ),
      );
      backend.prepareFrame(frame);
      await backend.renderer.pendingGroundRebuild;
      expect(converter.calls, hasLength(calls + 2));
      expect(converter.fillFades, hasLength(3));
    });
  });

  /// @spec §spec:model-measurements — a dimension draws from a fixed pool of segments
  group('ThermionBackend dimensions', () {
    test('a frame places the segments a dimension draws and hides the '
        'rest', () async {
      final renderer = _PoolRenderer();
      final dimension = cncDimension(
        id: 'd',
        from: vm.Vector3.zero(),
        to: vm.Vector3(100, 0, 0),
      );
      final backend = ThermionBackend.withViewer(
        _InertViewer(),
        converter: _MeasuringConverter(
          ThermionCategoryResult(const [], dimensions: [dimension]),
        ),
        lines: await _fakeLines(renderer),
      );
      await backend.updateCategory('background', null);
      backend.setCameraState(
        position: vm.Vector3(50, -300, 300),
        target: vm.Vector3(50, 0, 0),
      );

      backend.prepareFrame(
        FrameContext(
          viewportSize: vm.Vector2(800, 600),
          devicePixelRatio: 1,
          verticalFovRadians: _lens,
        ),
      );

      expect(renderer.pool, hasLength(DimensionElement.maxLines));
      final placed = renderer.pool.where((b) => b.transform != null);
      final hidden = renderer.pool.where((b) => b.visible == false);
      expect(placed, isNotEmpty);
      expect(hidden, isNotEmpty);
      // Each segment is placed or hidden, never both.
      expect(placed.length + hidden.length, DimensionElement.maxLines);
    });
  });

  /// @spec §spec:viewport-overlays — overlays read the camera the frame draws with
  group('ThermionBackend view camera', () {
    test('reports the camera basis and target', () {
      final backend = ThermionBackend.withViewer(
        _InertViewer(),
        converter: _MeasuringConverter(const ThermionCategoryResult([])),
      );
      backend.setCameraState(
        position: vm.Vector3(10, -300, 300),
        target: vm.Vector3(10, 0, 0),
      );

      final view = backend.viewCamera!;

      // The frame looks from where the scene puts the camera.
      expect(view.camera.position, vm.Vector3(10, -300, 300));
      expect(view.target, vm.Vector3(10, 0, 0));
    });
  });
}

/// Metadata of a machine position callout anchored at the origin.
BillboardMetadata _mPosCalloutMetadata() => BillboardMetadata.callout(
  billboard: BillboardPrimitive(
    content: const BillboardContent(
      value: LabelText('MPos', LabelType.calloutLabel),
      widthPixels: 64,
      heightPixels: 16,
    ),
    anchor: vm.Vector3.zero(),
    key: LineCategory.machinePosition,
  ),
  calloutId: 'machine_position_callout',
  calloutQuadrant: CalloutQuadrant.topRight,
  leaderStyle: const LeaderLineStyle(),
  chromeKey: LineCategory.machinePositionCallout,
);

/// An asset that records each transform set on it.
class _TransformRecordingAsset implements ThermionAsset<dynamic> {
  final transforms = <vm.Matrix4>[];

  @override
  int get entity => 1;

  @override
  Future<void> setTransform(vm.Matrix4 transform, {int? entity}) async {
    transforms.add(transform.clone());
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

extension on ToolpathSource {
  /// The segments a build on this isolate derives, parsing the program here.
  List<LinePrimitive> segments() => buildSegments(program.parse());
}

/// The primitives of each [PrimitiveElement] in [category].
List<Primitive> _primitivesOf(SceneCategory? category) => [
  for (final element in category?.elements ?? const <SceneElement>[])
    if (element case PrimitiveElement(:final primitive)) primitive,
];
