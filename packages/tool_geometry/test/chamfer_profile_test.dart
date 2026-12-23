import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:tool_geometry/tool_geometry.dart';

/// Tolerance for comparing mesh coordinates, in mm.
const _tolerance = 1e-3;

/// Radial segment count for the meshes under test; any count works,
/// because every ring carries a vertex at angle zero.
const _radialSegments = 8;

/// The lowest Z at which the mesh reaches [radius], within [_tolerance].
///
/// For a cone profile, that is the height where the cone meets its full
/// cutting radius.
double _lowestZAtRadius(ToolMesh mesh, double radius) {
  var lowest = double.infinity;
  for (var i = 0; i < mesh.positions.length; i += 3) {
    final x = mesh.positions[i];
    final y = mesh.positions[i + 1];
    final z = mesh.positions[i + 2];
    final r = math.sqrt(x * x + y * y);
    if ((r - radius).abs() < _tolerance && z < lowest) lowest = z;
  }
  return lowest;
}

/// The included angle, in degrees, of a cone that grows from [tipRadius]
/// to [radius] over [height].
double _includedAngle(double radius, double tipRadius, double height) =>
    2 * math.atan((radius - tipRadius) / height) * 180 / math.pi;

ToolDefinition _cone({
  ToolType type = .chamferMill,
  double diameter = 12.0,
  double signatureAngle = 90.0,
  double fluteLength = 20.0,
  double tipDiameter = 0,
}) => ToolDefinition(
  type: type,
  diameter: diameter,
  overallLength: 50.0,
  fluteLength: fluteLength,
  shankDiameter: 6.0,
  signatureAngle: signatureAngle,
  tipDiameter: tipDiameter,
);

void main() {
  final generator = ToolMeshGenerator();

  group('chamfer mill cone', () {
    test('height derives from the included angle SIG, not LCF', () {
      // A 90° cone on a 12 mm cutter reaches full radius 6 mm above the
      // tip, well below the 20 mm flute length.
      final mesh = generator.generateTool(
        _cone(),
        radialSegments: _radialSegments,
      );

      expect(_lowestZAtRadius(mesh, 6.0), closeTo(6.0, _tolerance));
    });

    test('a 60° cone is taller than a 90° cone of the same diameter', () {
      final mesh = generator.generateTool(
        _cone(signatureAngle: 60),
        radialSegments: _radialSegments,
      );

      // tan(30°) = r / h, so h = 6 / tan(30°).
      expect(
        _lowestZAtRadius(mesh, 6.0),
        closeTo(6.0 / math.tan(math.pi / 6), _tolerance),
      );
    });

    test('a flat tip shortens the cone', () {
      final mesh = generator.generateTool(
        _cone(tipDiameter: 2.0),
        radialSegments: _radialSegments,
      );

      // A 90° cone from radius 1 to radius 6 rises 5 mm.
      expect(_lowestZAtRadius(mesh, 6.0), closeTo(5.0, _tolerance));
    });

    test('the cone still reaches full diameter when taller than LCF', () {
      final mesh = generator.generateTool(
        _cone(signatureAngle: 60, fluteLength: 4.0),
        radialSegments: _radialSegments,
      );

      expect(
        _lowestZAtRadius(mesh, 6.0),
        closeTo(6.0 / math.tan(math.pi / 6), _tolerance),
      );
    });

    test('a missing SIG falls back to a cone that ends at LCF', () {
      final mesh = generator.generateTool(
        _cone(signatureAngle: 0),
        radialSegments: _radialSegments,
      );

      expect(_lowestZAtRadius(mesh, 6.0), closeTo(20.0, _tolerance));
    });

    test('above the cone, the wall stays at full diameter up to LCF', () {
      final mesh = generator.generateTool(
        _cone(),
        radialSegments: _radialSegments,
      );

      var highestAtFullRadius = double.negativeInfinity;
      for (var i = 0; i < mesh.positions.length; i += 3) {
        final x = mesh.positions[i];
        final y = mesh.positions[i + 1];
        final r = math.sqrt(x * x + y * y);
        final z = mesh.positions[i + 2];
        if ((r - 6.0).abs() < _tolerance && z > highestAtFullRadius) {
          highestAtFullRadius = z;
        }
      }
      expect(highestAtFullRadius, closeTo(20.0, _tolerance));
    });
  });

  group('counter sink', () {
    test('parses from Fusion JSON as its own type', () {
      final tool = ToolDefinition.fromFusionJson({
        'type': 'counter sink',
        'unit': 'millimeters',
        'geometry': {'DC': 10.0, 'OAL': 40.0, 'LCF': 3.0, 'SIG': 90},
      });

      expect(tool.type, ToolType.counterSink);
      expect(tool.signatureAngle, 90);
    });

    test('shares the chamfer cone profile', () {
      final mesh = generator.generateTool(
        _cone(type: .counterSink, diameter: 10.0, fluteLength: 3.0),
        radialSegments: _radialSegments,
      );

      // The 90° cone rises 5 mm, past the 3 mm flute length.
      expect(_lowestZAtRadius(mesh, 5.0), closeTo(5.0, _tolerance));
    });
  });

  group('bundled V-bits', () {
    for (final (index, angle) in [(3, 60.0), (4, 90.0)]) {
      test('the $angle° bit stores SIG $angle and renders a $angle° cone', () {
        final tool = DefaultTools.definitions[index];
        expect(tool.signatureAngle, angle);

        final mesh = generator.generateTool(
          tool,
          radialSegments: _radialSegments,
        );
        final radius = tool.diameter / 2;
        final height = _lowestZAtRadius(mesh, radius);

        expect(
          _includedAngle(radius, tool.tipDiameter / 2, height),
          closeTo(angle, 1e-6),
        );
      });
    }
  });
}
