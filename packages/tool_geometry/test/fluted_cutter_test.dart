import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:tool_geometry/src/fluted_section.dart';
import 'package:tool_geometry/src/profile_builders.dart';
import 'package:tool_geometry/src/revolution.dart';
import 'package:tool_geometry/tool_geometry.dart';

/// Tolerance for comparing coordinates, in mm or radians.
const _tolerance = 1e-4;

/// Core diameter as a fraction of the cutting diameter, for three flutes.
const _coreRatio = 0.6;

/// Columns each flute gets at least.
const _columnsPerFlute = 16;

/// Share of a flute's pitch the tooth's land spans at the periphery.
const _landShare = 0.27;

/// Radial rake angle of the cutting face, in degrees.
const _rakeDegrees = 8.0;

/// Columns per ring for [flutes] flutes: the uniform columns, a pair at
/// each tooth's three creases (the cutting edge, the end of the primary
/// relief, and the heel), and one at each of its two feature angles (the
/// rake face's foot and the flute bottom). None falls on a uniform column
/// at these defaults.
int _ringColumns(int flutes) => flutes * (_columnsPerFlute + 3 * 2 + 2);

/// The angle, in the section's frame, of the first tooth's cutting edge.
///
/// The first land is centered on angle 0. A clockwise tool's teeth move
/// toward decreasing angle, so its edge leads at the land's low-angle end.
double _edgeAngle(int flutes, {required bool clockwise}) {
  final halfLand = math.pi / flutes * _landShare;
  return clockwise ? -halfLand : halfLand;
}

/// The angle, in the section's frame, of the first tooth's heel: the
/// trailing end of its land.
double _heelAngle(int flutes, {required bool clockwise}) =>
    -_edgeAngle(flutes, clockwise: clockwise);

/// Twist at height [z] for a 30° helix on a 3 mm radius, signed by hand.
double _twist(double z, {required bool clockwise}) =>
    (clockwise ? 1 : -1) * z * math.tan(30 * math.pi / 180) / 3.0;

/// One ring of a mesh: its height and the (angle, radius) of each vertex.
typedef _Ring = ({double z, List<({double angle, double radius})> vertices});

List<_Ring> _rings(ToolMesh mesh, int columns) => [
  for (var start = 0; start + columns <= mesh.vertexCount; start += columns)
    (
      z: mesh.positions[start * 3 + 2],
      vertices: [
        for (var v = start; v < start + columns; v++)
          (
            angle: math.atan2(mesh.positions[v * 3 + 1], mesh.positions[v * 3]),
            radius: math.sqrt(
              mesh.positions[v * 3] * mesh.positions[v * 3] +
                  mesh.positions[v * 3 + 1] * mesh.positions[v * 3 + 1],
            ),
          ),
      ],
    ),
];

/// The ring nearest height [z] whose vertices sit off the axis.
_Ring _ringNear(List<_Ring> rings, double z) => rings
    .where((ring) => ring.vertices.first.radius > _tolerance)
    .reduce((a, b) => (a.z - z).abs() <= (b.z - z).abs() ? a : b);

double _wrap(double angle) => math.atan2(math.sin(angle), math.cos(angle));

ToolDefinition _endMill({
  int fluteCount = 3,
  bool clockwise = true,
  double shankDiameter = 6.0,
}) => ToolDefinition(
  type: .flatEndMill,
  diameter: 6.0,
  overallLength: 50.0,
  fluteLength: 20.0,
  shankDiameter: shankDiameter,
  fluteCount: fluteCount,
  clockwise: clockwise,
);

void main() {
  final generator = ToolMeshGenerator();

  group('flute count and depth', () {
    final mesh = generator.generateTool(_endMill());
    final columns = _ringColumns(3);
    final rings = _rings(mesh, columns);

    test('gives each of three flutes at least 16 columns', () {
      expect(mesh.vertexCount % columns, 0);
      expect(rings.every((ring) => ring.vertices.length == columns), isTrue);
    });

    test('cuts one gullet per flute down to the core radius', () {
      final radii = [for (final v in _ringNear(rings, 10.0).vertices) v.radius];
      // Count runs of the ring below the land; lands carry Float32 noise,
      // so a strict local-minimum count would find spurious dips on them.
      bool inGullet(int i) => radii[i % radii.length] < 3.0 * 0.99;
      var gullets = 0;
      for (var i = 0; i < radii.length; i++) {
        if (inGullet(i) && !inGullet(i - 1 + radii.length)) gullets++;
      }

      expect(gullets, 3);
      expect(radii.reduce(math.min), closeTo(3.0 * _coreRatio, _tolerance));
      expect(radii.reduce(math.max), closeTo(3.0, _tolerance));
    });

    for (final (flutes, ratio) in [(2, 0.55), (4, 0.65), (6, 0.70)]) {
      test('a $flutes-flute core is $ratio of the diameter', () {
        final rings = _rings(
          generator.generateTool(_endMill(fluteCount: flutes)),
          _ringColumns(flutes),
        );
        final radii = _ringNear(rings, 10.0).vertices.map((v) => v.radius);

        expect(radii.reduce(math.min), closeTo(3.0 * ratio, _tolerance));
      });
    }
  });

  group('section', () {
    test('is continuous and in (0, 1] for 2 to 8 flutes, either hand', () {
      const samples = 20000;
      for (var flutes = 2; flutes <= 8; flutes++) {
        for (final clockwise in [true, false]) {
          final section = FlutedSection(
            fluteCount: flutes,
            clockwise: clockwise,
            runoutStart: 1,
            runoutEnd: 2,
          );
          var previous = section.scale(0, 0);
          for (var i = 1; i <= samples; i++) {
            final value = section.scale(2 * math.pi * i / samples, 0);
            expect(value, inExclusiveRange(0, 1 + 1e-12));
            // The steepest face, the rake, moves under 0.01 per sample.
            expect(
              (value - previous).abs(),
              lessThan(0.01),
              reason: '$flutes flutes, clockwise $clockwise, sample $i',
            );
            previous = value;
          }
        }
      }
    });
  });

  group('cutting edge', () {
    /// The steepest rise and the steepest fall of radius with angle between
    /// neighboring columns of the ring nearest [z].
    ({double rise, double fall}) steepest(ToolMesh mesh, int flutes, double z) {
      final ring = _ringNear(_rings(mesh, _ringColumns(flutes)), z).vertices;
      var rise = 0.0;
      var fall = 0.0;
      for (var i = 0; i < ring.length; i++) {
        final a = ring[i];
        final b = ring[(i + 1) % ring.length];
        final gap = _wrap(b.angle - a.angle);
        if (gap.abs() < 1e-9) continue;
        final slope = (b.radius - a.radius) / gap;
        rise = math.max(rise, slope);
        fall = math.max(fall, -slope);
      }
      return (rise: rise, fall: fall);
    }

    test('a clockwise tool cuts on the gullet\'s high-angle side', () {
      // Its teeth move toward decreasing angle, so each land's leading
      // edge, the sharp one, rises from the gullet as the angle grows.
      final s = steepest(generator.generateTool(_endMill()), 3, 10.0);
      expect(s.rise, greaterThan(5 * s.fall));
    });

    test('a counterclockwise tool cuts on the low-angle side', () {
      final s = steepest(
        generator.generateTool(_endMill(clockwise: false)),
        3,
        10.0,
      );
      expect(s.fall, greaterThan(5 * s.rise));
    });

    for (final clockwise in [true, false]) {
      final name = clockwise ? 'clockwise' : 'counterclockwise';
      final mesh = generator.generateTool(_endMill(clockwise: clockwise));
      final near = _ringNear(_rings(mesh, _ringColumns(3)), 10.0);
      final ring = near.vertices;
      final edge =
          _edgeAngle(3, clockwise: clockwise) +
          _twist(near.z, clockwise: clockwise);

      /// How far behind the edge, against the rotation, [angle] sits.
      double behind(double angle) =>
          clockwise ? _wrap(angle - edge) : _wrap(edge - angle);

      test('a $name tool leans its rake face forward by the rake angle', () {
        final tip = ring.firstWhere((v) => behind(v.angle).abs() < _tolerance);
        // The nearest column ahead of the edge is the rake face's foot.
        final foot = ring
            .where((v) => behind(v.angle) < -_tolerance)
            .reduce((a, b) => behind(a.angle) > behind(b.angle) ? a : b);
        final ex = tip.radius * math.cos(tip.angle);
        final ey = tip.radius * math.sin(tip.angle);
        final vx = foot.radius * math.cos(foot.angle) - ex;
        final vy = foot.radius * math.sin(foot.angle) - ey;
        // Inward along the radius, and forward along the rotation.
        final inward = -(vx * ex + vy * ey) / tip.radius;
        final sign = clockwise ? 1.0 : -1.0;
        final forward = sign * (vx * ey - vy * ex) / tip.radius;

        expect(
          math.atan2(forward, inward) * 180 / math.pi,
          closeTo(_rakeDegrees, 0.05),
        );
      });

      test('a $name tool relieves its land from the edge to the heel', () {
        const land = math.pi * 2 / 3 * _landShare;
        final behindEdge =
            ring
                .where(
                  (v) =>
                      behind(v.angle) > _tolerance &&
                      behind(v.angle) < land + _tolerance,
                )
                .toList()
              ..sort((a, b) => behind(a.angle).compareTo(behind(b.angle)));

        expect(behindEdge.length, greaterThan(2));
        for (var i = 1; i < behindEdge.length; i++) {
          expect(
            behindEdge[i].radius,
            lessThanOrEqualTo(behindEdge[i - 1].radius + _tolerance),
          );
        }
        expect(behindEdge.first.radius, lessThan(3.0 - 1e-3));
        expect(behindEdge.last.radius, lessThan(3.0 * 0.9));
      });
    }
  });

  group('heel', () {
    for (final clockwise in [true, false]) {
      test('a ${clockwise ? '' : 'counter'}clockwise tool has a crease where '
          'the trailing side meets the land', () {
        final mesh = generator.generateTool(_endMill(clockwise: clockwise));
        final columns = _ringColumns(3);
        final rings = _rings(mesh, columns);
        final ring = _ringNear(rings, 10.0);
        final expected =
            _heelAngle(3, clockwise: clockwise) +
            _twist(ring.z, clockwise: clockwise);
        final start = rings.indexOf(ring) * columns;
        final pair = [
          for (var i = 0; i < columns; i++)
            if (_wrap(ring.vertices[i].angle - expected).abs() < _tolerance)
              start + i,
        ];

        expect(pair, hasLength(2));
        final n = mesh.normals;
        final dot =
            n[pair[0] * 3] * n[pair[1] * 3] +
            n[pair[0] * 3 + 1] * n[pair[1] * 3 + 1] +
            n[pair[0] * 3 + 2] * n[pair[1] * 3 + 2];
        final degrees = math.acos(dot.clamp(-1.0, 1.0)) * 180 / math.pi;
        expect(degrees, greaterThan(10));
      });
    }
  });

  group('twist', () {
    for (final (hand, clockwise) in [('right', true), ('left', false)]) {
      test('a $hand-hand helix turns the cutting edge by z tan(ψ) / R', () {
        final mesh = generator.generateTool(_endMill(clockwise: clockwise));
        final ring = _ringNear(_rings(mesh, _ringColumns(3)), 10.0);
        final expected =
            _edgeAngle(3, clockwise: clockwise) +
            _twist(ring.z, clockwise: clockwise);
        final edge = ring.vertices.firstWhere(
          (v) => _wrap(v.angle - expected).abs() < _tolerance,
        );

        expect(edge.radius, closeTo(3.0, _tolerance));
      });
    }

    test('chamfer mills have straight flutes', () {
      final tool = ToolDefinition(
        type: .chamferMill,
        diameter: 12.0,
        overallLength: 50.0,
        fluteLength: 10.0,
        signatureAngle: 90,
        shankDiameter: 6.0,
      );
      final cols = _ringColumns(2);
      final rings = _rings(generator.generateTool(tool), cols);
      final low = _ringNear(rings, 2.0);
      final high = _ringNear(rings, 5.0);

      for (var i = 0; i < cols; i++) {
        expect(
          _wrap(low.vertices[i].angle - high.vertices[i].angle),
          closeTo(0, _tolerance),
        );
      }
    });
  });

  group('runout', () {
    test('above LCF + DC/2 on a full-diameter shank, the shank is round', () {
      final rings = _rings(generator.generateTool(_endMill()), _ringColumns(3));

      for (final ring in rings.where((r) => r.z > 23.0 + _tolerance)) {
        final radii = ring.vertices.map((v) => v.radius);
        expect(
          radii.reduce(math.max) - radii.reduce(math.min),
          lessThan(_tolerance),
          reason: 'ring at z=${ring.z}',
        );
      }
    });

    test('in the runout, gullets shallow as they rise', () {
      final rings = _rings(generator.generateTool(_endMill()), _ringColumns(3));
      double floorAt(double z) =>
          _ringNear(rings, z).vertices.map((v) => v.radius).reduce(math.min);

      expect(floorAt(20.0), closeTo(3.0 * _coreRatio, 1e-2));
      expect(floorAt(21.5), greaterThan(floorAt(20.0)));
      expect(floorAt(21.5), lessThan(3.0));
    });

    test('a narrower shank stays round: the runout sits below LCF', () {
      final rings = _rings(
        generator.generateTool(_endMill(shankDiameter: 4.0)),
        _ringColumns(3),
      );

      for (final ring in rings.where((r) => r.z > 20.0 + _tolerance)) {
        final radii = ring.vertices.map((v) => v.radius);
        expect(
          radii.reduce(math.max) - radii.reduce(math.min),
          lessThan(_tolerance),
          reason: 'ring at z=${ring.z}',
        );
      }
      final atFluteTop = _ringNear(
        rings,
        20.0 - 1e-3,
      ).vertices.map((v) => v.radius);
      expect(atFluteTop.reduce(math.max), closeTo(3.0, _tolerance));
    });
  });

  group('unfluted', () {
    test('a tool with no flutes is the plain revolution', () {
      final tool = _endMill(fluteCount: 0);
      final mesh = generator.generateTool(tool, radialSegments: 24);
      final revolved = revolve(buildToolProfile(tool), 24);

      expect(mesh.positions, revolved.positions);
      expect(mesh.indices, revolved.indices);
    });
  });

  group('budget', () {
    test('estimateToolBudget matches a fluted mesh', () {
      final tool = _endMill();
      final mesh = generator.generateTool(tool);
      final budget = generator.estimateToolBudget(tool);

      expect(budget.vertexCount, mesh.vertexCount);
      expect(budget.triangleCount, mesh.triangleCount);
    });
  });
}
