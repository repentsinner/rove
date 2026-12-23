import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:tool_geometry/tool_geometry.dart';

/// Tolerance for comparing lengths, in mm.
const _tolerance = 1e-9;

void main() {
  group('HolderDefinition.belowGaugeLine', () {
    // A collet nut, a flange, and a taper above the gauge line at 15 mm.
    const holder = HolderDefinition(
      segments: [
        HolderSegment(height: 10.0, lowerDiameter: 20.0, upperDiameter: 20.0),
        HolderSegment(height: 10.0, lowerDiameter: 30.0, upperDiameter: 10.0),
        HolderSegment(height: 30.0, lowerDiameter: 15.0, upperDiameter: 10.0),
      ],
      gaugeLength: 15.0,
    );

    test(
      'keeps the segments below the gauge line and cuts the one across it',
      () {
        final visible = holder.belowGaugeLine();

        expect(visible.segments, hasLength(2));
        expect(visible.segments[0].height, 10.0);
        final cut = visible.segments[1];
        expect(cut.height, closeTo(5.0, _tolerance));
        expect(cut.lowerDiameter, 30.0);
        // Halfway up a cone from 30 to 10 mm.
        expect(cut.upperDiameter, closeTo(20.0, _tolerance));
      },
    );

    test('keeps the gauge length', () {
      expect(holder.belowGaugeLine().gaugeLength, 15.0);
    });

    test('keeps every segment when the gauge line is at the top', () {
      const flush = HolderDefinition(
        segments: [
          HolderSegment(height: 10.0, lowerDiameter: 20.0, upperDiameter: 20.0),
        ],
      );

      expect(flush.belowGaugeLine().segments, hasLength(1));
      expect(flush.belowGaugeLine().segments.single.height, 10.0);
    });

    test('drops a segment that starts at the gauge line', () {
      const atBoundary = HolderDefinition(
        segments: [
          HolderSegment(height: 10.0, lowerDiameter: 20.0, upperDiameter: 20.0),
          HolderSegment(height: 30.0, lowerDiameter: 15.0, upperDiameter: 10.0),
        ],
        gaugeLength: 10.0,
      );

      expect(atBoundary.belowGaugeLine().segments, hasLength(1));
    });
  });

  group('HolderDefinition.visiblePart', () {
    // A nut 20 mm long whose gauge line sits 8 mm above its front face.
    const nut = [
      HolderSegment(height: 20.0, lowerDiameter: 30.0, upperDiameter: 30.0),
    ];
    const bore = HolderBore(diameter: 20.0, depth: 4.0);

    test('drops what sits inside the spindle on an ordinary holder', () {
      const holder = HolderDefinition(segments: nut, gaugeLength: 8.0);

      expect(holder.visiblePart().segments.single.height, 8.0);
    });

    test('keeps a nut whole, since its body wraps the spindle nose', () {
      const holder = HolderDefinition(
        segments: nut,
        gaugeLength: 8.0,
        wrapsSpindleNose: true,
      );

      expect(holder.visiblePart().segments.single.height, 20.0);
      expect(holder.visiblePart().gaugeLength, 8.0);
    });

    test('keeps the nose diameter in either part', () {
      const holder = HolderDefinition(
        segments: nut,
        gaugeLength: 8.0,
        noseDiameter: 19.0,
      );

      expect(holder.belowGaugeLine().noseDiameter, 19.0);
      expect(holder.visiblePart().noseDiameter, 19.0);
    });

    test('keeps the front bore when it cuts at the gauge line', () {
      const holder = HolderDefinition(
        segments: nut,
        gaugeLength: 8.0,
        bore: bore,
      );

      expect(holder.belowGaugeLine().bore, same(bore));
    });
  });

  group('ToolMeshGenerator.generateHolder with a front bore', () {
    const holder = HolderDefinition(
      segments: [
        HolderSegment(height: 20.0, lowerDiameter: 30.0, upperDiameter: 30.0),
      ],
      gaugeLength: 8.0,
      bore: HolderBore(diameter: 20.0, depth: 4.0),
    );
    final mesh = ToolMeshGenerator().generateHolder(holder, baseHeight: 10.0)!;

    /// The distinct (radius, height) pairs of the mesh's vertices.
    Set<(double, double)> profile() => {
      for (var i = 0; i < mesh.positions.length; i += 3)
        (
          (math.sqrt(
                        mesh.positions[i] * mesh.positions[i] +
                            mesh.positions[i + 1] * mesh.positions[i + 1],
                      ) *
                      1e3)
                  .round() /
              1e3,
          (mesh.positions[i + 2] * 1e3).round() / 1e3,
        ),
    };

    test('recesses the bore floor by its depth above the base', () {
      // The floor runs from the axis to the bore wall at base + depth.
      expect(profile(), containsAll([(0.0, 14.0), (10.0, 14.0)]));
    });

    test('opens the bore through the front face to the nut wall', () {
      expect(profile(), containsAll([(10.0, 10.0), (15.0, 10.0)]));
    });

    test('draws nothing inside the bore below its floor', () {
      for (final (radius, z) in profile()) {
        if (z < 14.0 - _tolerance) {
          expect(radius, greaterThanOrEqualTo(10.0 - 1e-3), reason: 'z=$z');
        }
      }
    });
  });
}
