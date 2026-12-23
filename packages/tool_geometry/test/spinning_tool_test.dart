import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:tool_geometry/src/fluted_section.dart';
import 'package:tool_geometry/src/profile_builders.dart';
import 'package:tool_geometry/tool_geometry.dart';

/// Tolerance for comparing table values, as a fraction or in mm.
const _tolerance = 1e-5;

/// Tolerance for a mesh vertex on the occupancy boundary, in mm: the
/// tables are sampled, so the boundary they give is interpolated.
const _boundaryTolerance = 0.02;

/// Texels in the section and envelope tables (§spec:spinning-tool).
const _sectionTexels = 2048;
const _envelopeTexels = 512;

/// How far beyond the envelope the bound reaches, as a fraction.
const _boundMargin = 0.02;

const _inch = 25.4;

/// Height from the tip, in mm, below which the boundary check skips.
const _tipSkip = 0.25;

/// Distance, in mm, from the axis and the cast height the check skips.
const _edgeSkip = 0.05;

/// Share of the radius above the tip from which a ball's envelope texels
/// follow its arc within the tessellation's chord error.
const _ballCheckFrom = 0.25;

/// Arc steps per quarter turn the profile tessellates a ball with.
const _arcSegments = 8;

/// How far a tessellated arc of radius [r] sits inside the true arc, at
/// most, normal to it.
double _sagitta(double r) => r * (1 - math.cos(math.pi / 4 / _arcSegments));

/// The chord error measured along the radius on the arc's steep part,
/// as a multiple of the sagitta.
const _chordSlack = 2.0;

ToolDefinition _endMill({
  ToolType type = ToolType.flatEndMill,
  int flutes = 2,
}) => ToolDefinition(
  type: type,
  diameter: 0.25 * _inch,
  overallLength: 1.5 * _inch,
  fluteLength: 0.75 * _inch,
  cornerRadius: type == ToolType.ballEndMill ? 0.125 * _inch : 0,
  fluteCount: flutes,
);

/// The table value at [x], a fraction of the table's span, read the way
/// a renderer reads it: linearly between texel centers.
double _read(List<double> table, double x) {
  final t = x * table.length - 0.5;
  final i = t.floor();
  final f = t - i;
  double at(int k) => table[k.clamp(0, table.length - 1)];
  return at(i) + (at(i + 1) - at(i)) * f;
}

/// Section depth at [z] (§spec:fluted-cutters "Extent and Runout").
double _fade(SpinningToolMesh spun, double z) {
  if (z <= spun.runoutStart) return 1;
  if (z >= spun.runoutEnd) return 0;
  final t = (z - spun.runoutStart) / (spun.runoutEnd - spun.runoutStart);
  return 1 - t * t * (3 - 2 * t);
}

/// The occupancy boundary's radius at angle [theta] and height [z] at
/// rotation 0, from the tables alone.
double _boundaryRadius(SpinningToolMesh spun, double theta, double z) {
  final pitch = 2 * math.pi / spun.fluteCount;
  final phi = theta - spun.twistPerMm * math.min(z, spun.twistTop);
  final u = (phi / pitch) % 1.0;
  final s = _read(spun.section, u);
  final e = _read(spun.envelope, z / spun.castHeight);
  return e * (1 - _fade(spun, z) * (1 - s));
}

void main() {
  final generator = ToolMeshGenerator();

  group('generateSpinningTool §spec:spinning-tool', () {
    test('returns null for a tool without flutes', () {
      final tool = ToolDefinition(
        type: ToolType.flatEndMill,
        diameter: 6,
        overallLength: 40,
        fluteLength: 15,
        fluteCount: 0,
      );

      expect(generator.generateSpinningTool(tool), isNull);
    });

    test('casts up to the end of the runout', () {
      final tool = _endMill();
      final spun = generator.generateSpinningTool(tool)!;
      final sweep = FluteSweep.of(tool, 32)!;

      expect(spun.fluteCount, 2);
      expect(spun.castHeight, closeTo(sweep.section.runoutEnd, _tolerance));
      expect(spun.runoutStart, closeTo(sweep.section.runoutStart, _tolerance));
      expect(spun.runoutEnd, closeTo(sweep.section.runoutEnd, _tolerance));
      expect(spun.twistPerMm, closeTo(sweep.twistPerMm, _tolerance));
      expect(spun.twistTop, closeTo(sweep.twistTop, _tolerance));
    });

    test('samples the full-depth section over one pitch at texel centers', () {
      final tool = _endMill(flutes: 3);
      final spun = generator.generateSpinningTool(tool)!;
      final section = FluteSweep.of(tool, 32)!.section;
      const pitch = 2 * math.pi / 3;

      expect(spun.section, hasLength(_sectionTexels));
      expect(spun.sectionSlope, hasLength(_sectionTexels));
      for (final q in [0, 100, 700, 1500, _sectionTexels - 1]) {
        final phi = pitch * (q + 0.5) / _sectionTexels;
        expect(spun.section[q], closeTo(section.scale(phi, 0), _tolerance));
        expect(
          spun.sectionSlope[q],
          closeTo(section.slope(phi, 0, after: true), 1e-3),
        );
      }
    });

    test('samples the envelope radius up to the cast height', () {
      for (final type in [ToolType.flatEndMill, ToolType.ballEndMill]) {
        final tool = _endMill(type: type);
        final spun = generator.generateSpinningTool(tool)!;
        final r = tool.diameter / 2;

        expect(spun.envelope, hasLength(_envelopeTexels));
        expect(spun.envelope.last, closeTo(r, _tolerance));
        for (var q = 0; q < _envelopeTexels; q++) {
          final z = spun.castHeight * (q + 0.5) / _envelopeTexels;
          if (type == ToolType.flatEndMill) {
            expect(spun.envelope[q], closeTo(r, _tolerance));
          } else if (z >= _ballCheckFrom * r && z <= r) {
            // The ball's arc, within the chord error of its tessellation.
            expect(
              spun.envelope[q],
              closeTo(math.sqrt(z * (2 * r - z)), _chordSlack * _sagitta(r)),
            );
          }
        }
      }
    });

    test('every fluted vertex below the cast height lies on the boundary', () {
      for (final type in [ToolType.flatEndMill, ToolType.ballEndMill]) {
        final tool = _endMill(type: type);
        final spun = generator.generateSpinningTool(tool)!;
        final still = generator.generateTool(tool);
        var checked = 0;
        for (var v = 0; v < still.vertexCount; v++) {
          final x = still.positions[v * 3];
          final y = still.positions[v * 3 + 1];
          final z = still.positions[v * 3 + 2];
          final r = math.sqrt(x * x + y * y);
          // The axis, the flat bottom face and the top of the cast span
          // carry no wall of their own, and the first quarter millimetre
          // of a ball's tip is steeper than the envelope table resolves.
          final offWall =
              z <= _tipSkip ||
              z >= spun.castHeight - _edgeSkip ||
              r < _edgeSkip;
          if (offWall) continue;
          expect(
            r,
            closeTo(
              _boundaryRadius(spun, math.atan2(y, x), z),
              _boundaryTolerance,
            ),
            reason: '$type vertex $v at z = $z',
          );
          checked++;
        }
        expect(checked, greaterThan(100));
      }
    });

    test('bounds the envelope with a closed cylinder over the cast span', () {
      final tool = _endMill();
      final spun = generator.generateSpinningTool(tool)!;
      final r = tool.diameter / 2;

      expect(spun.boundRadius, closeTo(r * (1 + _boundMargin), _tolerance));
      var low = double.infinity, high = -double.infinity, reach = 0.0;
      for (var v = 0; v < spun.bound.vertexCount; v++) {
        final x = spun.bound.positions[v * 3];
        final y = spun.bound.positions[v * 3 + 1];
        final z = spun.bound.positions[v * 3 + 2];
        low = math.min(low, z);
        high = math.max(high, z);
        reach = math.max(reach, math.sqrt(x * x + y * y));
      }
      expect(low, closeTo(0, _tolerance));
      expect(high, closeTo(spun.castHeight, _tolerance));
      expect(reach, closeTo(spun.boundRadius, 1e-3));
    });

    test('draws the body from the cast height to the top of the tool', () {
      final tool = _endMill();
      final spun = generator.generateSpinningTool(tool)!;
      final profile = buildToolProfile(tool);

      var low = double.infinity, high = -double.infinity;
      for (var v = 0; v < spun.body.vertexCount; v++) {
        final z = spun.body.positions[v * 3 + 2];
        low = math.min(low, z);
        high = math.max(high, z);
      }
      expect(low, closeTo(spun.castHeight, 1e-3));
      expect(high, closeTo(profile.last.height, 1e-3));
      expect(spun.body.triangleCount, greaterThan(0));
    });

    test('holds an opaque core inside the tool at every rotation', () {
      for (final type in [ToolType.flatEndMill, ToolType.ballEndMill]) {
        final tool = _endMill(type: type);
        final spun = generator.generateSpinningTool(tool)!;
        final smin = spun.section.reduce(math.min);
        var high = -double.infinity;
        for (var v = 0; v < spun.core.vertexCount; v++) {
          final x = spun.core.positions[v * 3];
          final y = spun.core.positions[v * 3 + 1];
          final z = spun.core.positions[v * 3 + 2];
          high = math.max(high, z);
          // Inside the occupancy at its narrowest rotation.
          final e = _read(spun.envelope, z / spun.castHeight);
          final solid = e * (1 - _fade(spun, z) * (1 - smin));
          expect(
            math.sqrt(x * x + y * y),
            lessThanOrEqualTo(solid + _tolerance),
            reason: '$type core vertex $v at z = $z',
          );
        }
        expect(high, closeTo(spun.castHeight, 1e-3));
        expect(spun.core.triangleCount, greaterThan(0));
      }
    });

    test('widens the core to the envelope through the runout', () {
      final spun = generator.generateSpinningTool(_endMill())!;
      var widest = 0.0;
      for (var v = 0; v < spun.core.vertexCount; v++) {
        final x = spun.core.positions[v * 3];
        final y = spun.core.positions[v * 3 + 1];
        widest = math.max(widest, math.sqrt(x * x + y * y));
      }
      // At the runout's end every rotation is round, so the core nearly
      // fills the envelope there.
      expect(widest, greaterThan(spun.envelope.last * 0.95));
    });
  });
}
