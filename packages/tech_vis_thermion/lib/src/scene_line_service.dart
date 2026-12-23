import 'package:logging/logging.dart';
import 'package:tech_lines/tech_lines.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart' show SceneColor;
import 'package:thermion_dart/thermion_dart.dart';

import 'primitive_drawing.dart' show linearRgbOf;

final _log = Logger('SceneLineService');

/// Creates the line renderer for a viewer, loading its materials through
/// an asset loader.
typedef LineRendererFactory =
    Future<ScreenLineRenderer> Function(
      ThermionViewer viewer,
      AssetLoader loadAsset,
    );

/// Progress value the line renderer reads as no cursor or no window.
const progressOff = -1.0;

/// Length in target pixels over which a progress window's glow falls to
/// about a third of its strength past the line's edge. The glow keeps its
/// size on screen at any distance, so on fine work seen from afar a wider
/// glow merges neighbouring lines into one haze.
const windowGlowPixels = 2.0;

/// Share of the glow's half length over which it fades toward the window
/// end: 0.2 of the half length is the last tenth of the window.
const windowGlowLeadFade = 0.2;

/// Opacity of the lines behind a progress cursor. Fading them, rather
/// than darkening them, sets them back over a light background as over a
/// dark one, because they blend toward whatever lies behind.
const traveledFade = 0.3;

/// Colour of a progress window's glow where the caller gives none.
const windowGlowColor = LinearRgba(1, 1, 1);

/// Returns the pulse that glows across the window from [cursor] to
/// [windowEnd], or null when either is [progressOff] or the window is
/// empty.
///
/// The glow holds full strength from the cursor and fades over the last
/// stretch of the window ([windowGlowLeadFade]), so it leads into the
/// tool and trails off where the window ends. The pulse keeps the line's
/// colour and width and adds a glow in [color] alone.
LinePulse? windowPulseOf(
  double cursor,
  double windowEnd, {
  LinearRgba color = windowGlowColor,
}) {
  if (cursor == progressOff || windowEnd == progressOff) return null;
  if (windowEnd <= cursor) return null;

  return LinePulse(
    center: (cursor + windowEnd) / 2,
    halfLength: (windowEnd - cursor) / 2,
    color: color,
    colorMix: 0,
    glowPixels: windowGlowPixels,
    fadeBehind: 0,
    fadeAhead: windowGlowLeadFade,
  );
}

/// Converts a scene [color], which is sRGB, to the linear RGBA the line
/// renderer takes.
LinearRgba linearRgbaOf(SceneColor color) {
  final (r, g, b) = linearRgbOf(color);

  return LinearRgba(r, g, b, color.a);
}

/// Asset keys of a line style's compiled body and edge materials, which
/// `tech_lines` loads as a consumer style.
typedef LineStyleAssets = ({String body, String edge});

/// The scene's screen-space lines, drawn through `tech_lines` and
/// tracked by scene category.
///
/// Rebuilding a category destroys only its batches. A category's progress
/// goes to its batches that carry per-vertex progress, and a category
/// without such batches ignores it.
class SceneLineService {
  /// A service that loads the ground grid's style from
  /// [groundGridStyleAssets], when given, after the line materials.
  SceneLineService({
    LineRendererFactory? createRenderer,
    this.groundGridStyleAssets,
  }) : _createRenderer = createRenderer ?? _create;

  /// Asset keys of the ground grid's consumer style, which fades a grid
  /// per pixel by `GroundFadeParameters`, or null for lines without it.
  final LineStyleAssets? groundGridStyleAssets;

  final LineRendererFactory _createRenderer;
  ScreenLineRenderer? _renderer;
  ConsumerStyle? _groundGridStyle;

  /// The style that fades a ground grid per pixel, or null when it has not
  /// loaded.
  ConsumerStyle? get groundGridStyle => _groundGridStyle;

  final Map<String, List<LineBatch>> _byCategory = {};
  final Set<LineBatch> _carryingProgress = {};
  final Map<ThermionAsset<dynamic>, LineBatch> _byAsset = {};

  /// The progress each category's batches that carry progress draw.
  final Map<String, ({double cursor, double windowEnd, LinearRgba glow})>
  _progress = {};
  double? _pixelScale;

  bool get isInitialized => _renderer != null;

  static Future<ScreenLineRenderer> _create(
    ThermionViewer viewer,
    AssetLoader loadAsset,
  ) => ScreenLineRenderer.create(viewer: viewer, loadAsset: loadAsset);

  /// Loads the line materials for [viewer] through [loadAsset], then the
  /// ground grid style when it has assets. A second call does nothing.
  ///
  /// Lines draw without the style when it fails to load.
  Future<void> initialize(ThermionViewer viewer, AssetLoader loadAsset) async {
    if (_renderer != null) return;
    final ScreenLineRenderer renderer;
    try {
      renderer = await _createRenderer(viewer, loadAsset);
      _renderer = renderer;
      final scale = _pixelScale;
      if (scale != null) await renderer.setPixelScale(scale);
    } on Exception catch (e, stackTrace) {
      _log.severe('line materials failed to load', e, stackTrace);
      return;
    }
    final style = groundGridStyleAssets;
    if (style == null) return;
    try {
      _groundGridStyle = await renderer.loadStyle(
        bodyAsset: style.body,
        edgeAsset: style.edge,
      );
    } on Exception catch (e, stackTrace) {
      _log.severe('ground grid style failed to load', e, stackTrace);
    }
  }

  /// Uploads [lines] for [category] drawn in [style], and in
  /// [consumerStyle] when one is given, or returns null when the materials
  /// are not loaded. A batch that [carriesProgress] takes its category's
  /// progress.
  Future<LineBatch?> createBatch(
    PackedLines lines,
    LineStyle style, {
    required String category,
    bool carriesProgress = false,
    ConsumerStyle? consumerStyle,
  }) async {
    final renderer = _renderer;
    if (renderer == null) return null;
    final batch = await renderer.createPackedBatch(
      lines,
      style,
      consumerStyle: consumerStyle,
    );
    _byCategory.putIfAbsent(category, () => []).add(batch);
    for (final asset in batch.assets) {
      _byAsset[asset] = batch;
    }
    if (carriesProgress) {
      _carryingProgress.add(batch);
      final progress = _progress[category];
      if (progress != null &&
          (progress.cursor != progressOff ||
              progress.windowEnd != progressOff)) {
        await batch.setProgress(progress.cursor, windowEnd: progress.windowEnd);
        await batch.setPulse(
          windowPulseOf(
            progress.cursor,
            progress.windowEnd,
            color: progress.glow,
          ),
        );
      }
    }

    return batch;
  }

  /// Sets target pixels per logical pixel for every batch.
  Future<void> setPixelScale(double pixelScale) async {
    if (pixelScale == _pixelScale) return;
    _pixelScale = pixelScale;
    await _renderer?.setPixelScale(pixelScale);
  }

  /// Dims the progress-carrying segments of [category] behind [cursor] and
  /// brightens those up to [windowEnd], which glow in [glowColor]
  /// ([windowPulseOf]). [progressOff] turns either off.
  ///
  /// The progress holds for the category's later batches, so a rebuilt
  /// category keeps it.
  Future<void> setProgress(
    String category,
    double cursor, {
    double windowEnd = progressOff,
    LinearRgba glowColor = windowGlowColor,
  }) async {
    final progress = (cursor: cursor, windowEnd: windowEnd, glow: glowColor);
    if (_progress[category] == progress) return;
    _progress[category] = progress;
    for (final batch in List.of(_byCategory[category] ?? const <LineBatch>[])) {
      if (!_carryingProgress.contains(batch)) continue;
      await batch.setProgress(cursor, windowEnd: windowEnd);
      await batch.setPulse(windowPulseOf(cursor, windowEnd, color: glowColor));
    }
  }

  /// Sets every batch of [category] to [base] with its RGB scaled by
  /// [dimFactor].
  Future<void> dimCategory(
    String category,
    SceneColor base,
    double dimFactor,
  ) async {
    final c = linearRgbaOf(base);
    final dimmed = LinearRgba(
      c.r * dimFactor,
      c.g * dimFactor,
      c.b * dimFactor,
      c.a,
    );
    for (final batch in List.of(_byCategory[category] ?? const <LineBatch>[])) {
      await batch.setColor(dimmed);
    }
  }

  /// The batch that drew [asset], or null when no line batch did.
  LineBatch? batchOf(ThermionAsset<dynamic> asset) => _byAsset[asset];

  /// Destroys [batch] and forgets it.
  Future<void> destroyBatch(LineBatch batch) async {
    _forget(batch);
    for (final list in _byCategory.values) {
      list.remove(batch);
    }
    await batch.destroy();
  }

  /// Destroys every batch of [category].
  Future<void> destroyCategory(String category) async {
    final batches = _byCategory.remove(category) ?? const [];
    for (final batch in batches) {
      _forget(batch);
    }
    for (final batch in batches) {
      await batch.destroy();
    }
  }

  void _forget(LineBatch batch) {
    _carryingProgress.remove(batch);
    _byAsset.removeWhere((_, b) => identical(b, batch));
  }

  /// Destroys every batch, the line materials and the ground grid style.
  Future<void> dispose() async {
    final renderer = _renderer;
    _renderer = null;
    _groundGridStyle = null;
    _byCategory.clear();
    _carryingProgress.clear();
    _byAsset.clear();
    _progress.clear();
    await renderer?.dispose();
  }
}
