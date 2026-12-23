import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:tool_geometry/src/profile_builders.dart';
import 'package:tool_geometry/src/revolution.dart';
import 'package:tool_geometry/src/swept_section.dart';
import 'package:tool_geometry/tool_geometry.dart';

/// Tolerance for comparing coordinates and unit normals.
const _tolerance = 1e-6;

/// Radial resolution for the meshes under test.
const _radialSegments = 24;

/// Sides of the test polygon.
const _hexSides = 6;

/// A regular hexagon inscribed in the envelope circle: its corners touch
/// the envelope, and its flats sit at `cos(30°)` of it.
class _Hexagon extends CrossSection {
  const _Hexagon();

  static const double _sector = 2 * math.pi / _hexSides;

  @override
  double scale(double phi, double z) {
    final offset = (phi % _sector) - _sector / 2;
    return math.cos(_sector / 2) / math.cos(offset);
  }

  @override
  List<double> get creases => [for (var i = 0; i < _hexSides; i++) i * _sector];
}

/// A shallow wave, smooth everywhere, for twist and normal checks.
class _Wave extends CrossSection {
  const _Wave();

  @override
  double scale(double phi, double z) => 0.9 + 0.1 * math.cos(3 * phi);
}

/// The wave, with a column pinned at two angles between uniform columns.
class _PinnedWave extends _Wave {
  const _PinnedWave();

  @override
  List<double> get features => const [0.1, 1.0];
}

ToolDefinition _prism() =>
    ToolDefinition(type: .flatEndMill, diameter: 10.0, overallLength: 30.0);

/// The largest angle, in degrees, between a non-degenerate triangle's face
/// normal and one of its vertex normals.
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
    if (fLen < 1e-9) continue;
    for (final v in [a, b, c]) {
      final dot = (f[0] * n[v] + f[1] * n[v + 1] + f[2] * n[v + 2]) / fLen;
      worst = math.max(worst, math.acos(dot.clamp(-1.0, 1.0)) * 180 / math.pi);
    }
  }
  return worst;
}

void main() {
  group('sweep with a circle section', () {
    for (final tool in [
      _prism(),
      ToolDefinition(
        type: .ballEndMill,
        diameter: 8.0,
        overallLength: 40.0,
        fluteLength: 15.0,
        shankDiameter: 6.0,
      ),
    ]) {
      test(
        'reproduces the revolution of a ${tool.type}, vertex for vertex',
        () {
          final profile = buildToolProfile(tool);
          final revolved = revolve(profile, _radialSegments);
          final swept = sweep(profile, radialSegments: _radialSegments);

          expect(swept.vertexCount, revolved.vertexCount);
          expect(swept.indices, revolved.indices);
          for (var i = 0; i < revolved.positions.length; i++) {
            expect(
              swept.positions[i],
              closeTo(revolved.positions[i], _tolerance),
            );
            expect(swept.normals[i], closeTo(revolved.normals[i], _tolerance));
          }
        },
      );
    }
  });

  group('sweep with a faceted section', () {
    final mesh = sweep(
      buildToolProfile(_prism()),
      radialSegments: _radialSegments,
      section: const _Hexagon(),
    );

    test('shades every face flat, with distinct normals at each corner', () {
      // Positions are Float32, so a flat face's computed normal carries
      // about 1e-7 of noise per component, which acos magnifies near a dot
      // of 1 to about 0.01°.
      expect(_worstNormalDeviation(mesh), lessThan(0.05));
    });

    test('keeps every vertex inside the envelope', () {
      for (var i = 0; i < mesh.positions.length; i += 3) {
        final r = math.sqrt(
          mesh.positions[i] * mesh.positions[i] +
              mesh.positions[i + 1] * mesh.positions[i + 1],
        );
        expect(r, lessThanOrEqualTo(5.0 + _tolerance));
      }
    });

    test('adds two columns per crease to the budget', () {
      final profile = buildToolProfile(_prism());
      final budget = computeSweptBudget(
        profile,
        radialSegments: _radialSegments,
        section: const _Hexagon(),
      );

      expect(budget.vertexCount, mesh.vertexCount);
      // The hexagon's six corners fall on uniform columns of a 24-column
      // ring, so each replaces one column with two.
      expect(mesh.vertexCount, profile.length * (_radialSegments + _hexSides));
    });
  });

  group('sweep with features', () {
    test('adds one column per feature, at its angle', () {
      final profile = buildToolProfile(_prism());
      final mesh = sweep(
        profile,
        radialSegments: _radialSegments,
        section: const _PinnedWave(),
      );
      const ring = _radialSegments + 2;

      expect(mesh.vertexCount, profile.length * ring);
      expect(
        computeSweptBudget(
          profile,
          radialSegments: _radialSegments,
          section: const _PinnedWave(),
        ).vertexCount,
        mesh.vertexCount,
      );
      final angles = [
        for (var v = ring; v < 2 * ring; v++)
          math.atan2(mesh.positions[v * 3 + 1], mesh.positions[v * 3]),
      ];
      for (final f in const _PinnedWave().features) {
        expect(angles, contains(closeTo(f, 1e-6)));
      }
    });
  });

  group('sweep with twist', () {
    const twistPerMm = 0.05;
    final profile = buildToolProfile(_prism());
    final mesh = sweep(
      profile,
      radialSegments: _radialSegments,
      section: const _Wave(),
      twistPerMm: twistPerMm,
    );

    test('rotates each ring by the twist at its height', () {
      // The first column sits at φ = 0, the wave's crest; on every ring
      // off the axis, its vertex lies at angle twist(z) on the 5 mm
      // envelope radius.
      final rings = mesh.vertexCount ~/ _radialSegments;
      for (var ring = 0; ring < rings; ring++) {
        final i = ring * _radialSegments * 3;
        final x = mesh.positions[i];
        final y = mesh.positions[i + 1];
        final radius = math.sqrt(x * x + y * y);
        if (radius < _tolerance) continue;
        final expected = twistPerMm * mesh.positions[i + 2];
        final wrapped = math.atan2(math.sin(expected), math.cos(expected));
        expect(math.atan2(y, x), closeTo(wrapped, 1e-5));
        expect(radius, closeTo(5.0, 1e-5));
      }
    });

    test('adds rings so neighbors turn by at most one column', () {
      final rings = mesh.vertexCount ~/ _radialSegments;
      final heights = [
        for (var ring = 0; ring < rings; ring++)
          mesh.positions[ring * _radialSegments * 3 + 2],
      ];
      for (var k = 1; k < heights.length; k++) {
        final turn = (heights[k] - heights[k - 1]).abs() * twistPerMm;
        expect(turn, lessThanOrEqualTo(2 * math.pi / _radialSegments + 1e-9));
      }
      expect(rings, greaterThan(profile.length));
    });

    test('keeps normals perpendicular to the twisted surface', () {
      final fine = sweep(
        profile,
        radialSegments: 96,
        section: const _Wave(),
        twistPerMm: twistPerMm,
      );

      // A smooth wave at 96 columns bends a few degrees per column.
      expect(_worstNormalDeviation(fine), lessThan(5.0));
    });
  });

  group('sweep budget', () {
    test('a resolution past the 16-bit index range throws', () {
      expect(
        () => sweep(buildToolProfile(_prism()), radialSegments: 1 << 16),
        throwsArgumentError,
      );
    });

    test('a profile off the axis at either end throws', () {
      const offAxis = [
        ProfilePoint(radius: 1, height: 0, normalRadius: 1, normalHeight: 0),
        ProfilePoint(radius: 1, height: 1, normalRadius: 1, normalHeight: 0),
      ];

      expect(
        () => sweep(offAxis, radialSegments: _radialSegments),
        throwsArgumentError,
      );
    });
  });
}
