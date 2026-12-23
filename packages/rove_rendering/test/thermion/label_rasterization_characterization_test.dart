import 'dart:typed_data';

import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Color, Colors, TextStyle;
import 'package:rove_rendering/rove_rendering.dart';
import 'package:rove_rendering/src/color_space.dart';
import 'package:rove_rendering/src/thermion/cnc_scene_drawing.dart';
import 'package:rove_rendering/src/thermion/thermion_text_billboard_factory.dart';
import 'package:rove_rendering/src/thermion/tool_indicator_material_service.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:tech_vis_thermion/tech_vis_thermion.dart';
import 'package:thermion_flutter/thermion_flutter.dart'
    show
        FilamentApp,
        Geometry,
        Material,
        MaterialInstance,
        PixelDataFormat,
        PixelDataType,
        Texture,
        TextureCompareFunc,
        TextureCompareMode,
        TextureFormat,
        TextureMagFilter,
        TextureMinFilter,
        TextureSampler,
        TextureSamplerType,
        TextureUsage,
        TextureWrapMode,
        ThermionAsset,
        ThermionViewer;
import 'package:vector_math/vector_math_64.dart' as vm;

/// One image written to a texture.
typedef _Write = ({int width, int height, Uint8List pixels});

/// A texture of the size it was created at, recording the images written
/// to it.
class _RecordingTexture implements Texture<dynamic> {
  _RecordingTexture(this.width, this.height);

  final int width;
  final int height;
  final writes = <_Write>[];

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
    writes.add((width: width, height: height, pixels: buffer));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

class _Inert implements TextureSampler, MaterialInstance<dynamic> {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _InertMaterial implements Material<dynamic> {
  @override
  Future<MaterialInstance<dynamic>> createInstance() async => _Inert();

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

class _InertAsset implements ThermionAsset<dynamic> {
  @override
  int get entity => 1;

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// A Filament app recording each texture a billboard creates.
class _RecordingApp implements FilamentApp<dynamic> {
  final textures = <_RecordingTexture>[];

  @override
  Future<Texture<dynamic>> createTexture(
    int width,
    int height, {
    int depth = 1,
    int levels = 1,
    Set<TextureUsage> flags = const {TextureUsage.TEXTURE_USAGE_SAMPLEABLE},
    TextureSamplerType textureSamplerType = TextureSamplerType.SAMPLER_2D,
    TextureFormat textureFormat = TextureFormat.RGBA32F,
    int? importedTextureHandle,
  }) async {
    final texture = _RecordingTexture(width, height);
    textures.add(texture);
    return texture;
  }

  @override
  Future<TextureSampler> createTextureSampler({
    TextureMinFilter minFilter = TextureMinFilter.LINEAR,
    TextureMagFilter magFilter = TextureMagFilter.LINEAR,
    TextureWrapMode wrapS = TextureWrapMode.CLAMP_TO_EDGE,
    TextureWrapMode wrapT = TextureWrapMode.CLAMP_TO_EDGE,
    TextureWrapMode wrapR = TextureWrapMode.CLAMP_TO_EDGE,
    double anisotropy = 0.0,
    TextureCompareMode compareMode = TextureCompareMode.NONE,
    TextureCompareFunc compareFunc = TextureCompareFunc.LESS_EQUAL,
  }) async => _Inert();

  var _nextEntity = 1000;

  @override
  Future<int> createEntity({bool createTransformComponent = true}) async =>
      _nextEntity++;

  /// Parents and transforms of category roots, which these tests leave
  /// unchecked.
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _Viewer implements ThermionViewer {
  @override
  Future<ThermionAsset<dynamic>> createGeometry(
    Geometry geometry, {
    List<MaterialInstance<dynamic>>? materialInstances,
    bool addToScene = true,
  }) async => _InertAsset();

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// A resolver that gives every key one color.
class _OneColorResolver implements SceneStyleResolver {
  const _OneColorResolver(this.color);

  final SceneColor color;

  @override
  SceneColor colorOf(Object? key) => color;

  @override
  SceneLineStyle lineStyleOf(Object? key) =>
      const SceneLineStyle(widthPixels: 1);
}

/// One call a [_ScriptedRasterizer] answered.
typedef _Rasterization = ({
  BillboardContent content,
  Object? key,
  SceneStyleResolver styles,
  BillboardTextureSize? size,
  String? text,
});

/// A rasterizer that answers with a blank image of a fixed size, or of
/// the size it is asked for, and records each call.
class _ScriptedRasterizer implements BillboardRasterizer {
  _ScriptedRasterizer({this.live});

  /// The live texture size it gives every content.
  final BillboardTextureSize? live;

  final calls = <_Rasterization>[];

  @override
  BillboardTextureSize? liveTextureSize(BillboardContent content) => live;

  @override
  String? textOf(BillboardContent content) => switch (content.value) {
    LabelText(:final text) => text,
    _ => null,
  };

  @override
  Future<BillboardImage?> rasterize(
    BillboardContent content, {
    required Object? key,
    required SceneStyleResolver styles,
    BillboardTextureSize? size,
    String? text,
  }) async {
    calls.add((
      content: content,
      key: key,
      styles: styles,
      size: size,
      text: text,
    ));
    if (content.value is! String) return null;
    final (width, height) = size == null ? (8, 2) : (size.width, size.height);
    return BillboardImage(
      pixels: Uint8List(width * height * 4),
      width: width,
      height: height,
    );
  }
}

BillboardContent _content(String text, LabelType type) => BillboardContent(
  value: LabelText(text, type),
  widthPixels: 64,
  heightPixels: 16,
);

/// The image the app's text rasterization draws [text] to.
Future<_Write> _expected(
  String text,
  TextStyle style, {
  Color background = Colors.transparent,
  ({int width, int height})? size,
}) async {
  final image = await ThermionTextBillboardFactory.rasterizeText(
    text: text,
    textStyle: style,
    backgroundColor: background,
    textureWidth: size?.width,
    textureHeight: size?.height,
  );
  return (width: image.width, height: image.height, pixels: image.pixels);
}

Matcher _drawn(_Write expected) => isA<_RecordingTexture>()
    .having((t) => (t.width, t.height), 'size', (
      expected.width,
      expected.height,
    ))
    .having((t) => t.writes.single.width, 'write width', expected.width)
    .having((t) => t.writes.single.height, 'write height', expected.height)
    .having((t) => t.writes.single.pixels, 'pixels', expected.pixels);

void main() {
  /// @spec §spec:renderer-interface — label pixels each label type draws, pinned before the rasterizer moves behind a callback
  group('label rasterization', () {
    late _RecordingApp app;
    late ThermionObjectConverter converter;
    late ThermionLabelTextResolver labels;
    final theme = VisualizerTheme.createTheme(.highContrast);
    const keyColor = SceneColor(0.2, 0.4, 0.6, 1);
    final keyFlutterColor = flutterColorOf(keyColor);

    setUp(() {
      app = _RecordingApp();
      FilamentApp.instance = app;
      labels = ThermionLabelTextResolver(theme: theme);
      converter = cncObjectConverter(
        cncSceneLines(),
        ToolIndicatorMaterialService(),
        rasterizer: labels,
        groundFillMaterialService: GroundFillMaterialService(
          groundFillMaterialAsset,
        ),
        billboardMaterialService: BillboardMaterialService.withMaterial(
          _InertMaterial(),
        ),
      )..styles = const _OneColorResolver(keyColor);
    });

    tearDown(() => FilamentApp.instance = null);

    Future<void> convert(List<SceneElement> elements) async {
      await converter.convertCategory(
        _Viewer(),
        SceneCategory(name: 'labels', elements: elements),
        categoryName: 'labels',
      );
    }

    PrimitiveElement billboard(String text, LabelType type) => PrimitiveElement(
      BillboardPrimitive(
        content: _content(text, type),
        anchor: vm.Vector3.zero(),
        key: LineCategory.generic,
      ),
    );

    test('a label draws in its type\'s style at its measured size', () async {
      await convert([billboard('Pause', .poiLabel)]);

      expect(
        app.textures.single,
        _drawn(
          await _expected(
            'Pause',
            theme.resolveLabelStyle(.poiLabel),
            background: theme.destinationLabelBackgroundColor,
          ),
        ),
      );
    });

    test('an axis label takes its text color from the resolver', () async {
      await convert([billboard('X', .axisLabel)]);

      expect(
        app.textures.single,
        _drawn(
          await _expected(
            'X',
            theme
                .resolveLabelStyle(.axisLabel)
                .copyWith(color: keyFlutterColor),
          ),
        ),
      );
    });

    test('an envelope label takes its background from the resolver', () async {
      await convert([billboard('Job', .envelopeLabel)]);

      expect(
        app.textures.single,
        _drawn(
          await _expected(
            'Job',
            theme.resolveLabelStyle(.envelopeLabel),
            background: keyFlutterColor,
          ),
        ),
      );
    });

    test('a ground label draws on a transparent background', () async {
      await convert([billboard('100', .groundLabel)]);

      expect(
        app.textures.single,
        _drawn(await _expected('100', theme.resolveLabelStyle(.groundLabel))),
      );
    });

    CalloutElement callout(String text, LabelType type) => CalloutElement(
      id: 'c',
      anchor: vm.Vector3.zero(),
      label: _content(text, type),
      key: LineCategory.machinePosition,
      leaderStyle: const LeaderLineStyle(),
    );

    test('a live-text callout draws into a worst-case texture', () async {
      await convert([callout('MPos', .calloutLabel)]);

      final size = ThermionTextBillboardFactory.measureMaxTextureSize(
        textStyle: theme.calloutLabelStyle,
      );
      expect(
        app.textures.single,
        _drawn(
          await _expected(
            'MPos',
            theme.calloutLabelStyle,
            background: theme.calloutLabelBackgroundColor,
            size: size,
          ),
        ),
      );
    });

    test('any other callout draws at its measured size', () async {
      await convert([callout('Home', .destinationLabel)]);

      expect(
        app.textures.single,
        _drawn(
          await _expected(
            'Home',
            theme.resolveLabelStyle(.destinationLabel),
            background: theme.destinationLabelBackgroundColor,
          ),
        ),
      );
    });

    test('a dimension value draws in the dimension style', () async {
      await converter.createDimensionLabel(
        _Viewer(),
        _content('12.000', .dimensionLabel),
        LineCategory.dimension,
      );

      expect(
        app.textures.single,
        _drawn(
          await _expected('12.000', theme.resolveLabelStyle(.dimensionLabel)),
        ),
      );
    });

    test('a live callout redraws new text at its texture size', () async {
      final backend = ThermionBackend.withViewer(
        _Viewer(),
        converter: converter,
        filamentApp: app,
        rasterizer: labels,
      );
      backend.setStyleResolver(theme);
      await backend.updateCategory(
        'machine',
        SceneCategory(
          name: 'machine',
          elements: [
            CalloutElement(
              id: 'machine_position_callout',
              anchor: vm.Vector3.zero(),
              label: _content('MPos', .calloutLabel),
              key: LineCategory.machinePosition,
              leaderStyle: const LeaderLineStyle(),
            ),
          ],
        ),
      );
      final texture = app.textures.single;

      backend.updateCalloutText('machine_position_callout', 'X:1');
      await backend.renderer.pendingCalloutTextUpdate;

      final size = ThermionTextBillboardFactory.measureMaxTextureSize(
        textStyle: theme.calloutLabelStyle,
      );
      final expected = await _expected(
        'X:1',
        theme.calloutLabelStyle,
        background: theme.calloutLabelBackgroundColor,
        size: size,
      );
      final redraw = texture.writes.last;
      expect(texture.writes, hasLength(2));
      expect((redraw.width, redraw.height), (expected.width, expected.height));
      expect(redraw.pixels, expected.pixels);
    });
  });

  /// @spec §spec:renderer-interface — the renderer draws the pixels the app's rasterizer returns
  group('label rasterization through a rasterizer', () {
    late _RecordingApp app;
    const resolver = _OneColorResolver(SceneColor(0.2, 0.4, 0.6, 1));
    const live = (width: 40, height: 10);

    setUp(() {
      app = _RecordingApp();
      FilamentApp.instance = app;
    });

    tearDown(() => FilamentApp.instance = null);

    ThermionObjectConverter converterOver(BillboardRasterizer rasterizer) =>
        cncObjectConverter(
          cncSceneLines(),
          ToolIndicatorMaterialService(),
          rasterizer: rasterizer,
          groundFillMaterialService: GroundFillMaterialService(
            groundFillMaterialAsset,
          ),
          billboardMaterialService: BillboardMaterialService.withMaterial(
            _InertMaterial(),
          ),
        )..styles = resolver;

    CalloutElement callout(Object value) => CalloutElement(
      id: 'machine_position_callout',
      anchor: vm.Vector3.zero(),
      label: BillboardContent(value: value, widthPixels: 64, heightPixels: 16),
      key: 'callout key',
      leaderStyle: const LeaderLineStyle(),
    );

    test('a billboard draws the image its rasterizer returns', () async {
      final rasterizer = _ScriptedRasterizer();
      const content = BillboardContent(
        value: 'label',
        widthPixels: 64,
        heightPixels: 16,
      );

      await converterOver(rasterizer).convertCategory(
        _Viewer(),
        SceneCategory(
          name: 'labels',
          elements: [
            PrimitiveElement(
              BillboardPrimitive(
                content: content,
                anchor: vm.Vector3.zero(),
                key: 'billboard key',
              ),
            ),
          ],
        ),
        categoryName: 'labels',
      );

      final call = rasterizer.calls.single;
      expect(call.content, same(content));
      expect(call.key, 'billboard key');
      expect(call.styles, same(resolver));
      expect(call.size, isNull);
      expect(call.text, isNull);
      expect((app.textures.single.width, app.textures.single.height), (8, 2));
    });

    test('content the rasterizer does not draw makes no billboard', () async {
      final result = await converterOver(_ScriptedRasterizer()).convertCategory(
        _Viewer(),
        SceneCategory(name: 'labels', elements: [callout(42)]),
        categoryName: 'labels',
      );

      expect(result.assets, isEmpty);
      expect(app.textures, isEmpty);
    });

    test('a callout with a live texture draws at that size', () async {
      final rasterizer = _ScriptedRasterizer(live: live);

      await converterOver(rasterizer).convertCategory(
        _Viewer(),
        SceneCategory(name: 'labels', elements: [callout('MPos')]),
        categoryName: 'labels',
      );

      expect(rasterizer.calls.single.size, live);
      expect(rasterizer.calls.single.key, 'callout key');
      expect(
        (app.textures.single.width, app.textures.single.height),
        (live.width, live.height),
      );
    });

    test('a live callout redraws through the rasterizer with the new text '
        'at its live size', () async {
      final rasterizer = _ScriptedRasterizer(live: live);
      final backend = ThermionBackend.withViewer(
        _Viewer(),
        converter: converterOver(rasterizer),
        filamentApp: app,
        rasterizer: rasterizer,
      )..setStyleResolver(resolver);
      await backend.updateCategory(
        'machine',
        SceneCategory(name: 'machine', elements: [callout('MPos')]),
      );

      backend.updateCalloutText('machine_position_callout', 'X:1');
      await backend.renderer.pendingCalloutTextUpdate;

      final redraw = rasterizer.calls.last;
      expect(rasterizer.calls, hasLength(2));
      expect(redraw.text, 'X:1');
      expect(redraw.size, live);
      expect(redraw.key, 'callout key');
      expect(redraw.styles, same(resolver));
      expect(app.textures.single.writes, hasLength(2));
    });

    test('a callout without a live texture is not redrawn', () async {
      final rasterizer = _ScriptedRasterizer();
      final backend = ThermionBackend.withViewer(
        _Viewer(),
        converter: converterOver(rasterizer),
        filamentApp: app,
        rasterizer: rasterizer,
      );
      await backend.updateCategory(
        'machine',
        SceneCategory(name: 'machine', elements: [callout('MPos')]),
      );

      backend.updateCalloutText('machine_position_callout', 'X:1');

      expect(backend.renderer.pendingCalloutTextUpdate, isNull);
      expect(rasterizer.calls, hasLength(1));
    });
  });
}
