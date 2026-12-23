import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rove_rendering/rove_rendering.dart';
import 'package:rove_rendering/src/thermion/thermion_text_billboard_factory.dart';
import 'package:tech_vis_thermion/tech_vis_thermion.dart'
    show BillboardRasterizer;

BillboardContent _content(Object value) =>
    BillboardContent(value: value, widthPixels: 64, heightPixels: 16);

void main() {
  /// @spec §spec:renderer-interface — the app rasterizes label content for the renderer
  group('ThermionLabelTextResolver as a BillboardRasterizer', () {
    final theme = VisualizerTheme.createTheme(.highContrast);
    late BillboardRasterizer rasterizer;

    setUp(() => rasterizer = ThermionLabelTextResolver(theme: theme));

    test('gives a callout label a worst-case live texture', () {
      expect(
        rasterizer.liveTextureSize(
          _content(const LabelText('MPos', .calloutLabel)),
        ),
        ThermionTextBillboardFactory.measureMaxTextureSize(
          textStyle: theme.calloutLabelStyle,
        ),
      );
    });

    test('gives any other content no live texture', () {
      expect(
        rasterizer.liveTextureSize(
          _content(const LabelText('Pause', .poiLabel)),
        ),
        isNull,
      );
      expect(rasterizer.liveTextureSize(_content('plain')), isNull);
    });

    test('draws nothing for content that is not label text', () async {
      expect(
        await rasterizer.rasterize(
          _content('plain'),
          key: LineCategory.generic,
          styles: theme,
        ),
        isNull,
      );
    });

    test('draws replacement text in the content\'s style', () async {
      const size = (width: 200, height: 40);
      final image = await rasterizer.rasterize(
        _content(const LabelText('MPos', .calloutLabel)),
        key: LineCategory.machinePosition,
        styles: theme,
        size: size,
        text: 'X:1',
      );

      final expected = await ThermionTextBillboardFactory.rasterizeText(
        text: 'X:1',
        textStyle: theme.calloutLabelStyle,
        backgroundColor: theme.calloutLabelBackgroundColor,
        textureWidth: size.width,
        textureHeight: size.height,
      );
      expect((image!.width, image.height), (size.width, size.height));
      expect(image.pixels, expected.pixels);
    });
  });

  /// @spec §spec:callout-label-size — a callout label takes its text's size
  group('ThermionLabelTextResolver.label', () {
    final theme = VisualizerTheme.createTheme(.highContrast);
    late LabelTextResolver resolver;

    setUp(() => resolver = ThermionLabelTextResolver(theme: theme));

    test('sizes a label as its text measures in its style', () {
      const pause = 'Pause (L7703)\nHome';
      final measured = ThermionTextBillboardFactory.measureTextureSize(
        text: pause,
        textStyle: theme.poiLabelStyle,
      );

      final content = resolver.label(pause, .poiLabel);

      expect(content.value, const LabelText(pause, .poiLabel));
      expect(
        (content.widthPixels, content.heightPixels),
        (measured.width.toDouble(), measured.height.toDouble()),
      );
    });

    test('sizes a live label as its widest text', () {
      final box = ThermionTextBillboardFactory.measureMaxTextureSize(
        textStyle: theme.calloutLabelStyle,
      );

      final content = resolver.label('MPos: X:1', .calloutLabel);

      expect(
        (content.widthPixels, content.heightPixels),
        (box.width.toDouble(), box.height.toDouble()),
      );
    });
    test('sizes a live label for the widest of the texts it can show', () {
      const window = 'L1\nL2';
      const wider = 'Pause (L7703)\nL3';
      final widest = ThermionTextBillboardFactory.measureTextureSize(
        text: wider,
        textStyle: theme.poiLabelStyle,
      );

      final content = resolver.label(window, .poiLabel, liveTexts: [wider]);

      expect(content.value, const LabelText(window, .poiLabel, live: true));
      expect(
        (content.widthPixels, content.heightPixels),
        (widest.width.toDouble(), widest.height.toDouble()),
      );
      expect((resolver as BillboardRasterizer).liveTextureSize(content), (
        width: widest.width,
        height: widest.height,
      ));
    });
  });

  /// @spec §spec:callout-label-size — a label draws at the display's pixel
  /// density at its style's size
  group('ThermionLabelTextResolver at a display pixel ratio', () {
    final theme = VisualizerTheme.createTheme(.highContrast);
    const ratio = 2.0;
    late ThermionLabelTextResolver resolver;

    setUp(
      () =>
          resolver = ThermionLabelTextResolver(theme: theme)
            ..devicePixelRatio = ratio,
    );

    test('sizes a label in logical pixels whatever the ratio', () {
      const pause = 'Pause (L7703)';
      final atOne = ThermionLabelTextResolver(
        theme: theme,
      ).label(pause, .poiLabel);

      final content = resolver.label(pause, .poiLabel);

      expect(
        (content.widthPixels, content.heightPixels),
        (atOne.widthPixels, atOne.heightPixels),
      );
    });

    test('draws a label with a texel for each display pixel', () async {
      const pause = 'Pause (L7703)';
      final dense = ThermionTextBillboardFactory.measureTextureSize(
        text: pause,
        textStyle: theme.poiLabelStyle,
        devicePixelRatio: ratio,
      );

      final image = await resolver.rasterize(
        resolver.label(pause, .poiLabel),
        key: LineCategory.generic,
        styles: theme,
      );

      expect((image!.width, image.height), (dense.width, dense.height));
    });

    test('gives a callout a live texture at the ratio', () {
      expect(
        resolver.liveTextureSize(resolver.label('MPos', .calloutLabel)),
        ThermionTextBillboardFactory.measureMaxTextureSize(
          textStyle: theme.calloutLabelStyle,
          devicePixelRatio: ratio,
        ),
      );
    });

    test('gives a live label a texture that fits each text at the ratio', () {
      const wider = 'Pause (L7703)\nL3';
      final dense = ThermionTextBillboardFactory.measureTextureSize(
        text: wider,
        textStyle: theme.poiLabelStyle,
        devicePixelRatio: ratio,
      );

      final size = resolver.liveTextureSize(
        resolver.label('L1\nL2', .poiLabel, liveTexts: [wider]),
      );

      expect(size!.width, greaterThanOrEqualTo(dense.width));
      expect(size.height, greaterThanOrEqualTo(dense.height));
      expect(size.width, lessThanOrEqualTo(dense.width + ratio));
      expect(size.height, lessThanOrEqualTo(dense.height + ratio));
    });

    test('redraws live text at the ratio', () async {
      final content = resolver.label('MPos', .calloutLabel);
      final size = resolver.liveTextureSize(content)!;

      final image = await resolver.rasterize(
        content,
        key: LineCategory.machinePosition,
        styles: theme,
        size: size,
        text: 'X:1',
      );

      final expected = await ThermionTextBillboardFactory.rasterizeText(
        text: 'X:1',
        textStyle: theme.calloutLabelStyle,
        backgroundColor: theme.calloutLabelBackgroundColor,
        devicePixelRatio: ratio,
        textureWidth: size.width,
        textureHeight: size.height,
      );
      expect(image!.pixels, expected.pixels);
    });
  });
}
