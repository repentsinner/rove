import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tech_vis_thermion/tech_vis_thermion.dart';

/// Measures and rasterizes billboard text through Flutter's TextPainter,
/// into the premultiplied RGBA pixels `tech_vis_thermion` draws.
///
/// `ThermionLabelTextResolver` measures and rasterizes labels through it
/// in the visualizer theme's styles.
class ThermionTextBillboardFactory {
  /// Measure the texture dimensions that [text] rasterizes to in
  /// [textStyle], padding included.
  static ({int width, int height}) measureTextureSize({
    required String text,
    required TextStyle textStyle,
    double devicePixelRatio = 1.0,
    EdgeInsets padding = const EdgeInsets.all(4.0),
  }) {
    final textPainter = TextPainter(
      text: TextSpan(text: text, style: textStyle),
      textAlign: .center,
      textDirection: .ltr,
    );
    textPainter.layout();

    final width = ((textPainter.width + padding.horizontal) * devicePixelRatio)
        .ceil();
    final height = ((textPainter.height + padding.vertical) * devicePixelRatio)
        .ceil();
    textPainter.dispose();

    return (width: width, height: height);
  }

  /// Measure the texture dimensions needed for the widest position readout.
  ///
  /// Measures [PositionReadout.widest] to find the fixed texture size of
  /// callout billboards. Allocating at that size allows in-place pixel
  /// updates without geometry changes.
  static BillboardTextureSize measureMaxTextureSize({
    required TextStyle textStyle,
    double devicePixelRatio = 1.0,
    EdgeInsets padding = const EdgeInsets.all(4.0),
  }) {
    return measureTextureSize(
      text: PositionReadout.widest,
      textStyle: textStyle,
      devicePixelRatio: devicePixelRatio,
      padding: padding,
    );
  }

  /// Renders text into a fixed-size canvas.
  ///
  /// Text is centered horizontally within the canvas. Unused area is
  /// filled with [backgroundColor] (transparent by default). A fixed size
  /// lets a callout redraw into the same texture in place.
  static Future<BillboardImage> _renderFixedSize({
    required String text,
    required TextStyle textStyle,
    required int textureWidth,
    required int textureHeight,
    double devicePixelRatio = 1.0,
    Color backgroundColor = Colors.transparent,
    EdgeInsets padding = const EdgeInsets.all(4.0),
  }) async {
    final textPainter = TextPainter(
      text: TextSpan(text: text, style: textStyle),
      textAlign: .center,
      textDirection: .ltr,
    );
    textPainter.layout();

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);

    // Clear entire canvas (transparent or background color)
    canvas.drawRect(
      Rect.fromLTWH(0, 0, textureWidth.toDouble(), textureHeight.toDouble()),
      Paint()..color = backgroundColor,
    );

    // Center text horizontally within the fixed-size canvas
    final textWidthPx = textPainter.width * devicePixelRatio;
    final xOffset = (textureWidth - textWidthPx) / 2.0;

    canvas.save();
    canvas.scale(devicePixelRatio);
    textPainter.paint(canvas, Offset(xOffset / devicePixelRatio, padding.top));
    canvas.restore();
    textPainter.dispose();

    return BillboardImage(
      pixels: await _rasterize(
        recorder.endRecording(),
        textureWidth,
        textureHeight,
      ),
      width: textureWidth,
      height: textureHeight,
    );
  }

  /// Rasterize [picture] and read its RGBA pixels back, releasing the
  /// picture and the image as soon as the pixels are out.
  ///
  /// `toByteData()` returns `ImageByteFormat.rawRgba` by default, whose
  /// pixels are premultiplied, as [BillboardImage] takes them.
  ///
  /// Both hold native memory that garbage collection reclaims late. Live
  /// labels redraw on every status report, so leaving them to the
  /// collector grows memory while the machine moves
  /// (§spec:live-label-textures).
  static Future<Uint8List> _rasterize(
    ui.Picture picture,
    int width,
    int height,
  ) async {
    try {
      final image = await picture.toImage(width, height);
      try {
        final byteData = await image.toByteData();
        if (byteData == null) {
          throw Exception('Failed to convert text image to byte data');
        }

        return byteData.buffer.asUint8List();
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  }

  /// Rasterizes [text] into an RGBA image for a billboard.
  ///
  /// When [textureWidth] and [textureHeight] are given, the image has that
  /// fixed size, with the text centered horizontally, so a callout can
  /// redraw into the same texture. Otherwise the image is the size the
  /// text measures, padding included.
  static Future<BillboardImage> rasterizeText({
    required String text,
    required TextStyle textStyle,
    double devicePixelRatio = 1.0,
    Color backgroundColor = Colors.transparent,
    EdgeInsets padding = const EdgeInsets.all(4.0),
    int? textureWidth,
    int? textureHeight,
  }) async {
    if (textureWidth != null && textureHeight != null) {
      return _renderFixedSize(
        text: text,
        textStyle: textStyle,
        textureWidth: textureWidth,
        textureHeight: textureHeight,
        devicePixelRatio: devicePixelRatio,
        backgroundColor: backgroundColor,
        padding: padding,
      );
    }

    return _renderTextToPixels(
      text: text,
      textStyle: textStyle,
      devicePixelRatio: devicePixelRatio,
      backgroundColor: backgroundColor,
      padding: padding,
    );
  }

  /// Render text to raw RGBA pixel data using Flutter's TextPainter
  static Future<BillboardImage> _renderTextToPixels({
    required String text,
    required TextStyle textStyle,
    required double devicePixelRatio,
    required Color backgroundColor,
    required EdgeInsets padding,
  }) async {
    final textPainter = TextPainter(
      text: TextSpan(text: text, style: textStyle),
      textAlign: .center,
      textDirection: .ltr,
    );

    textPainter.layout();

    final textureWidth =
        ((textPainter.width + padding.horizontal) * devicePixelRatio).ceil();
    final textureHeight =
        ((textPainter.height + padding.vertical) * devicePixelRatio).ceil();

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);

    if (backgroundColor != Colors.transparent) {
      canvas.drawRect(
        Rect.fromLTWH(0, 0, textureWidth.toDouble(), textureHeight.toDouble()),
        Paint()..color = backgroundColor,
      );
    }

    canvas.save();
    canvas.scale(devicePixelRatio);
    textPainter.paint(canvas, Offset(padding.left, padding.top));
    canvas.restore();
    textPainter.dispose();

    return BillboardImage(
      pixels: await _rasterize(
        recorder.endRecording(),
        textureWidth,
        textureHeight,
      ),
      width: textureWidth,
      height: textureHeight,
    );
  }
}
