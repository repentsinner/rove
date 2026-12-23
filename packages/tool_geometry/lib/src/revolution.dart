import 'dart:math' as math;
import 'dart:typed_data';

import 'mesh_budget.dart';
import 'profile_point.dart';
import 'tool_mesh.dart';

/// Vertices a `Uint16List` index buffer can address.
const int _maxIndexableVertices = 1 << 16;

/// Compute the mesh budget for a profile revolved with given segments.
MeshBudget computeBudget(List<ProfilePoint> profile, int radialSegments) {
  final p = profile.length;

  // Body: p rings × radialSegments vertices each
  int verts = p * radialSegments;

  // Bottom cap: if first point has radius > 0, no center vertex needed
  // because the first ring IS the cap edge. But if radius ≈ 0 it's
  // already the center. We always add a center vertex for each cap
  // where the boundary ring has radius > 0.
  final hasBottomCap = profile.first.radius > 0.001;
  final hasTopCap = profile.last.radius > 0.001;

  if (hasBottomCap) verts += 1; // center vertex
  if (hasTopCap) verts += 1;

  // Body triangles: (p - 1) quads per column × radialSegments columns × 2 tris
  int tris = (p - 1) * radialSegments * 2;

  // Cap triangles
  if (hasBottomCap) tris += radialSegments;
  if (hasTopCap) tris += radialSegments;

  return MeshBudget(vertexCount: verts, triangleCount: tris);
}

/// Revolve a 2D profile around the Z axis to produce a triangle mesh.
///
/// Profile points define (radius, height) where height → Z and the
/// point is revolved in the XY plane.
ToolMesh revolve(List<ProfilePoint> profile, int radialSegments) {
  final budget = computeBudget(profile, radialSegments);
  if (budget.vertexCount > _maxIndexableVertices) {
    throw ArgumentError.value(
      radialSegments,
      'radialSegments',
      'needs ${budget.vertexCount} vertices; a 16-bit index buffer '
          'addresses at most $_maxIndexableVertices',
    );
  }
  final positions = Float32List(budget.vertexCount * 3);
  final normals = Float32List(budget.vertexCount * 3);
  final indices = Uint16List(budget.triangleCount * 3);

  var vi = 0; // vertex write index (in floats)
  var ii = 0; // index write index

  // Helper to write a vertex and return its index.
  int addVertex(double x, double y, double z, double nx, double ny, double nz) {
    final idx = vi ~/ 3;
    positions[vi] = x;
    positions[vi + 1] = y;
    positions[vi + 2] = z;
    normals[vi] = nx;
    normals[vi + 1] = ny;
    normals[vi + 2] = nz;
    vi += 3;
    return idx;
  }

  // Generate body rings
  // ringStart[i] = index of first vertex in ring i
  final ringStart = List<int>.filled(profile.length, 0);

  for (var row = 0; row < profile.length; row++) {
    ringStart[row] = vi ~/ 3;
    final pt = profile[row];

    for (var col = 0; col < radialSegments; col++) {
      final theta = 2 * math.pi * col / radialSegments;
      final cosT = math.cos(theta);
      final sinT = math.sin(theta);

      final x = pt.radius * cosT;
      final y = pt.radius * sinT;
      final z = pt.height;

      final nx = pt.normalRadius * cosT;
      final ny = pt.normalRadius * sinT;
      final nz = pt.normalHeight;

      // Normalize the normal vector
      final nLen = math.sqrt(nx * nx + ny * ny + nz * nz);
      if (nLen > 0.0001) {
        addVertex(x, y, z, nx / nLen, ny / nLen, nz / nLen);
      } else {
        addVertex(x, y, z, 0, 0, 1);
      }
    }
  }

  // Generate body quads (two triangles each)
  for (var row = 0; row < profile.length - 1; row++) {
    for (var col = 0; col < radialSegments; col++) {
      final nextCol = (col + 1) % radialSegments;

      final a = ringStart[row] + col;
      final b = ringStart[row] + nextCol;
      final c = ringStart[row + 1] + nextCol;
      final d = ringStart[row + 1] + col;

      // Two triangles per quad, CCW winding (viewed from outside)
      indices[ii++] = a;
      indices[ii++] = b;
      indices[ii++] = d;

      indices[ii++] = b;
      indices[ii++] = c;
      indices[ii++] = d;
    }
  }

  // Bottom cap
  if (profile.first.radius > 0.001) {
    final centerIdx = addVertex(0, 0, profile.first.height, 0, 0, -1);
    final firstRing = ringStart[0];
    for (var col = 0; col < radialSegments; col++) {
      final nextCol = (col + 1) % radialSegments;
      // CCW when viewed from below (looking in +Z direction)
      indices[ii++] = centerIdx;
      indices[ii++] = firstRing + nextCol;
      indices[ii++] = firstRing + col;
    }
  }

  // Top cap
  if (profile.last.radius > 0.001) {
    final centerIdx = addVertex(0, 0, profile.last.height, 0, 0, 1);
    final lastRing = ringStart[profile.length - 1];
    for (var col = 0; col < radialSegments; col++) {
      final nextCol = (col + 1) % radialSegments;
      // CCW when viewed from above (looking in -Z direction)
      indices[ii++] = centerIdx;
      indices[ii++] = lastRing + col;
      indices[ii++] = lastRing + nextCol;
    }
  }

  return ToolMesh(positions: positions, normals: normals, indices: indices);
}
