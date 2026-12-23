import 'fluted_section.dart';
import 'holder_definition.dart';
import 'mesh_budget.dart';
import 'profile_builders.dart';
import 'profile_path.dart';
import 'profile_point.dart';
import 'revolution.dart' as rev;
import 'spinning_tool.dart';
import 'swept_section.dart';
import 'tool_definition.dart';
import 'tool_mesh.dart';

/// Generates triangle mesh geometry from parametric tool definitions.
class ToolMeshGenerator {
  /// Generate a triangle mesh for the cutting tool.
  ///
  /// A tool with flutes carries `fluteCount` helical teeth (see
  /// [FluteSweep]), with at least 16 columns per flute whatever
  /// [radialSegments] asks; a tool without flutes is the plain revolution.
  ///
  /// Throws [ArgumentError] when the resolution needs more vertices than
  /// the 16-bit index buffer can address.
  ToolMesh generateTool(
    ToolDefinition tool, {
    int radialSegments = 32,
    int arcSegments = 8,
  }) {
    final profile = buildToolProfile(tool, arcSegments: arcSegments);
    final flutes = FluteSweep.of(tool, radialSegments);
    if (flutes == null) return rev.revolve(profile, radialSegments);
    return sweep(
      profile,
      radialSegments: flutes.columns,
      section: flutes.section,
      twistPerMm: flutes.twistPerMm,
      twistTop: flutes.twistTop,
    );
  }

  /// Generate a triangle mesh for the tool holder.
  ///
  /// Returns null if [holder] is null. The holder base, its lowest point,
  /// sits at Z = [baseHeight]; for a holder placed by stickout, that is the
  /// tool's stickout above its tip.
  ToolMesh? generateHolder(
    HolderDefinition? holder, {
    required double baseHeight,
    int radialSegments = 32,
  }) {
    if (holder == null) return null;

    final profile = _buildHolderProfile(holder, baseHeight);
    if (profile.length < 2) return null;

    return rev.revolve(profile, radialSegments);
  }

  /// Estimate vertex and triangle counts without generating geometry.
  MeshBudget estimateToolBudget(
    ToolDefinition tool, {
    int radialSegments = 32,
    int arcSegments = 8,
  }) {
    final profile = buildToolProfile(tool, arcSegments: arcSegments);
    final flutes = FluteSweep.of(tool, radialSegments);
    if (flutes == null) return rev.computeBudget(profile, radialSegments);
    return computeSweptBudget(
      profile,
      radialSegments: flutes.columns,
      section: flutes.section,
      twistPerMm: flutes.twistPerMm,
      twistTop: flutes.twistTop,
    );
  }

  /// The material of a fluted [tool], for a renderer to ray-cast as the
  /// tool looks spinning (§spec:spinning-tool), or null for a tool without
  /// flutes. [radialSegments] sets the bound's and the body's revolution.
  SpinningToolMesh? generateSpinningTool(
    ToolDefinition tool, {
    int radialSegments = 32,
    int arcSegments = 8,
  }) {
    final flutes = FluteSweep.of(tool, radialSegments);
    if (flutes == null) return null;
    return buildSpinningTool(
      buildToolProfile(tool, arcSegments: arcSegments),
      flutes,
      radialSegments,
    );
  }

  /// Generate a triangle mesh for the spindle nose.
  ///
  /// A stubby cylinder with [outerDiameter] and [height], centered on
  /// the tool axis. Z ranges from 0 (bottom) to [height] (top).
  ToolMesh generateSpindleNose({
    required double outerDiameter,
    required double height,
    int radialSegments = 32,
  }) {
    final r = outerDiameter / 2;
    final path = ProfilePath(0, 0)
      ..lineTo(r, 0)
      ..lineTo(r, height)
      ..lineTo(0, height);
    return rev.revolve(path.points, radialSegments);
  }

  /// Build the holder's 2D profile from stacked segments.
  ///
  /// Each segment is a conical wall from its lower to its upper diameter;
  /// a change of diameter between segments is a horizontal step. The
  /// first segment's bottom sits at Z = [baseZ]. A front bore starts the
  /// profile at its floor, then runs down its wall to the base.
  List<ProfilePoint> _buildHolderProfile(
    HolderDefinition holder,
    double baseZ,
  ) {
    final bore = holder.bore;
    final ProfilePath path;
    if (bore == null) {
      path = ProfilePath(0, baseZ);
    } else {
      path = ProfilePath(0, baseZ + bore.depth)
        ..lineTo(bore.diameter / 2, baseZ + bore.depth)
        ..lineTo(bore.diameter / 2, baseZ);
    }
    var z = baseZ;
    for (final seg in holder.segments) {
      path.lineTo(seg.lowerDiameter / 2, z);
      z += seg.height;
      path.lineTo(seg.upperDiameter / 2, z);
    }
    path.lineTo(0, z);
    return path.points;
  }
}
