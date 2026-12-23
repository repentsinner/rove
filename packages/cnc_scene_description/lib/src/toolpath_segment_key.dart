import 'package:tech_vis_renderer/tech_vis_renderer.dart';

import 'semantic_types.dart';

/// Key of a toolpath [LinePrimitive]: the move's category and the
/// per-vertex data the line shader reads.
///
/// The renderer resolves the batch color from [category] through the theme
/// and mixes in [color] per vertex when the composition layer resolved one.
class ToolpathSegmentKey {
  const ToolpathSegmentKey({
    required this.category,
    required this.progressEnd,
    double? progressStart,
    this.color,
    this.isViolation = false,
  }) : progressStart = progressStart ?? progressEnd;

  /// Move category, which picks the batch and its theme color.
  final LineCategory category;

  /// Normalized command-index progress at the segment start, in [0, 1].
  final double progressStart;

  /// Normalized command-index progress at the segment end, in [0, 1].
  final double progressEnd;

  /// Per-vertex color the composition layer resolved (violation tint,
  /// through-cut, feedrate ramp, spindle opacity), or null for the batch
  /// color.
  final SceneColor? color;

  /// Whether the segment's command violates the work envelope
  /// (§spec:work-envelope-protection).
  final bool isViolation;
}

/// Returns the category a line's key resolves its color from: a toolpath
/// line's move category, a [LineCategory] key itself, or
/// [LineCategory.generic].
LineCategory lineCategoryOf(Object? key) => switch (key) {
  ToolpathSegmentKey(:final category) => category,
  LineCategory() => key,
  _ => LineCategory.generic,
};
