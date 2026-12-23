import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:rove_rendering/src/thermion/cnc_scene_drawing.dart';

void main() {
  /// @spec §spec:tool-activity-glyphs — the spinning tool lights itself
  /// with the scene's lights
  group('spinningToolLights', () {
    test('points toward the key light, at the operator upper left, in tool '
        'coordinates', () {
      final key = spinningToolLights.key;
      final unit = 1 / math.sqrt(3);

      expect(key.x, closeTo(-unit, 1e-9));
      expect(key.y, closeTo(-unit, 1e-9));
      expect(key.z, closeTo(unit, 1e-9));
    });

    test('scales the fill and rim lights by their share of the key', () {
      expect(spinningToolLights.fill.length, closeTo(0.3, 1e-9));
      expect(spinningToolLights.rim.length, closeTo(0.2, 1e-9));
      // The rim light sits behind the machine (+Y) and above.
      expect(spinningToolLights.rim.y, greaterThan(0));
      expect(spinningToolLights.rim.z, greaterThan(0));
    });

    test("uses the exposure of Filament's default camera", () {
      // EV100 = log2(16² / (1/125)), exposure = 1 / (1.2 × 2^EV100).
      expect(filamentDefaultExposure, closeTo(2.604e-5, 1e-8));
    });
  });
}
