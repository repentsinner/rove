import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:tool_geometry/tool_geometry.dart';

/// Tolerance for comparing mesh coordinates, in mm.
const _tolerance = 1e-3;

/// Radial resolution for the meshes under test.
const _radialSegments = 16;

/// Largest angle between a triangle's face normal and any of its vertex
/// normals on a surface without hard-edge blending.
///
/// A smooth surface at [_radialSegments] and the default 8 arc segments
/// per 90° bends at most 11.25° between rings or columns; 15° leaves
/// margin while still rejecting a cap normal on a wall, which is 90° off.
const _maxNormalDeviationDegrees = 15.0;

/// Every vertex radius at heights strictly between [zLow] and [zHigh].
List<double> _radiiBetween(ToolMesh mesh, double zLow, double zHigh) => [
  for (var i = 0; i < mesh.positions.length; i += 3)
    if (mesh.positions[i + 2] > zLow + _tolerance &&
        mesh.positions[i + 2] < zHigh - _tolerance)
      math.sqrt(
        mesh.positions[i] * mesh.positions[i] +
            mesh.positions[i + 1] * mesh.positions[i + 1],
      ),
];

/// The largest radius among vertices at height [z].
double _maxRadiusAt(ToolMesh mesh, double z) {
  var largest = 0.0;
  for (var i = 0; i < mesh.positions.length; i += 3) {
    if ((mesh.positions[i + 2] - z).abs() > _tolerance) continue;
    final x = mesh.positions[i];
    final y = mesh.positions[i + 1];
    largest = math.max(largest, math.sqrt(x * x + y * y));
  }
  return largest;
}

/// The largest angle, in degrees, between a non-degenerate triangle's
/// face normal and one of its vertex normals.
double _worstNormalDeviation(ToolMesh mesh) {
  var worst = 0.0;
  final p = mesh.positions;
  final n = mesh.normals;
  for (var t = 0; t < mesh.indices.length; t += 3) {
    final a = mesh.indices[t] * 3;
    final b = mesh.indices[t + 1] * 3;
    final c = mesh.indices[t + 2] * 3;
    final e1 = [p[b] - p[a], p[b + 1] - p[a + 1], p[b + 2] - p[a + 2]];
    final e2 = [p[c] - p[a], p[c + 1] - p[a + 1], p[c + 2] - p[a + 2]];
    final f = [
      e1[1] * e2[2] - e1[2] * e2[1],
      e1[2] * e2[0] - e1[0] * e2[2],
      e1[0] * e2[1] - e1[1] * e2[0],
    ];
    final fLen = math.sqrt(f[0] * f[0] + f[1] * f[1] + f[2] * f[2]);
    // Degenerate triangles span a hard edge's duplicate rings, or meet at
    // the axis; they carry no face to compare against.
    if (fLen < 1e-9) continue;
    for (final v in [a, b, c]) {
      final dot = (f[0] * n[v] + f[1] * n[v + 1] + f[2] * n[v + 2]) / fLen;
      final degrees = math.acos(dot.clamp(-1.0, 1.0)) * 180 / math.pi;
      worst = math.max(worst, degrees);
    }
  }
  return worst;
}

// These tests check the revolved profile, so their tools carry no flutes;
// flutes are covered in fluted_cutter_test.dart.
void main() {
  final generator = ToolMeshGenerator();

  group('taper', () {
    test('a tapered end mill widens by tan(TA) per unit height', () {
      final tool = ToolDefinition(
        type: .flatEndMill,
        diameter: 6.0,
        overallLength: 50.0,
        fluteCount: 0,
        fluteLength: 20.0,
        shankDiameter: 12.0,
        taperAngle: 5.0,
      );
      final mesh = generator.generateTool(
        tool,
        radialSegments: _radialSegments,
      );

      final expected = 3.0 + 20.0 * math.tan(5.0 * math.pi / 180);
      final atFluteTop = _radiiBetween(
        mesh,
        20.0 - 2 * _tolerance,
        20.0 + 2 * _tolerance,
      );
      expect(atFluteTop, contains(closeTo(expected, _tolerance)));
      expect(_maxRadiusAt(mesh, 0), closeTo(3.0, _tolerance));
    });
  });

  group('neck', () {
    /// The distinct radii, rounded to [_tolerance], of vertices at [z].
    Set<double> radiiAt(ToolMesh mesh, double z) => {
      for (final r in _radiiBetween(
        mesh,
        z - 2 * _tolerance,
        z + 2 * _tolerance,
      ))
        (r / _tolerance).round() * _tolerance,
    };

    test('a necked tool runs at the shoulder diameter up to its length', () {
      final tool = ToolDefinition(
        type: .flatEndMill,
        diameter: 6.0,
        overallLength: 50.0,
        fluteCount: 0,
        fluteLength: 15.0,
        shankDiameter: 6.0,
        shoulderLength: 25.0,
        shoulderDiameter: 5.0,
      );
      final mesh = generator.generateTool(
        tool,
        radialSegments: _radialSegments,
      );

      // The flute top steps in to the neck; the neck top steps out to the
      // shank. Both steps share the neck radius, 2.5 mm.
      expect(
        radiiAt(mesh, 15.0),
        containsAll([closeTo(3.0, _tolerance), closeTo(2.5, _tolerance)]),
      );
      expect(
        radiiAt(mesh, 25.0),
        containsAll([closeTo(2.5, _tolerance), closeTo(3.0, _tolerance)]),
      );
    });

    test('a shoulder past LCF at full diameter extends the body', () {
      final tool = ToolDefinition(
        type: .flatEndMill,
        diameter: 6.0,
        overallLength: 50.0,
        fluteCount: 0,
        fluteLength: 15.0,
        shankDiameter: 4.0,
        shoulderLength: 25.0,
        shoulderDiameter: 6.0,
      );
      final mesh = generator.generateTool(
        tool,
        radialSegments: _radialSegments,
      );

      // No step at the flute top; the step to the 2 mm shank radius
      // happens at the shoulder.
      expect(radiiAt(mesh, 15.0), everyElement(closeTo(3.0, _tolerance)));
      expect(
        radiiAt(mesh, 25.0),
        containsAll([closeTo(3.0, _tolerance), closeTo(2.0, _tolerance)]),
      );
    });
  });

  group('hard edges', () {
    final tools = <String, ToolDefinition>{
      'flat end mill': ToolDefinition(
        type: .flatEndMill,
        diameter: 6.0,
        overallLength: 50.0,
        fluteCount: 0,
        fluteLength: 20.0,
        shankDiameter: 8.0,
      ),
      'bull nose end mill': ToolDefinition(
        type: .bullNoseEndMill,
        diameter: 10.0,
        overallLength: 60.0,
        fluteCount: 0,
        fluteLength: 20.0,
        cornerRadius: 1.0,
        shankDiameter: 8.0,
      ),
      'ball end mill': ToolDefinition(
        type: .ballEndMill,
        diameter: 10.0,
        overallLength: 60.0,
        fluteCount: 0,
        fluteLength: 20.0,
        cornerRadius: 5.0,
        shankDiameter: 8.0,
      ),
      'chamfer mill': ToolDefinition(
        type: .chamferMill,
        diameter: 12.0,
        overallLength: 50.0,
        fluteCount: 0,
        fluteLength: 10.0,
        signatureAngle: 90,
        shankDiameter: 6.0,
      ),
      'drill': ToolDefinition(
        type: .drill,
        diameter: 8.0,
        overallLength: 80.0,
        fluteCount: 0,
        fluteLength: 50.0,
        tipDiameter: 0,
        tipLength: 2.4,
        shankDiameter: 8.0,
      ),
      'necked end mill': ToolDefinition(
        type: .flatEndMill,
        diameter: 6.0,
        overallLength: 50.0,
        fluteCount: 0,
        fluteLength: 15.0,
        shoulderLength: 25.0,
        shoulderDiameter: 5.0,
      ),
    };

    for (final MapEntry(key: name, value: tool) in tools.entries) {
      test('no vertex normal on a $name blends two surfaces', () {
        final mesh = generator.generateTool(
          tool,
          radialSegments: _radialSegments,
        );

        expect(
          _worstNormalDeviation(mesh),
          lessThan(_maxNormalDeviationDegrees),
        );
      });
    }

    test('holder rings are normal to their cone walls', () {
      const holder = HolderDefinition(
        segments: [
          HolderSegment(height: 20.0, lowerDiameter: 10.0, upperDiameter: 30.0),
          HolderSegment(height: 15.0, lowerDiameter: 30.0, upperDiameter: 30.0),
        ],
      );
      final mesh = generator.generateHolder(
        holder,
        baseHeight: 50.0,
        radialSegments: _radialSegments,
      )!;

      expect(_worstNormalDeviation(mesh), lessThan(_maxNormalDeviationDegrees));
    });

    test('the spindle nose caps do not blend with its wall', () {
      final mesh = generator.generateSpindleNose(
        outerDiameter: 40.0,
        height: 15.0,
        radialSegments: _radialSegments,
      );

      expect(_worstNormalDeviation(mesh), lessThan(_maxNormalDeviationDegrees));
    });
  });

  group('mesh budget', () {
    test('a resolution past the 16-bit index range throws', () {
      final tool = ToolDefinition(
        type: .flatEndMill,
        diameter: 6.0,
        overallLength: 50.0,
        fluteCount: 0,
      );

      expect(
        () => generator.generateTool(tool, radialSegments: 1 << 16),
        throwsArgumentError,
      );
    });
  });
}
