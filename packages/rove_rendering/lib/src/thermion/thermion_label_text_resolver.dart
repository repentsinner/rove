import 'dart:math' as math;

import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:material_ui/material_ui.dart' show Color, Colors, TextStyle;
import 'package:tech_vis_renderer/tech_vis_renderer.dart'
    show SceneStyleResolver;
import 'package:tech_vis_thermion/tech_vis_thermion.dart'
    show BillboardImage, BillboardRasterizer, BillboardTextureSize;

import '../color_space.dart';
import '../visualizer_theme.dart';
import 'thermion_text_billboard_factory.dart';

/// Sets label text with Flutter's text layout, in the style the visualizer
/// theme gives each [LabelType], reports the size the renderer draws, and
/// rasterizes the text for the renderer.
///
/// One object measures and rasterizes, through
/// [ThermionTextBillboardFactory] in the same [theme], so a label's pixels
/// fill the size it was composed at. The machine position callout redraws
/// its texture in place at a worst-case size, so for
/// [LabelType.calloutLabel] the reported size is that worst case.
///
/// Sizes are logical pixels, as the scene lays labels out. Textures carry
/// [devicePixelRatio] texels for each, so a label draws with a texel for
/// each display pixel rather than stretched across several.
class ThermionLabelTextResolver
    implements LabelTextResolver, BillboardRasterizer {
  ThermionLabelTextResolver({VisualizerThemeData? theme})
    : theme = theme ?? VisualizerTheme.createTheme(.classic);

  /// Theme whose label styles and label backgrounds set the text. The app
  /// sets it when the visualizer theme changes.
  VisualizerThemeData theme;

  /// Display pixels per logical pixel of the window the visualizer draws
  /// in. The app sets it when the window's ratio changes, then has the
  /// scene redraw its labels.
  double devicePixelRatio = 1.0;

  @override
  BillboardContent resolve(TextRequest request, LabelType type) {
    final size = _textureSize(request.text, type);
    final aspectRatio = size.width / size.height;
    return BillboardContent(
      value: LabelText(request.text, type),
      widthPixels: request.heightPixels * aspectRatio,
      heightPixels: request.heightPixels,
    );
  }

  /// Sizes [text] as it rasterizes in [type]'s style, so the label draws
  /// at one texel per pixel. A [LabelType.calloutLabel] redraws in place,
  /// so it takes the box of its widest text, and a label with [liveTexts]
  /// takes the box that fits each of them.
  @override
  BillboardContent label(
    String text,
    LabelType type, {
    Iterable<String> liveTexts = const [],
  }) {
    final sizes = [
      for (final t in [text, ...liveTexts]) _textureSize(t, type),
    ];

    return BillboardContent(
      value: LabelText(text, type, live: liveTexts.isNotEmpty),
      widthPixels: sizes.map((s) => s.width).reduce(math.max).toDouble(),
      heightPixels: sizes.map((s) => s.height).reduce(math.max).toDouble(),
    );
  }

  /// Returns the texture [text] rasterizes to in [type]'s style: the
  /// worst case of a [LabelType.calloutLabel], whose text is live.
  BillboardTextureSize _textureSize(String text, LabelType type) {
    final style = theme.resolveLabelStyle(type);

    return type == LabelType.calloutLabel
        ? ThermionTextBillboardFactory.measureMaxTextureSize(textStyle: style)
        : ThermionTextBillboardFactory.measureTextureSize(
            text: text,
            textStyle: style,
          );
  }

  /// Returns a [LabelText]'s text, and null for any other content.
  @override
  String? textOf(BillboardContent content) => switch (content.value) {
    LabelText(:final text) => text,
    _ => null,
  };

  /// Returns the texture of a label whose text is live, at
  /// [devicePixelRatio]: the worst case of a [LabelType.calloutLabel], the
  /// box [label] sized for any other live label, and null for content that
  /// is not live.
  @override
  BillboardTextureSize? liveTextureSize(BillboardContent content) {
    final label = content.value;
    if (label is! LabelText) return null;
    if (label.type == LabelType.calloutLabel) {
      return ThermionTextBillboardFactory.measureMaxTextureSize(
        textStyle: theme.resolveLabelStyle(label.type),
        devicePixelRatio: devicePixelRatio,
      );
    }
    if (!label.live) return null;

    // [label] sized a live label's box to fit each of its texts.
    return (
      width: (content.widthPixels * devicePixelRatio).ceil(),
      height: (content.heightPixels * devicePixelRatio).ceil(),
    );
  }

  /// Rasterizes a [LabelText] in its type's style on its type's
  /// background at [devicePixelRatio], and returns null for any other
  /// content.
  @override
  Future<BillboardImage?> rasterize(
    BillboardContent content, {
    required Object? key,
    required SceneStyleResolver styles,
    BillboardTextureSize? size,
    String? text,
  }) async {
    final label = content.value;
    if (label is! LabelText) return null;

    return ThermionTextBillboardFactory.rasterizeText(
      text: text ?? label.text,
      textStyle: _textStyle(label.type, key, styles),
      backgroundColor: _backgroundColor(label.type, key, styles),
      devicePixelRatio: devicePixelRatio,
      textureWidth: size?.width,
      textureHeight: size?.height,
    );
  }

  /// Returns the theme's style for [type]. An axis label takes its text
  /// color from [key] (X red, Y green, Z blue).
  TextStyle _textStyle(LabelType type, Object? key, SceneStyleResolver styles) {
    final style = theme.resolveLabelStyle(type);
    if (type == .axisLabel || type == .workpieceAxisLabel) {
      return style.copyWith(color: flutterColorOf(styles.colorOf(key)));
    }

    return style;
  }

  /// Returns the background of a label of [type]: the theme's callout and
  /// destination backgrounds, [key]'s color for envelope and model labels,
  /// and transparent for any other.
  Color _backgroundColor(
    LabelType type,
    Object? key,
    SceneStyleResolver styles,
  ) => switch (type) {
    .calloutLabel => theme.calloutLabelBackgroundColor,
    .destinationLabel || .poiLabel => theme.destinationLabelBackgroundColor,
    .envelopeLabel || .modelLabel => flutterColorOf(styles.colorOf(key)),
    _ => Colors.transparent,
  };
}
