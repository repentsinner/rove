import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart' show SceneColor;
import 'package:tech_vis_thermion/tech_vis_thermion.dart';

import 'filament_space.dart';

/// Each of [lines]' data, read in place from the line's key: its
/// [LineCategory] as the batch key, and for a toolpath category its
/// progress and resolved color.
///
/// A toolpath batch draws per-vertex colors once any line carries a
/// resolved color, or the batch carries a violation.
///
/// One instance answers for every line, so a whole toolpath packs with no
/// allocation per line (§spec:frame-budget).
final class SceneLineData implements LineDataSource {
  SceneLineData(this.lines)
    : _hasResolved = lines.any(
        (line) => switch (line.key) {
          ToolpathSegmentKey(color: _?) => true,
          _ => false,
        },
      );

  /// The lines this answers for, by index.
  final List<LinePrimitive> lines;

  /// Whether any line carries a resolved color.
  final bool _hasResolved;

  @override
  Object batchKeyOf(int i) => lineCategoryOf(lines[i].key);

  @override
  SceneColor? colorOf(int i) => switch (lines[i].key) {
    ToolpathSegmentKey(:final category, :final color)
        when category.isToolpath =>
      color,
    _ => null,
  };

  @override
  bool hasProgress(int i) => lineCategoryOf(lines[i].key).isToolpath;

  @override
  double progressStartOf(int i) => switch (lines[i].key) {
    ToolpathSegmentKey(:final progressStart) => progressStart,
    _ => 0,
  };

  @override
  double progressEndOf(int i) => switch (lines[i].key) {
    ToolpathSegmentKey(:final progressEnd) => progressEnd,
    _ => 0,
  };

  @override
  bool vertexColorsOf(int i) {
    final key = lines[i].key;
    if (!lineCategoryOf(key).isToolpath) return false;

    return _hasResolved || (key is ToolpathSegmentKey && key.isViolation);
  }

  /// Returns whether [batchKey], a [LineCategory], is a ground grid line.
  @override
  bool fadesWithGround(Object batchKey) =>
      lineCategoryOf(batchKey).isGroundGridLine;
}

/// Packs [lines] into screen-space line batches, one per line category and
/// opacity, in Filament coordinates. The geometry worker packs a program's
/// lines with it off the UI isolate (§spec:off-isolate-geometry).
List<PackedLineBatch> packSceneLines(List<LinePrimitive> lines) =>
    packLineBatches(lines, SceneLineData(lines), space: cncFilamentSpace);
