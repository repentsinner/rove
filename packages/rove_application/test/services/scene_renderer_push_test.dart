import 'dart:async';

import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:logging/logging.dart';
import 'package:rove_application/src/services/scene_renderer_push.dart';
import 'package:rove_application/src/services/toolpath_progress.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// Records the calls the push service makes on the backend.
class _RecordingBackend implements CncSceneRendererBackend {
  final List<String> calls = [];

  /// The resolver last set.
  SceneStyleResolver? resolver;

  @override
  Future<void> updateCategory(String name, SceneCategory? category) async =>
      calls.add('category:$name:${category == null ? 'null' : 'set'}');

  @override
  void updateLineEndpoints(
    String name,
    List<(vm.Vector3, vm.Vector3)> endpoints,
  ) => calls.add('endpoints:$name:${endpoints.length}');

  @override
  void setCategoryOpacity(String name, double opacity) =>
      calls.add('opacity:$name:$opacity');

  @override
  void setCategoryTransform(String name, vm.Matrix4 transform) =>
      calls.add('transform:$name:${transform.getTranslation().x}');

  @override
  Future<void> recolorCategory(String name, SceneCategory category) async =>
      calls.add('recolor:$name');

  @override
  void setStyleResolver(SceneStyleResolver resolver) {
    this.resolver = resolver;
    calls.add('theme');
  }

  @override
  void updateCalloutText(String calloutId, String text) =>
      calls.add('text:$calloutId:$text');

  /// The window glow colour of each progress call, in order.
  final List<SceneColor?> glows = [];

  @override
  void setCategoryProgress(
    String name,
    double? cursor, {
    double? windowEnd,
    SceneColor? windowGlow,
  }) {
    calls.add('progress:$name:$cursor:$windowEnd');
    glows.add(windowGlow);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A theme the push service passes along, resolving the lookahead glow
/// to [glow].
class _Theme implements CncSceneTheme {
  _Theme([this.glow = const SceneColor(1, 1, 1, 1)]);

  final SceneColor glow;

  @override
  SceneColor colorOf(Object? key) => key == LineCategory.lookaheadGlow
      ? glow
      : throw UnimplementedError('$key');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

SceneCategory _category(String name) =>
    SceneCategory(name: name, elements: const <SceneElement>[]);

/// A category that draws a toolpath, as the G-code categories do.
SceneCategory _toolpathCategory(String name) => SceneCategory(
  name: name,
  elements: const <SceneElement>[
    ToolpathSource(
      program: ToolpathProgram(
        text: 'G1 X10 F300\n',
        startDistanceMode: .absolute,
        startUnits: .millimeters,
      ),
      style: ToolpathStyle(),
    ),
  ],
);

/// A point [x] along X.
vm.Vector3 _x(double x) => vm.Vector3(x, 0, 0);

/// @spec §spec:layered-design — the renderer-push service owns the backend
/// handle and the per-category replay cache, so the scene coordinator can
/// compose categories before any backend exists.
void main() {
  late SceneRendererPush push;
  late _RecordingBackend backend;

  setUp(() {
    push = SceneRendererPush();
    backend = _RecordingBackend();
  });

  test('before a backend attaches, categories are cached and nothing is '
      'pushed', () {
    push.applyCategory('static', _category('static'));

    expect(push.category('static'), isNotNull);
    expect(push.sceneDescription.staticCategory, isNotNull);
    expect(backend.calls, isEmpty);
  });

  test('replay pushes every cached category in a fixed order and skips '
      'empty ones', () {
    push
      ..applyCategory('routes', _category('routes'))
      ..applyCategory('static', _category('static'))
      ..applyCategory('machine', null)
      ..applyCategory('gcode', _category('gcode'))
      ..attach(backend)
      ..replay();

    expect(backend.calls, [
      'category:static:set',
      'category:gcode:set',
      'category:routes:set',
    ]);
  });

  test('attaching does not push by itself, so the caller can order what '
      'precedes the replay', () {
    push
      ..applyCategory('static', _category('static'))
      ..attach(backend);

    expect(backend.calls, isEmpty);
  });

  test('once attached, a category goes to the backend at once, including a '
      'removal', () {
    push
      ..attach(backend)
      ..applyCategory('machine', _category('machine'))
      ..applyCategory('machine', null);

    expect(backend.calls, ['category:machine:set', 'category:machine:null']);
    expect(push.category('machine'), isNull);
  });

  /// @spec §spec:renderer-interface — the toolpath meaning of progress
  /// stays above the interface
  group('toolpath progress', () {
    test('goes to every toolpath category, and to no other', () {
      push
        ..applyCategory('static', _category('static'))
        ..applyCategory('gcode', _toolpathCategory('gcode'))
        ..applyCategory('gcode_machine', _toolpathCategory('gcode_machine'))
        ..attach(backend)
        ..setToolpathProgress((cursor: 0.4, windowEnd: 0.6));

      expect(backend.calls, [
        'progress:gcode:0.4:0.6',
        'progress:gcode_machine:0.4:0.6',
      ]);
    });

    test('is skipped when unchanged, and turned off with null', () {
      push
        ..applyCategory('gcode', _toolpathCategory('gcode'))
        ..attach(backend)
        ..setToolpathProgress((cursor: 0.4, windowEnd: null))
        ..setToolpathProgress((cursor: 0.4, windowEnd: null))
        ..setToolpathProgress(noToolpathProgress);

      expect(backend.calls, [
        'progress:gcode:0.4:null',
        'progress:gcode:null:null',
      ]);
    });

    test('reaches a toolpath category pushed after it', () {
      push
        ..attach(backend)
        ..setToolpathProgress((cursor: 0.4, windowEnd: null))
        ..applyCategory('gcode', _toolpathCategory('gcode'));

      expect(backend.calls, ['category:gcode:set', 'progress:gcode:0.4:null']);
    });

    test("glows the window in the theme's lookahead glow colour", () {
      const dark = SceneColor(0.1, 0.1, 0.1, 1);
      push
        ..applyCategory('gcode', _toolpathCategory('gcode'))
        ..attach(backend)
        ..setVisualizerTheme(_Theme(dark))
        ..setToolpathProgress((cursor: 0.4, windowEnd: 0.6));

      expect(backend.glows.last, dark);
    });

    test('glows in the new colour when the theme changes', () {
      const light = SceneColor(0.9, 0.9, 0.9, 1);
      const dark = SceneColor(0.1, 0.1, 0.1, 1);
      push
        ..applyCategory('gcode', _toolpathCategory('gcode'))
        ..attach(backend)
        ..setVisualizerTheme(_Theme(light))
        ..setToolpathProgress((cursor: 0.4, windowEnd: 0.6))
        ..setVisualizerTheme(_Theme(dark));

      expect(backend.calls.last, 'progress:gcode:0.4:0.6');
      expect(backend.glows.last, dark);
    });

    test('is replayed after the categories', () {
      push
        ..applyCategory('gcode', _toolpathCategory('gcode'))
        ..setToolpathProgress((cursor: 0.4, windowEnd: null))
        ..attach(backend)
        ..replay();

      expect(backend.calls, ['category:gcode:set', 'progress:gcode:0.4:null']);
    });
  });

  test('forwards line endpoints and category opacity', () {
    push
      ..attach(backend)
      ..updateLineEndpoints('routes', [(vm.Vector3.zero(), vm.Vector3.zero())])
      ..setCategoryOpacity('routes', 0.5);

    expect(backend.calls, ['endpoints:routes:1', 'opacity:routes:0.5']);
  });

  test('replays the newest line endpoints and opacity after their '
      'category', () {
    push
      ..applyCategory('routes', _category('routes'))
      ..updateLineEndpoints('routes', [(vm.Vector3.zero(), vm.Vector3.zero())])
      ..setCategoryOpacity('routes', 0.5)
      ..attach(backend)
      ..replay();

    expect(backend.calls, [
      'category:routes:set',
      'endpoints:routes:1',
      'opacity:routes:0.5',
    ]);
  });

  test('a category pushed again drops the endpoints and opacity set on the '
      'one before', () {
    push
      ..applyCategory('routes', _category('routes'))
      ..updateLineEndpoints('routes', [(vm.Vector3.zero(), vm.Vector3.zero())])
      ..setCategoryOpacity('routes', 0.5)
      ..applyCategory('routes', _category('routes'))
      ..attach(backend)
      ..replay();

    expect(backend.calls, ['category:routes:set']);
  });

  test('without a backend, forwarded calls are dropped', () {
    expect(
      () => push
        ..updateLineEndpoints('routes', const [])
        ..setCategoryOpacity('routes', 1),
      returnsNormally,
    );
  });

  test('the scene description is assembled from the cached categories', () {
    push
      ..applyCategory('gcode', _category('gcode'))
      ..applyCategory('background', _category('background'));

    final description = push.sceneDescription;
    expect(description.gcodeCategory?.name, 'gcode');
    expect(description.backgroundCategory?.name, 'background');
    expect(description.staticCategory, isNull);
    expect(description.machineCategory, isNull);
    expect(description.routesCategory, isNull);
  });

  /// @spec §spec:reference-frame-transforms — category transforms replay before categories so a new backend places rebuilt geometry
  test('replay restores the category transforms before the categories', () {
    push
      ..setCategoryTransform('gcode', vm.Matrix4.translation(_x(5)))
      ..setCategoryTransform('tool', vm.Matrix4.translation(_x(7)))
      ..applyCategory('gcode', _category('gcode'))
      ..attach(backend)
      ..replay();

    expect(backend.calls, [
      'transform:gcode:5.0',
      'transform:tool:7.0',
      'category:gcode:set',
    ]);
  });

  test('a category transform replaces the one before it', () {
    push
      ..setCategoryTransform('tool', vm.Matrix4.translation(_x(5)))
      ..setCategoryTransform('tool', vm.Matrix4.translation(_x(6)))
      ..attach(backend)
      ..replay();

    expect(backend.calls, ['transform:tool:6.0']);
  });

  test('once attached, a category transform goes to the backend at once', () {
    push
      ..attach(backend)
      ..setCategoryTransform('tool', vm.Matrix4.translation(_x(5)));

    expect(backend.calls, ['transform:tool:5.0']);
  });

  /// @spec §spec:frame-budget — a status report that leaves the machine where it was sends the backend nothing
  test('an unchanged category transform does not reach the backend', () {
    push
      ..attach(backend)
      ..setCategoryTransform('tool', vm.Matrix4.translation(_x(5)))
      ..setCategoryTransform('tool', vm.Matrix4.translation(_x(5)))
      ..setCategoryTransform('tool', vm.Matrix4.translation(_x(6)));

    expect(backend.calls, ['transform:tool:5.0', 'transform:tool:6.0']);
  });

  test('a recolor replaces the cached category', () {
    final recolored = _category('gcode');
    push
      ..attach(backend)
      ..applyCategory('gcode', _category('gcode'))
      ..recolorCategory('gcode', recolored);

    expect(push.category('gcode'), same(recolored));
    expect(backend.calls.last, 'recolor:gcode');
  });

  test('replay sends the theme before translations and categories', () {
    push
      ..setCategoryTransform('gcode', vm.Matrix4.translation(_x(5)))
      ..applyCategory('gcode', _category('gcode'))
      ..setVisualizerTheme(_Theme())
      ..attach(backend)
      ..replay();

    expect(backend.calls, [
      'theme',
      'transform:gcode:5.0',
      'category:gcode:set',
    ]);
  });

  /// @spec §spec:live-label-textures — a report that leaves a callout's text unchanged sends the backend nothing
  test('once attached, changed callout text goes to the backend at once', () {
    push
      ..attach(backend)
      ..updateCalloutText('c', 'X:1')
      ..updateCalloutText('c', 'X:1')
      ..updateCalloutText('c', 'X:2');

    expect(backend.calls, ['text:c:X:1', 'text:c:X:2']);
  });

  test('replay sends the newest callout text after the categories', () {
    push
      ..applyCategory('tool', _category('tool'))
      ..updateCalloutText('c', 'X:1')
      ..updateCalloutText('c', 'X:2')
      ..attach(backend)
      ..replay();

    expect(backend.calls, ['category:tool:set', 'text:c:X:2']);
  });

  test('once attached, a theme goes to the backend at once as its style '
      'resolver', () {
    final theme = _Theme();
    push
      ..attach(backend)
      ..setVisualizerTheme(theme);

    expect(backend.calls, ['theme']);
    expect(backend.resolver, same(theme));
  });

  group('a failed backend update', () {
    late List<LogRecord> records;
    late StreamSubscription<LogRecord> subscription;
    late Level previousLevel;

    setUp(() {
      records = [];
      previousLevel = Logger.root.level;
      Logger.root.level = Level.ALL;
      subscription = Logger.root.onRecord.listen(records.add);
      push.attach(_FailingBackend());
    });

    tearDown(() async {
      await subscription.cancel();
      Logger.root.level = previousLevel;
    });

    List<String> failures() => [
      for (final record in records)
        if (record.level >= Level.WARNING) record.message,
    ];

    test('is logged once with its category and reason', () async {
      // An unhandled error would fail the test through its zone.
      push.applyCategory('gcode', _category('gcode'));
      await pumpEventQueue();

      expect(failures(), [allOf(contains('gcode'), contains('build failed'))]);
    });

    test('is logged for a recolor and a replay too', () async {
      push
        ..recolorCategory('gcode', _category('gcode'))
        ..replay();
      await pumpEventQueue();

      expect(failures(), hasLength(2));
    });
  });
}

/// A backend whose every category update fails.
class _FailingBackend extends _RecordingBackend {
  @override
  Future<void> updateCategory(String name, SceneCategory? category) =>
      Future.error(StateError('build failed'));

  @override
  Future<void> recolorCategory(String name, SceneCategory category) =>
      Future.error(StateError('build failed'));
}
