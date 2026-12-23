import 'package:mocktail/mocktail.dart';
import 'package:tech_lines/tech_lines.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart' show SceneColor;
import 'package:tech_vis_thermion/tech_vis_thermion.dart';
import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart';

class _MockRenderer extends Mock implements ScreenLineRenderer {}

class _MockBatch extends Mock implements LineBatch {}

class _MockViewer extends Mock implements ThermionViewer {}

class _MockAsset extends Mock implements ThermionAsset<dynamic> {}

/// A consumer style a mocked renderer hands out.
class _Style implements ConsumerStyle {
  @override
  String get name => 'ground_grid';
}

final _packed = packLineSegments(
  LineSegments(endpoints: Float32List(6)),
  widthPixels: 1,
);

const _style = LineStyle(widthPixels: 1, color: LinearRgba(1, 1, 1));

/// The ground grid style's asset keys the tests load from.
const LineStyleAssets _groundGrid = (body: 'grid_body', edge: 'grid_edge');

/// A loader the mocked renderer never calls.
Future<Uint8List> _noAssets(String key) async => Uint8List(0);

void main() {
  setUpAll(() {
    registerFallbackValue(_packed);
    registerFallbackValue(_style);
    registerFallbackValue(const LinearRgba(0, 0, 0));
  });

  late _MockRenderer renderer;
  late SceneLineService service;

  _MockBatch newBatch() {
    final batch = _MockBatch();
    final asset = _MockAsset();
    when(() => batch.assets).thenReturn([asset]);
    when(batch.destroy).thenAnswer((_) async {});
    when(
      () => batch.setProgress(any(), windowEnd: any(named: 'windowEnd')),
    ).thenAnswer((_) async {});
    when(() => batch.setPulse(any())).thenAnswer((_) async {});
    when(() => batch.setColor(any())).thenAnswer((_) async {});

    return batch;
  }

  setUp(() async {
    renderer = _MockRenderer();
    when(renderer.dispose).thenAnswer((_) async {});
    when(() => renderer.setPixelScale(any())).thenAnswer((_) async {});
    // As when the style's blobs are missing from the bundle.
    when(
      () => renderer.loadStyle(
        bodyAsset: any(named: 'bodyAsset'),
        edgeAsset: any(named: 'edgeAsset'),
      ),
    ).thenThrow(Exception('ground grid style not bundled'));
    service = SceneLineService(
      createRenderer: (_, _) async => renderer,
      groundGridStyleAssets: _groundGrid,
    );
    await service.initialize(_MockViewer(), _noAssets);
  });

  /// @spec §spec:screen-space-line-renderer — scene lines draw through the line renderer package, tracked by category
  group('SceneLineService', () {
    test('is not initialized until a renderer exists', () {
      expect(SceneLineService().isInitialized, isFalse);
      expect(service.isInitialized, isTrue);
    });

    test('loads the ground grid style with the line materials', () async {
      final style = _Style();
      final loading = _MockRenderer();
      when(
        () => loading.loadStyle(
          bodyAsset: _groundGrid.body,
          edgeAsset: _groundGrid.edge,
        ),
      ).thenAnswer((_) async => style);
      final lines = SceneLineService(
        createRenderer: (_, _) async => loading,
        groundGridStyleAssets: _groundGrid,
      );

      await lines.initialize(_MockViewer(), _noAssets);

      expect(lines.groundGridStyle, same(style));
    });

    test('loads no ground grid style without its assets', () async {
      final loading = _MockRenderer();
      final lines = SceneLineService(createRenderer: (_, _) async => loading);

      await lines.initialize(_MockViewer(), _noAssets);

      expect(lines.isInitialized, isTrue);
      expect(lines.groundGridStyle, isNull);
      verifyNever(
        () => loading.loadStyle(
          bodyAsset: any(named: 'bodyAsset'),
          edgeAsset: any(named: 'edgeAsset'),
        ),
      );
    });

    test('draws lines without the ground grid style when it fails to load', () {
      // The renderer from setUp fails to load the style.
      expect(service.isInitialized, isTrue);
      expect(service.groundGridStyle, isNull);
    });

    test('draws a batch in the consumer style it is given', () async {
      final style = _Style();
      final batch = newBatch();
      when(
        () => renderer.createPackedBatch(
          any(),
          any(),
          consumerStyle: any(named: 'consumerStyle'),
        ),
      ).thenAnswer((_) async => batch);

      await service.createBatch(
        _packed,
        _style,
        category: 'scene',
        consumerStyle: style,
      );

      verify(
        () => renderer.createPackedBatch(_packed, _style, consumerStyle: style),
      ).called(1);
    });

    test('creates no batch before it is initialized', () async {
      final batch = await SceneLineService().createBatch(
        _packed,
        _style,
        category: 'scene',
      );

      expect(batch, isNull);
    });

    /// Makes the renderer hand out [batch] for the next upload.
    void handOut(_MockBatch batch) => when(
      () => renderer.createPackedBatch(
        any(),
        any(),
        consumerStyle: any(named: 'consumerStyle'),
      ),
    ).thenAnswer((_) async => batch);

    test(
      "sends a category's progress to its batches that carry progress only",
      () async {
        final toolpath = newBatch();
        final edges = newBatch();
        final otherToolpath = newBatch();
        handOut(toolpath);
        await service.createBatch(
          _packed,
          _style,
          category: 'scene',
          carriesProgress: true,
        );
        handOut(edges);
        await service.createBatch(_packed, _style, category: 'scene');
        handOut(otherToolpath);
        await service.createBatch(
          _packed,
          _style,
          category: 'other',
          carriesProgress: true,
        );

        await service.setProgress('scene', 0.5, windowEnd: 0.75);
        await service.setProgress('scene', 0.5, windowEnd: 0.75);

        verify(() => toolpath.setProgress(0.5, windowEnd: 0.75)).called(1);
        verifyNever(
          () => edges.setProgress(any(), windowEnd: any(named: 'windowEnd')),
        );
        verifyNever(
          () => otherToolpath.setProgress(
            any(),
            windowEnd: any(named: 'windowEnd'),
          ),
        );
      },
    );

    test(
      "gives a new batch that carries progress its category's progress",
      () async {
        await service.setProgress('scene', 0.25);
        final toolpath = newBatch();
        handOut(toolpath);

        await service.createBatch(
          _packed,
          _style,
          category: 'scene',
          carriesProgress: true,
        );

        final windowEnd = verify(
          () => toolpath.setProgress(
            0.25,
            windowEnd: captureAny(named: 'windowEnd'),
          ),
        ).captured;
        expect(windowEnd, [progressOff]);
      },
    );

    test('glows across the window between the cursor and its end', () async {
      final toolpath = newBatch();
      handOut(toolpath);
      await service.createBatch(
        _packed,
        _style,
        category: 'scene',
        carriesProgress: true,
      );

      await service.setProgress('scene', 0.25, windowEnd: 0.75);

      final pulse =
          verify(() => toolpath.setPulse(captureAny())).captured.single
              as LinePulse;
      expect(pulse.center, 0.5);
      expect(pulse.halfLength, 0.25);
      expect(pulse.glowPixels, windowGlowPixels);
      // Full strength back to the cursor, fading toward the window end.
      expect(pulse.fadeBehind, 0);
      expect(pulse.fadeAhead, windowGlowLeadFade);
    });

    test('glows in the colour it is given', () async {
      const dark = LinearRgba(0.1, 0.1, 0.1);
      final toolpath = newBatch();
      handOut(toolpath);
      await service.createBatch(
        _packed,
        _style,
        category: 'scene',
        carriesProgress: true,
      );

      await service.setProgress('scene', 0.25, windowEnd: 0.75);
      await service.setProgress(
        'scene',
        0.25,
        windowEnd: 0.75,
        glowColor: dark,
      );

      final pulses = verify(() => toolpath.setPulse(captureAny())).captured;
      expect(pulses, hasLength(2));
      expect((pulses.last as LinePulse).color, dark);
    });

    test('draws no glow without a window', () async {
      final toolpath = newBatch();
      handOut(toolpath);
      await service.createBatch(
        _packed,
        _style,
        category: 'scene',
        carriesProgress: true,
      );

      await service.setProgress('scene', 0.25, windowEnd: 0.75);
      await service.setProgress('scene', 0.25);

      final pulses = verify(() => toolpath.setPulse(captureAny())).captured;
      expect(pulses.last, isNull);
    });

    test('gives a new batch the glow of its category window', () async {
      await service.setProgress('scene', 0.25, windowEnd: 0.75);
      final toolpath = newBatch();
      handOut(toolpath);

      await service.createBatch(
        _packed,
        _style,
        category: 'scene',
        carriesProgress: true,
      );

      final pulse =
          verify(() => toolpath.setPulse(captureAny())).captured.single
              as LinePulse;
      expect(pulse.center, 0.5);
    });

    test('pulses no glow on an empty window', () {
      expect(windowPulseOf(0.5, 0.5), isNull);
      expect(windowPulseOf(progressOff, 0.5), isNull);
      expect(windowPulseOf(0.5, progressOff), isNull);
    });

    test("keeps a category's progress across its rebuild", () async {
      await service.setProgress('scene', 0.25, windowEnd: 0.5);
      handOut(newBatch());
      await service.createBatch(
        _packed,
        _style,
        category: 'scene',
        carriesProgress: true,
      );
      await service.destroyCategory('scene');
      final rebuilt = newBatch();
      handOut(rebuilt);

      await service.createBatch(
        _packed,
        _style,
        category: 'scene',
        carriesProgress: true,
      );

      verify(() => rebuilt.setProgress(0.25, windowEnd: 0.5)).called(1);
    });

    test('leaves the progress of a category given none unset', () async {
      await service.setProgress('other', 0.25);
      final toolpath = newBatch();
      handOut(toolpath);

      await service.createBatch(
        _packed,
        _style,
        category: 'scene',
        carriesProgress: true,
      );

      verifyNever(
        () => toolpath.setProgress(any(), windowEnd: any(named: 'windowEnd')),
      );
    });

    test('ignores the progress of a category whose batches carry none, '
        'whatever its name', () async {
      final edges = newBatch();
      handOut(edges);
      await service.createBatch(_packed, _style, category: 'gcode');

      await service.setProgress('gcode', 0.5, windowEnd: 0.75);

      verifyNever(
        () => edges.setProgress(any(), windowEnd: any(named: 'windowEnd')),
      );
    });

    test('dims a category by scaling its linear color', () async {
      final route = newBatch();
      when(
        () => renderer.createPackedBatch(
          any(),
          any(),
          consumerStyle: any(named: 'consumerStyle'),
        ),
      ).thenAnswer((_) async => route);
      await service.createBatch(_packed, _style, category: 'routes');

      const base = SceneColor(1, 0.5, 0, 0.5);
      await service.dimCategory('routes', base, 0.5);

      final linear = linearRgbaOf(base);
      verify(
        () => route.setColor(
          LinearRgba(linear.r * 0.5, linear.g * 0.5, linear.b * 0.5, base.a),
        ),
      ).called(1);
    });

    test('finds the batch an asset belongs to', () async {
      final batch = newBatch();
      when(
        () => renderer.createPackedBatch(
          any(),
          any(),
          consumerStyle: any(named: 'consumerStyle'),
        ),
      ).thenAnswer((_) async => batch);
      await service.createBatch(_packed, _style, category: 'scene');

      expect(service.batchOf(batch.assets.single), same(batch));
      expect(service.batchOf(_MockAsset()), isNull);
    });

    test('destroying a category destroys only its batches', () async {
      final scene = newBatch();
      final routes = newBatch();
      when(
        () => renderer.createPackedBatch(
          any(),
          any(),
          consumerStyle: any(named: 'consumerStyle'),
        ),
      ).thenAnswer((_) async => scene);
      await service.createBatch(_packed, _style, category: 'scene');
      when(
        () => renderer.createPackedBatch(
          any(),
          any(),
          consumerStyle: any(named: 'consumerStyle'),
        ),
      ).thenAnswer((_) async => routes);
      await service.createBatch(_packed, _style, category: 'routes');

      await service.destroyCategory('scene');

      verify(scene.destroy).called(1);
      verifyNever(routes.destroy);
      expect(service.batchOf(scene.assets.single), isNull);
      expect(service.batchOf(routes.assets.single), same(routes));
    });

    test('pushes a changed pixel scale only', () async {
      await service.setPixelScale(2);
      await service.setPixelScale(2);

      verify(() => renderer.setPixelScale(2)).called(1);
    });

    test('dispose releases the renderer', () async {
      await service.dispose();

      verify(renderer.dispose).called(1);
      expect(service.isInitialized, isFalse);
    });
  });

  group('linearRgbaOf', () {
    test('converts sRGB channels and keeps alpha', () {
      const color = SceneColor(1, 0.5, 0, 0.5);
      final linear = linearRgbaOf(color);

      expect(linear.r, closeTo(1, 1e-6));
      expect(linear.g, closeTo(srgbToLinear(0.5), 1e-6));
      expect(linear.b, closeTo(0, 1e-6));
      expect(linear.a, closeTo(color.a, 1e-6));
    });
  });
}
