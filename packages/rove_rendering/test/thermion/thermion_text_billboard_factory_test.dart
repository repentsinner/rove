import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Color, TextStyle;
import 'package:rove_rendering/src/thermion/thermion_text_billboard_factory.dart';

/// Counts the live objects of each class that Flutter's memory allocation
/// events report: created minus disposed.
class _LiveObjects {
  final Map<String, int> live = {};
  final Map<Object, String> _classOf = Map.identity();

  void _onEvent(ObjectEvent event) {
    if (event is ObjectCreated) {
      _classOf[event.object] = event.className;
      live[event.className] = (live[event.className] ?? 0) + 1;
    } else if (event is ObjectDisposed) {
      final name = _classOf.remove(event.object);
      if (name != null) live[name] = live[name]! - 1;
    }
  }

  void start() => FlutterMemoryAllocations.instance.addListener(_onEvent);

  void stop() => FlutterMemoryAllocations.instance.removeListener(_onEvent);
}

void main() {
  /// @spec §spec:live-label-textures — each redraw releases the images and text layouts it creates
  group('ThermionTextBillboardFactory.rasterizeText at a fixed size', () {
    late _LiveObjects objects;

    setUp(() => objects = _LiveObjects()..start());

    tearDown(() => objects.stop());

    test('releases its picture, image, and text layout', () async {
      final image = await ThermionTextBillboardFactory.rasterizeText(
        text: 'MPos: X:1.000 Y:2.000 Z:3.000',
        textStyle: const TextStyle(fontSize: 12),
        textureWidth: 64,
        textureHeight: 16,
      );

      expect(image.pixels.length, 64 * 16 * 4);
      expect(
        objects.live.keys,
        containsAll(['Picture', 'Image', 'TextPainter']),
      );
      expect(objects.live.values.where((count) => count != 0), isEmpty);
    });
  });

  /// @spec §spec:renderer-interface — rasterized text content has the pixel size the text resolver reports
  group('ThermionTextBillboardFactory.rasterizeText', () {
    const style = TextStyle(fontSize: 12);

    test('fills the measured size without a fixed size', () async {
      final size = ThermionTextBillboardFactory.measureTextureSize(
        text: 'X',
        textStyle: style,
      );

      final image = await ThermionTextBillboardFactory.rasterizeText(
        text: 'X',
        textStyle: style,
      );

      expect((image.width, image.height), (size.width, size.height));
      expect(image.pixels, hasLength(size.width * size.height * 4));
    });

    test('fills a fixed size when given one', () async {
      final image = await ThermionTextBillboardFactory.rasterizeText(
        text: 'X',
        textStyle: style,
        textureWidth: 64,
        textureHeight: 16,
      );

      expect((image.width, image.height), (64, 16));
      expect(image.pixels, hasLength(64 * 16 * 4));
    });

    test('returns premultiplied pixels', () async {
      // Half-transparent white: straight alpha would read 255 in every
      // color channel, premultiplied reads about half.
      const halfWhite = Color(0x80FFFFFF);
      final image = await ThermionTextBillboardFactory.rasterizeText(
        text: '',
        textStyle: style,
        backgroundColor: halfWhite,
        textureWidth: 4,
        textureHeight: 4,
      );

      final pixels = image.pixels;
      for (var i = 0; i < pixels.length; i += 4) {
        final alpha = pixels[i + 3];
        expect(alpha, 0x80, reason: 'pixel ${i ~/ 4} alpha');
        for (var channel = 0; channel < 3; channel++) {
          expect(
            pixels[i + channel],
            lessThanOrEqualTo(alpha),
            reason: 'pixel ${i ~/ 4} channel $channel',
          );
        }
      }
    });
  });
}
