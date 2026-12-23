import 'dart:async';

import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:logging/logging.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'toolpath_progress.dart';

final _log = Logger('SceneRendererPush');

/// Owns the rendering backend handle and the per-category replay cache.
///
/// The scene is composed before any backend exists: the visualizer
/// creates its backend late, and may recreate it. Every category pushed
/// here is cached, and [replay] brings a newly attached backend up to the
/// current scene. Until a backend attaches, pushes are cached and
/// forwarded calls are dropped.
class SceneRendererPush {
  /// The categories a replay restores, in push order.
  static const List<String> _replayOrder = [
    'static',
    CncSceneDescription.gcodeCategoryName,
    CncSceneDescription.gcodeMachineCategoryName,
    CncSceneDescription.gcodeSpanCategoryName,
    CncSceneDescription.jobEnvelopeCategoryName,
    CncSceneDescription.homeReturnCategoryName,
    'machine',
    'routes',
    CncSceneDescription.workOriginCategoryName,
    'background',
    CncSceneDescription.toolCategoryName,
  ];

  CncSceneRendererBackend? _backend;

  final Map<String, SceneCategory?> _categories = {};

  final Map<String, vm.Matrix4> _transforms = {};

  /// The newest text of each callout, by callout id.
  final Map<String, String> _calloutTexts = {};

  /// The endpoints and opacity last set on each category's movable
  /// segments since the category was pushed, by category name.
  final Map<String, List<(vm.Vector3, vm.Vector3)>> _endpoints = {};
  final Map<String, double> _opacities = {};

  CncSceneTheme? _theme;

  /// Start pushing to [backend]. Pushes nothing by itself: the caller
  /// sends whatever has to precede the categories, then calls [replay].
  void attach(CncSceneRendererBackend backend) => _backend = backend;

  /// Push the cached theme, then the category transforms, every cached
  /// category with the newest endpoints and opacity of its movable
  /// segments, the newest callout texts and the toolpath progress, to the
  /// attached backend. The theme goes first because the backend styles each
  /// category with it.
  void replay() {
    final backend = _backend;
    if (backend == null) return;
    final theme = _theme;
    if (theme != null) backend.setStyleResolver(theme);
    for (final MapEntry(key: name, value: transform) in _transforms.entries) {
      backend.setCategoryTransform(name, transform);
    }
    // The frame-signature categories have names of the program's making,
    // so they follow the named ones.
    for (final name in [..._replayOrder, ..._signatureNames, ..._streakNames]) {
      final category = _categories[name];
      if (category != null) {
        _logFailure('update', name, backend.updateCategory(name, category));
        final endpoints = _endpoints[name];
        if (endpoints != null) backend.updateLineEndpoints(name, endpoints);
        final opacity = _opacities[name];
        if (opacity != null) backend.setCategoryOpacity(name, opacity);
      }
    }
    for (final MapEntry(key: id, value: text) in _calloutTexts.entries) {
      backend.updateCalloutText(id, text);
    }
    _pushProgress(backend);
  }

  /// The execution progress last set, or null when none has been.
  ToolpathProgress? _progress;

  /// Cache [progress] and give it to every category that draws a toolpath.
  ///
  /// Progress equal to the cached progress changes nothing, so it is
  /// skipped: the scene sets it every frame. A toolpath category pushed
  /// later takes the cached progress.
  void setToolpathProgress(ToolpathProgress progress) {
    if (_progress == progress) return;
    _progress = progress;
    final backend = _backend;
    if (backend != null) _pushProgress(backend);
  }

  /// Give [backend] the cached progress for every cached toolpath category.
  void _pushProgress(CncSceneRendererBackend backend) {
    for (final MapEntry(key: name, value: category) in _categories.entries) {
      if (_drawsToolpath(category)) _pushProgressOf(name, backend);
    }
  }

  /// Give [backend] the cached progress, if any, for the category [name].
  void _pushProgressOf(String name, CncSceneRendererBackend backend) {
    final progress = _progress;
    if (progress == null) return;
    backend.setCategoryProgress(
      name,
      progress.cursor,
      windowEnd: progress.windowEnd,
      windowGlow: _theme?.colorOf(LineCategory.lookaheadGlow),
    );
  }

  static bool _drawsToolpath(SceneCategory? category) =>
      category?.toolpath != null;

  /// Cache [text] as the newest text of the callout [calloutId] and have
  /// the backend redraw the callout's label in place.
  ///
  /// Text equal to the cached text changes nothing, so it is skipped: the
  /// machine position arrives at the status report rate even while the
  /// machine stands still.
  void updateCalloutText(String calloutId, String text) {
    if (_calloutTexts[calloutId] == text) return;
    _calloutTexts[calloutId] = text;
    _backend?.updateCalloutText(calloutId, text);
  }

  /// Cache [category] under [name] and push it to the backend. A null
  /// category removes the named category from the scene.
  void applyCategory(String name, SceneCategory? category) {
    _categories[name] = category;
    // The category carries the endpoints and opacity it was composed with.
    _endpoints.remove(name);
    _opacities.remove(name);
    final backend = _backend;
    if (backend != null) {
      _logFailure('update', name, backend.updateCategory(name, category));
      if (_drawsToolpath(category)) _pushProgressOf(name, backend);
    }
  }

  /// Cache [category] under [name] and have the backend rewrite the colors
  /// of the existing geometry. [category] differs from the cached one only
  /// in per-vertex line color.
  void recolorCategory(String name, SceneCategory category) {
    _categories[name] = category;
    final recolor = _backend?.recolorCategory(name, category);
    if (recolor != null) _logFailure('recolor', name, recolor);
  }

  /// Cache [transform] as the place of the category [name] in machine space
  /// and have the backend move the category there, without rebuilding it.
  ///
  /// A transform equal to the cached one changes nothing, so it is skipped:
  /// the machine position arrives at the status report rate even while the
  /// machine stands still.
  void setCategoryTransform(String name, vm.Matrix4 transform) {
    if (_transforms[name] == transform) return;
    _transforms[name] = transform.clone();
    _backend?.setCategoryTransform(name, transform);
  }

  /// Cache [theme] and give it to the backend as its style resolver, which
  /// colors every category the backend builds from now on.
  ///
  /// The cached progress goes again, so the lookahead window glows in the
  /// new theme's colour.
  void setVisualizerTheme(CncSceneTheme theme) {
    _theme = theme;
    final backend = _backend;
    if (backend == null) return;
    backend.setStyleResolver(theme);
    _pushProgress(backend);
  }

  /// Log a failure of the backend's [action] on the category [name]. The
  /// push is fire-and-forget, so nothing else observes [update].
  void _logFailure(String action, String name, Future<void> update) =>
      unawaited(
        update.catchError(
          (Object error) =>
              _log.warning('category $action failed (category $name): $error'),
        ),
      );

  Iterable<String> get _signatureNames => _categories.keys.where(
    (name) => name.startsWith(CncSceneDescription.signatureCategoryPrefix),
  );

  Iterable<String> get _streakNames => _categories.keys.where(
    (name) => name.startsWith(CncSceneDescription.spindleStreakCategoryPrefix),
  );

  /// The theme last set, or null.
  CncSceneTheme? get visualizerTheme => _theme;

  /// The category last applied under [name], or null.
  SceneCategory? category(String name) => _categories[name];

  /// Snapshot of the current scene, assembled from the cached categories.
  ///
  /// Useful for integration tests and debugging. Not part of the rendering
  /// pipeline: the backend receives categories through [applyCategory]
  /// and [replay].
  CncSceneDescription get sceneDescription => CncSceneDescription(
    staticCategory: _categories['static'],
    gcodeCategory: _categories[CncSceneDescription.gcodeCategoryName],
    gcodeMachineCategory:
        _categories[CncSceneDescription.gcodeMachineCategoryName],
    gcodeSignatureCategories: {
      for (final name in _signatureNames) name: ?_categories[name],
    },
    gcodeSpanCategory: _categories[CncSceneDescription.gcodeSpanCategoryName],
    jobEnvelopeCategory:
        _categories[CncSceneDescription.jobEnvelopeCategoryName],
    homeReturnCategory: _categories[CncSceneDescription.homeReturnCategoryName],
    machineCategory: _categories['machine'],
    routesCategory: _categories['routes'],
    workOriginCategory: _categories[CncSceneDescription.workOriginCategoryName],
    backgroundCategory: _categories['background'],
    toolCategory: _categories[CncSceneDescription.toolCategoryName],
    spindleStreakCategories: {
      for (final name in _streakNames) name: ?_categories[name],
    },
  );

  /// Moves the line segments of the named category to [endpoints], without
  /// rebuilding them, and caches them for a backend attached later.
  void updateLineEndpoints(
    String name,
    List<(vm.Vector3, vm.Vector3)> endpoints,
  ) {
    _endpoints[name] = endpoints;
    _backend?.updateLineEndpoints(name, endpoints);
  }

  /// Draws the lines of the named category at [opacity], without
  /// rebuilding them, and caches it for a backend attached later.
  void setCategoryOpacity(String name, double opacity) {
    _opacities[name] = opacity;
    _backend?.setCategoryOpacity(name, opacity);
  }
}
