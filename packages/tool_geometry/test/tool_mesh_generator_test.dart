import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:tool_geometry/tool_geometry.dart';

/// Helper: create a minimal flat end mill definition.
ToolDefinition _flatEndMill({
  double diameter = 6.0,
  double overallLength = 50.0,
  double fluteLength = 20.0,
  double shankDiameter = 6.0,
  double cornerRadius = 0,
  double taperAngle = 0,
}) => ToolDefinition(
  type: .flatEndMill,
  diameter: diameter,
  overallLength: overallLength,
  fluteLength: fluteLength,
  shankDiameter: shankDiameter,
  cornerRadius: cornerRadius,
  taperAngle: taperAngle,
);

/// Helper: create a ball end mill definition.
ToolDefinition _ballEndMill({
  double diameter = 10.0,
  double overallLength = 75.0,
  double fluteLength = 25.0,
}) => ToolDefinition(
  type: .ballEndMill,
  diameter: diameter,
  overallLength: overallLength,
  fluteLength: fluteLength,
  shankDiameter: diameter,
  cornerRadius: diameter / 2,
);

void main() {
  late ToolMeshGenerator generator;

  setUp(() {
    generator = ToolMeshGenerator();
  });

  group('generateTool', () {
    group('flat end mill', () {
      test('produces non-empty mesh', () {
        final tool = _flatEndMill();
        final mesh = generator.generateTool(tool, radialSegments: 8);

        expect(mesh.vertexCount, greaterThan(0));
        expect(mesh.triangleCount, greaterThan(0));
        expect(mesh.positions.length, mesh.vertexCount * 3);
        expect(mesh.normals.length, mesh.vertexCount * 3);
        expect(mesh.indices.length, mesh.triangleCount * 3);
      });

      test('tip vertices are at Z=0', () {
        final tool = _flatEndMill();
        final mesh = generator.generateTool(tool, radialSegments: 8);

        // Find minimum Z value — should be 0 (tool tip)
        double minZ = double.infinity;
        for (var i = 2; i < mesh.positions.length; i += 3) {
          if (mesh.positions[i] < minZ) minZ = mesh.positions[i];
        }
        expect(minZ, closeTo(0, 0.001));
      });

      test('shank end vertices are at Z=OAL', () {
        final tool = _flatEndMill();
        final mesh = generator.generateTool(tool, radialSegments: 8);

        // Find maximum Z value — should be OAL
        double maxZ = double.negativeInfinity;
        for (var i = 2; i < mesh.positions.length; i += 3) {
          if (mesh.positions[i] > maxZ) maxZ = mesh.positions[i];
        }
        expect(maxZ, closeTo(50.0, 0.001));
      });

      test('max radius matches diameter/2', () {
        final tool = _flatEndMill(diameter: 10.0);
        final mesh = generator.generateTool(tool, radialSegments: 8);

        double maxRadius = 0;
        for (var i = 0; i < mesh.positions.length; i += 3) {
          final x = mesh.positions[i];
          final y = mesh.positions[i + 1];
          final r = math.sqrt(x * x + y * y);
          if (r > maxRadius) maxRadius = r;
        }
        expect(maxRadius, closeTo(5.0, 0.01));
      });

      test('higher radialSegments produces more vertices', () {
        final tool = _flatEndMill();
        final meshLow = generator.generateTool(tool);
        final meshHigh = generator.generateTool(tool, radialSegments: 96);

        expect(meshHigh.vertexCount, greaterThan(meshLow.vertexCount));
      });
    });

    group('ball end mill', () {
      test('produces non-empty mesh', () {
        final tool = _ballEndMill();
        final mesh = generator.generateTool(tool, radialSegments: 8);

        expect(mesh.vertexCount, greaterThan(0));
        expect(mesh.triangleCount, greaterThan(0));
      });

      test('has vertex at tool tip center (Z=0)', () {
        final tool = _ballEndMill();
        final mesh = generator.generateTool(tool, radialSegments: 16);

        // Ball end mill should have a vertex near (0, 0, 0) — the tip center
        bool hasCenter = false;
        for (var i = 0; i < mesh.positions.length; i += 3) {
          final x = mesh.positions[i];
          final y = mesh.positions[i + 1];
          final z = mesh.positions[i + 2];
          if (x.abs() < 0.01 && y.abs() < 0.01 && z.abs() < 0.01) {
            hasCenter = true;
            break;
          }
        }
        expect(
          hasCenter,
          isTrue,
          reason: 'Ball end mill should have center vertex at tip',
        );
      });
    });

    group('mesh integrity', () {
      test('all normals are unit length', () {
        final tool = _flatEndMill();
        final mesh = generator.generateTool(tool, radialSegments: 8);

        for (var i = 0; i < mesh.normals.length; i += 3) {
          final nx = mesh.normals[i];
          final ny = mesh.normals[i + 1];
          final nz = mesh.normals[i + 2];
          final length = math.sqrt(nx * nx + ny * ny + nz * nz);
          expect(
            length,
            closeTo(1.0, 0.01),
            reason: 'Normal at vertex ${i ~/ 3} has length $length',
          );
        }
      });

      test('all indices are within vertex range', () {
        final tool = _flatEndMill();
        final mesh = generator.generateTool(tool, radialSegments: 8);

        for (var i = 0; i < mesh.indices.length; i++) {
          expect(
            mesh.indices[i],
            lessThan(mesh.vertexCount),
            reason:
                'Index $i (value ${mesh.indices[i]}) '
                'exceeds vertex count ${mesh.vertexCount}',
          );
        }
      });

      test('CCW winding: face normals agree with vertex normals', () {
        final tool = _flatEndMill(diameter: 10.0);
        final mesh = generator.generateTool(tool, radialSegments: 16);

        // For each triangle, compute the face normal from the cross product
        // and check it agrees (positive dot) with the average vertex normal.
        int agreeCount = 0;
        int totalChecked = 0;

        for (var i = 0; i < mesh.indices.length; i += 3) {
          final i0 = mesh.indices[i] * 3;
          final i1 = mesh.indices[i + 1] * 3;
          final i2 = mesh.indices[i + 2] * 3;

          // Triangle vertices
          final ax = mesh.positions[i0],
              ay = mesh.positions[i0 + 1],
              az = mesh.positions[i0 + 2];
          final bx = mesh.positions[i1],
              by = mesh.positions[i1 + 1],
              bz = mesh.positions[i1 + 2];
          final cx = mesh.positions[i2],
              cy = mesh.positions[i2 + 1],
              cz = mesh.positions[i2 + 2];

          // Edge vectors
          final e1x = bx - ax, e1y = by - ay, e1z = bz - az;
          final e2x = cx - ax, e2y = cy - ay, e2z = cz - az;

          // Cross product (face normal)
          final fnx = e1y * e2z - e1z * e2y;
          final fny = e1z * e2x - e1x * e2z;
          final fnz = e1x * e2y - e1y * e2x;

          // Skip degenerate triangles
          final fnLen = math.sqrt(fnx * fnx + fny * fny + fnz * fnz);
          if (fnLen < 0.0001) continue;

          // Average vertex normal
          final avgNx =
              (mesh.normals[i0] + mesh.normals[i1] + mesh.normals[i2]) / 3;
          final avgNy =
              (mesh.normals[i0 + 1] +
                  mesh.normals[i1 + 1] +
                  mesh.normals[i2 + 1]) /
              3;
          final avgNz =
              (mesh.normals[i0 + 2] +
                  mesh.normals[i1 + 2] +
                  mesh.normals[i2 + 2]) /
              3;

          final dot = fnx * avgNx + fny * avgNy + fnz * avgNz;
          totalChecked++;
          if (dot > 0) agreeCount++;
        }

        // At least 90% of non-degenerate triangles should agree
        if (totalChecked > 0) {
          final ratio = agreeCount / totalChecked;
          expect(
            ratio,
            greaterThan(0.9),
            reason:
                'Only $agreeCount/$totalChecked face normals agree with '
                'vertex normals',
          );
        }
      });
    });

    group('different tool types produce distinct geometry', () {
      test(
        'ball end mill has more vertices than flat end mill at same resolution',
        () {
          final flat = _flatEndMill(diameter: 10.0);
          final ball = _ballEndMill();

          final flatMesh = generator.generateTool(flat, radialSegments: 16);
          final ballMesh = generator.generateTool(ball, radialSegments: 16);

          // Ball end mill has hemisphere arc adding extra profile points
          expect(ballMesh.vertexCount, greaterThan(flatMesh.vertexCount));
        },
      );
    });
  });

  group('estimateToolBudget', () {
    test('matches actual generated mesh counts', () {
      final tool = _flatEndMill();
      const radial = 16;

      final budget = generator.estimateToolBudget(tool, radialSegments: radial);
      final mesh = generator.generateTool(tool, radialSegments: radial);

      expect(budget.vertexCount, mesh.vertexCount);
      expect(budget.triangleCount, mesh.triangleCount);
    });

    test('ball end mill budget matches actual', () {
      final tool = _ballEndMill();
      const radial = 16;

      final budget = generator.estimateToolBudget(tool, radialSegments: radial);
      final mesh = generator.generateTool(tool, radialSegments: radial);

      expect(budget.vertexCount, mesh.vertexCount);
      expect(budget.triangleCount, mesh.triangleCount);
    });
  });

  group('generateHolder', () {
    test('returns null for null holder', () {
      final result = generator.generateHolder(null, baseHeight: 50.0);
      expect(result, isNull);
    });

    test('generates mesh for holder segments', () {
      const holder = HolderDefinition(
        segments: [
          HolderSegment(height: 20.0, lowerDiameter: 10.0, upperDiameter: 30.0),
          HolderSegment(height: 15.0, lowerDiameter: 30.0, upperDiameter: 30.0),
        ],
      );

      final mesh = generator.generateHolder(
        holder,
        baseHeight: 50.0,
        radialSegments: 8,
      );

      expect(mesh, isNotNull);
      expect(mesh!.vertexCount, greaterThan(0));
      expect(mesh.triangleCount, greaterThan(0));
    });

    test('holder base Z starts at the base height', () {
      const holder = HolderDefinition(
        segments: [
          HolderSegment(height: 20.0, lowerDiameter: 10.0, upperDiameter: 10.0),
        ],
      );

      final mesh = generator.generateHolder(
        holder,
        baseHeight: 50.0,
        radialSegments: 8,
      );

      double minZ = double.infinity;
      for (var i = 2; i < mesh!.positions.length; i += 3) {
        if (mesh.positions[i] < minZ) minZ = mesh.positions[i];
      }
      expect(minZ, closeTo(50.0, 0.001));
    });

    test('holder top Z matches OAL + total segment height', () {
      const holder = HolderDefinition(
        segments: [
          HolderSegment(height: 20.0, lowerDiameter: 10.0, upperDiameter: 10.0),
          HolderSegment(height: 15.0, lowerDiameter: 10.0, upperDiameter: 10.0),
        ],
      );

      final mesh = generator.generateHolder(
        holder,
        baseHeight: 50.0,
        radialSegments: 8,
      );

      double maxZ = double.negativeInfinity;
      for (var i = 2; i < mesh!.positions.length; i += 3) {
        if (mesh.positions[i] > maxZ) maxZ = mesh.positions[i];
      }
      expect(maxZ, closeTo(85.0, 0.001)); // 50 + 20 + 15
    });
  });
}
