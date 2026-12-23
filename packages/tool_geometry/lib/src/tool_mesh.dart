import 'dart:typed_data';

/// Indexed triangle mesh output from the tool geometry generator.
///
/// All positions are in millimeters. Normals are unit vectors.
/// Indices use CCW winding order (front face).
class ToolMesh {
  /// Interleaved XYZ vertex positions in mm.
  final Float32List positions;

  /// Interleaved XYZ vertex normals (unit vectors).
  final Float32List normals;

  /// Triangle index buffer, CCW winding.
  final Uint16List indices;

  const ToolMesh({
    required this.positions,
    required this.normals,
    required this.indices,
  });

  /// Number of vertices in the mesh.
  int get vertexCount => positions.length ~/ 3;

  /// Number of triangles in the mesh.
  int get triangleCount => indices.length ~/ 3;
}
