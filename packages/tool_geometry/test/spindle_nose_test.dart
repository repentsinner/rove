import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:tool_geometry/tool_geometry.dart';

void main() {
  late ToolMeshGenerator generator;

  setUp(() {
    generator = ToolMeshGenerator();
  });

  group('generateSpindleNose', () {
    test('produces non-empty mesh', () {
      final mesh = generator.generateSpindleNose(
        outerDiameter: 40,
        height: 15,
        radialSegments: 8,
      );

      expect(mesh.vertexCount, greaterThan(0));
      expect(mesh.triangleCount, greaterThan(0));
      expect(mesh.positions.length, mesh.vertexCount * 3);
      expect(mesh.normals.length, mesh.vertexCount * 3);
      expect(mesh.indices.length, mesh.triangleCount * 3);
    });

    test('all vertices have radius <= outerDiameter / 2', () {
      const diameter = 40.0;
      final mesh = generator.generateSpindleNose(
        outerDiameter: diameter,
        height: 15,
        radialSegments: 16,
      );

      const maxRadius = diameter / 2 + 0.001;
      for (var i = 0; i < mesh.vertexCount; i++) {
        final x = mesh.positions[i * 3];
        final y = mesh.positions[i * 3 + 1];
        final r = math.sqrt(x * x + y * y);
        expect(r, lessThanOrEqualTo(maxRadius), reason: 'vertex $i radius $r');
      }
    });

    test('mesh spans correct Z range (0 to height)', () {
      const height = 15.0;
      final mesh = generator.generateSpindleNose(
        outerDiameter: 40,
        height: height,
        radialSegments: 8,
      );

      var minZ = double.infinity;
      var maxZ = double.negativeInfinity;
      for (var i = 0; i < mesh.vertexCount; i++) {
        final z = mesh.positions[i * 3 + 2];
        if (z < minZ) minZ = z;
        if (z > maxZ) maxZ = z;
      }

      expect(minZ, closeTo(0, 0.001));
      expect(maxZ, closeTo(height, 0.001));
    });

    test('normals are unit vectors', () {
      final mesh = generator.generateSpindleNose(
        outerDiameter: 40,
        height: 15,
        radialSegments: 8,
      );

      for (var i = 0; i < mesh.vertexCount; i++) {
        final nx = mesh.normals[i * 3];
        final ny = mesh.normals[i * 3 + 1];
        final nz = mesh.normals[i * 3 + 2];
        final len = math.sqrt(nx * nx + ny * ny + nz * nz);
        expect(len, closeTo(1.0, 0.01), reason: 'normal $i length $len');
      }
    });

    test('all triangle indices are within bounds', () {
      final mesh = generator.generateSpindleNose(
        outerDiameter: 40,
        height: 15,
        radialSegments: 8,
      );

      for (var i = 0; i < mesh.indices.length; i++) {
        expect(
          mesh.indices[i],
          lessThan(mesh.vertexCount),
          reason: 'index $i value ${mesh.indices[i]}',
        );
      }
    });
  });
}
