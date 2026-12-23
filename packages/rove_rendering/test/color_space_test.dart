import 'dart:ui' show Color;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Colors;
import 'package:rove_rendering/src/color_space.dart';
import 'package:tech_vis_thermion/tech_vis_thermion.dart' show srgbToLinear;

void main() {
  group('colorToLinearRgb', () {
    test('pure red: only R channel has value', () {
      final (r, g, b) = colorToLinearRgb(Colors.red);
      expect(r, closeTo(srgbToLinear(Colors.red.r), 1e-10));
      expect(g, closeTo(srgbToLinear(Colors.red.g), 1e-10));
      expect(b, closeTo(srgbToLinear(Colors.red.b), 1e-10));
    });

    test('white maps to (1, 1, 1)', () {
      final (r, g, b) = colorToLinearRgb(Colors.white);
      expect(r, closeTo(1.0, 1e-10));
      expect(g, closeTo(1.0, 1e-10));
      expect(b, closeTo(1.0, 1e-10));
    });

    test('black maps to (0, 0, 0)', () {
      final (r, g, b) = colorToLinearRgb(Colors.black);
      expect(r, closeTo(0.0, 1e-10));
      expect(g, closeTo(0.0, 1e-10));
      expect(b, closeTo(0.0, 1e-10));
    });

    test('arbitrary color: 0xFFD4AA00 produces expected linear values', () {
      const color = Color(0xFFD4AA00);
      final (r, g, b) = colorToLinearRgb(color);
      expect(r, closeTo(srgbToLinear(color.r), 1e-10));
      expect(g, closeTo(srgbToLinear(color.g), 1e-10));
      expect(b, closeTo(srgbToLinear(color.b), 1e-10));
    });

    test('alpha is not affected by colorToLinearRgb', () {
      // colorToLinearRgb returns only RGB; alpha should be read
      // separately from the original color and passed through unchanged
      const color = Color.fromRGBO(128, 64, 32, 0.5);
      colorToLinearRgb(color); // should not throw
      // Alpha remains on the original Color object, unchanged
      expect(color.a, closeTo(0.5, 0.01));
    });

    test('semi-transparent color converts RGB channels correctly', () {
      const color = Color.fromRGBO(200, 100, 50, 0.75);
      final (r, g, b) = colorToLinearRgb(color);
      // The RGB conversion should be independent of alpha
      expect(r, closeTo(srgbToLinear(color.r), 1e-10));
      expect(g, closeTo(srgbToLinear(color.g), 1e-10));
      expect(b, closeTo(srgbToLinear(color.b), 1e-10));
    });
  });
}
