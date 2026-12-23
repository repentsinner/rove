/// Predicted vertex and triangle counts for a tool mesh.
///
/// Use [ToolMeshGenerator.estimateToolBudget] to compute this without
/// paying the full generation cost.
class MeshBudget {
  final int vertexCount;
  final int triangleCount;

  const MeshBudget({required this.vertexCount, required this.triangleCount});
}
