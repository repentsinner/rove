import 'dart:typed_data';

import 'package:tech_lines/tech_lines.dart';
import 'package:tech_vis/tech_vis.dart' show LinePrimitive;
import 'package:tech_vis_renderer/tech_vis_renderer.dart' show SceneColor;

import 'filament_space.dart';
import 'primitive_drawing.dart' show linearRgbOf;

/// Squared segment length in Filament units below which a segment is
/// skipped as degenerate.
const _degenerateSegmentThreshold = 1e-6;

/// What each line packs with, beside its primitive, read by the line's
/// index: the batch it joins, its per-vertex color and its progress.
///
/// The packer reads through these accessors, so a caller answers from the
/// lines it already holds and allocates nothing per line.
abstract interface class LineDataSource {
  /// Returns the batch line [i] joins. Lines with equal keys and opacities
  /// pack into one batch, and the caller resolves the batch's color from
  /// the key.
  Object batchKeyOf(int i);

  /// Returns line [i]'s sRGB color, which its vertices draw when its batch
  /// draws per-vertex colors. Null draws white, so the batch color shows.
  SceneColor? colorOf(int i);

  /// Returns whether line [i] carries progress. A line without progress
  /// packs progress 0, and the packer reads [progressStartOf] and
  /// [progressEndOf] only for a line with progress.
  bool hasProgress(int i);

  /// Returns line [i]'s progress at its start, which a category's progress
  /// cursor and window read.
  double progressStartOf(int i);

  /// Returns line [i]'s progress at its end.
  double progressEndOf(int i);

  /// Returns whether line [i] asks its batch to draw per-vertex colors over
  /// the batch color.
  ///
  /// The opt-in is batch-wide: a batch draws per-vertex colors once any of
  /// its lines asks, and then every line in it draws [colorOf].
  bool vertexColorsOf(int i);

  /// Returns whether the batch of [batchKey] fades with the ground, so a
  /// converter drawing it under a ground fade draws it in the ground grid
  /// style.
  bool fadesWithGround(Object batchKey);
}

/// The lines of one batch key at one opacity, packed into the buffers the
/// line renderer uploads.
final class PackedLineBatch {
  const PackedLineBatch({
    required this.key,
    required this.opacity,
    required this.carriesProgress,
    required this.lines,
    this.fadesWithGround = false,
  });

  /// The [LineDataSource.batchKeyOf] every line in the batch shares; the caller
  /// resolves the batch's color from it.
  final Object key;

  /// The opacity every line in the batch shares.
  final double opacity;

  /// Whether any line in the batch carries progress, so the batch takes
  /// its category's progress.
  final bool carriesProgress;

  /// Whether the batch fades with the ground, as
  /// [LineDataSource.fadesWithGround] answers for its key.
  final bool fadesWithGround;

  final PackedLines lines;

  int get vertexCount => lines.vertexCount;

  /// Whether the batch draws its lines' colors over the batch color.
  bool get hasVertexColors => lines.hasVertexColors;

  /// The batch's per-vertex colors, which a recolor writes in place.
  LineBatchColors get colorsOnly => LineBatchColors(
    hasVertexColors: lines.hasVertexColors,
    colors: lines.colors,
  );
}

/// The per-vertex colors of one line batch, without its geometry.
///
/// A recolor rewrites only the color buffer of a batch already built, so
/// it needs only these and the layout facts that tell whether they still
/// fit that batch.
final class LineBatchColors {
  const LineBatchColors({required this.hasVertexColors, required this.colors});

  /// Whether the batch draws these colors over the batch color.
  final bool hasVertexColors;

  /// Linear RGBA per vertex, as [PackedLines.colors].
  final Float32List colors;

  int get vertexCount => colors.length ~/ floatsPerColor;
}

/// Packs lines into line batches. A packer that runs on another isolate
/// is a top-level or static function, so it can be sent there.
typedef LineBatchPacker = List<PackedLineBatch> Function(List<LinePrimitive>);

/// Packs [lines] into screen-space line batches in Filament coordinates
/// through [space], one per batch key and opacity of [data], which answers
/// for each line by the line's index.
///
/// Segments with coincident endpoints are skipped. The order of batches
/// and of segments within them is deterministic, so packing a recolored
/// copy of the same lines yields the same layout.
List<PackedLineBatch> packLineBatches(
  List<LinePrimitive> lines,
  LineDataSource data, {
  required FilamentSpace space,
}) {
  final byBatch = <(Object, double), _Bucket>{};
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if ((line.end - line.start).length2 < _degenerateSegmentThreshold) {
      continue;
    }
    final key = data.batchKeyOf(i);
    final bucket = byBatch.putIfAbsent(
      (key, line.opacity),
      () => _Bucket(fadesWithGround: data.fadesWithGround(key)),
    )..indices.add(i);
    if (!bucket.carriesProgress && data.hasProgress(i)) {
      bucket.carriesProgress = true;
    }
    if (!bucket.vertexColors && data.vertexColorsOf(i)) {
      bucket.vertexColors = true;
    }
  }

  return [
    for (final MapEntry(key: (key, opacity), value: bucket) in byBatch.entries)
      PackedLineBatch(
        key: key,
        opacity: opacity,
        carriesProgress: bucket.carriesProgress,
        fadesWithGround: bucket.fadesWithGround,
        lines: packLineSegments(
          _segmentsOf(
            lines,
            data,
            bucket.indices,
            space,
            withColors: bucket.vertexColors,
          ),
          widthPixels: 1,
        ),
      ),
  ];
}

/// The indices of one batch's lines, and what the bucketing pass learned
/// of them on the way.
final class _Bucket {
  _Bucket({required this.fadesWithGround});

  final indices = <int>[];

  /// Whether the batch fades with the ground.
  final bool fadesWithGround;

  /// Whether any line carries progress.
  var carriesProgress = false;

  /// Whether any line asks for per-vertex colors.
  var vertexColors = false;
}

/// The segments of [lines] at [indices] in Filament coordinates, with their
/// widths and progress, and with their colors when [withColors].
LineSegments _segmentsOf(
  List<LinePrimitive> lines,
  LineDataSource data,
  List<int> indices,
  FilamentSpace space, {
  required bool withColors,
}) {
  final count = indices.length;
  final endpoints = Float32List(count * floatsPerEndpointPair);
  final progress = Float32List(count * floatsPerProgress);
  final widths = Float32List(count);
  final colors = withColors ? Float32List(count * floatsPerColor) : null;

  // Consecutive segments mostly share a color, so the last conversion is
  // reused rather than paying three pow calls per segment.
  SceneColor? converted;
  var r = 1.0, g = 1.0, b = 1.0, a = 1.0;
  for (var i = 0; i < count; i++) {
    final index = indices[i];
    final line = lines[index];
    final (sx, sy, sz) = space.components(line.start);
    final (ex, ey, ez) = space.components(line.end);
    endpoints
      ..[i * 6] = sx
      ..[i * 6 + 1] = sy
      ..[i * 6 + 2] = sz
      ..[i * 6 + 3] = ex
      ..[i * 6 + 4] = ey
      ..[i * 6 + 5] = ez;
    widths[i] = line.widthPixels;

    final hasProgress = data.hasProgress(index);
    progress
      ..[i * 2] = hasProgress ? data.progressStartOf(index) : 0.0
      ..[i * 2 + 1] = hasProgress ? data.progressEndOf(index) : 0.0;

    if (colors == null) continue;
    // Line colors are sRGB, like theme colors, and the renderer takes
    // linear RGB.
    final color = data.colorOf(index);
    if (color == null) {
      converted = null;
      r = g = b = a = 1.0;
    } else if (color != converted) {
      converted = color;
      (r, g, b) = linearRgbOf(color);
      a = color.a;
    }
    colors
      ..[i * 4] = r
      ..[i * 4 + 1] = g
      ..[i * 4 + 2] = b
      ..[i * 4 + 3] = a;
  }

  return LineSegments(
    endpoints: endpoints,
    colors: colors,
    progress: progress,
    widthsPixels: widths,
  );
}
