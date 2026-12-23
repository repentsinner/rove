import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'scene_manager_harness.dart';

class MockGCodeProcessingService extends Mock
    implements GCodeProcessingService {
  @override
  Stream<GCodeProcessingEvent> get events => const Stream.empty();

  @override
  bool get hasValidFile => false;
}

class MockRouteManagementCubit extends MockCubit<RouteManagementState>
    implements RouteManagementCubit {}

class MockMachineConfigurationCubit extends MockCubit<MachineConfigurationState>
    implements MachineConfigurationCubit {}

class MockMachineCoordinatesCubit extends MockCubit<MachineCoordinatesState>
    implements MachineCoordinatesCubit {}

class MockSystemLifecycleCubit extends MockCubit<SystemLifecycleState>
    implements SystemLifecycleCubit {}

class MockCameraDirectorService extends Mock implements CameraDirectorService {}

class MockProgramExecutionBloc
    extends MockBloc<ProgramExecutionEvent, ProgramExecutionState>
    implements ProgramExecutionBloc {}

/// Records the calls SceneManager makes on the rendering backend.
class RecordingBackend implements CncSceneRendererBackend {
  final List<String> calls = [];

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
  void setStyleResolver(SceneStyleResolver resolver) => calls.add('theme');

  @override
  void setCategoryTransform(String name, vm.Matrix4 transform) {
    final vm.Vector3(:x, :y, :z) = transform.getTranslation();
    calls.add('transform:$name:$x,$y,$z');
  }

  @override
  void updateCalloutText(String calloutId, String text) =>
      calls.add('text:$calloutId:$text');

  /// Each progress set on a category, kept apart from [calls].
  final List<String> progress = [];

  @override
  void setCategoryProgress(
    String name,
    double? cursor, {
    double? windowEnd,
    SceneColor? windowGlow,
  }) => progress.add('$name:$cursor:$windowEnd');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

SystemLifecycleState _operational({bool canJog = true, String? profileName}) =>
    SystemLifecycleState(
      SystemLifecycleOperational(
        capabilities: {
          if (canJog) MachineCapability.canJog,
          MachineCapability.canRunProgram,
        },
      ),
      profileName: profileName,
    );

final SystemLifecycleState _disconnected = SystemLifecycleState(
  SystemLifecycle.disconnected(),
);

MachineConfiguration _configuration({bool withSpindle = true}) =>
    MachineConfiguration(
      settings: {
        110: const ConfigurationEntry(index: 110, value: '5000.0'),
        111: const ConfigurationEntry(index: 111, value: '4000.0'),
        112: const ConfigurationEntry(index: 112, value: '1000.0'),
        130: const ConfigurationEntry(index: 130, value: '300.0'),
        131: const ConfigurationEntry(index: 131, value: '200.0'),
        132: const ConfigurationEntry(index: 132, value: '100.0'),
        if (withSpindle)
          30: const ConfigurationEntry(index: 30, value: '24000'),
      },
    );

/// @spec §spec:layered-design — SceneManager turns changes in its input
/// sources into scene configuration and pushes to the rendering backend.
/// These tests pin that behaviour at its edges: what the backend is told
/// and what the public getters report.
void main() {
  late MockRouteManagementCubit routes;
  late MockMachineConfigurationCubit configuration;
  late MockMachineCoordinatesCubit coordinates;
  late MockSystemLifecycleCubit lifecycle;
  late MockCameraDirectorService camera;
  late MockProgramExecutionBloc execution;
  late StreamController<RouteManagementState> routeStates;
  late StreamController<MachineConfigurationState> configurationStates;
  late StreamController<MachineCoordinatesState> coordinateStates;
  late StreamController<SystemLifecycleState> lifecycleStates;
  late StreamController<ProgramExecutionState> executionStates;
  late RecordingBackend backend;
  late SceneManager sceneManager;

  /// Make [state] the cubit's current state and deliver it to listeners.
  Future<void> emitLifecycle(SystemLifecycleState state) async {
    when(() => lifecycle.state).thenReturn(state);
    lifecycleStates.add(state);
    await pumpEventQueue();
  }

  Future<void> emitConfiguration(MachineConfiguration? config) async {
    final state = config == null
        ? const MachineConfigurationInitial()
        : MachineConfigurationUpdated(configuration: config);
    when(() => configuration.state).thenReturn(state);
    when(() => configuration.currentConfiguration).thenReturn(config);
    configurationStates.add(state);
    await pumpEventQueue();
  }

  Future<void> emitCoordinates(MachineCoordinatesState state) async {
    when(() => coordinates.state).thenReturn(state);
    coordinateStates.add(state);
    await pumpEventQueue();
  }

  /// The route owner offers routes to [destinations], then notifies.
  Future<void> offerRoutes(List<Destination> destinations) async {
    final state = RouteManagementLoaded(
      destinations: destinations,
      settings: const RouteSettings(),
    );
    when(() => routes.state).thenReturn(state);
    routeStates.add(state);
    await pumpEventQueue();
  }

  /// A destination the routes category marks once the position is known.
  final destination = NamedDestination(
    id: 'bench',
    label: 'Bench',
    coordinates: Point.xyz(100, 50, -10),
  );

  /// A coordinates report at [x], [y], [z] in machine and work coordinates.
  Future<void> reportPosition(double x, double y, double z) => emitCoordinates(
    MachineCoordinatesUpdated(
      machinePosition: Point.xyz(x, y, z),
      workPosition: Point.xyz(x, y, z),
    ),
  );

  /// The limits the toolpath's vertex colors are encoded with.
  MachineLimits toolpathLimits() {
    final style = sceneManager.toolpathStyle;
    return (
      maxFeedRate: style.maxFeedRate,
      maxSpindleSpeed: style.maxSpindleSpeed,
    );
  }

  setUp(() {
    routes = MockRouteManagementCubit();
    configuration = MockMachineConfigurationCubit();
    coordinates = MockMachineCoordinatesCubit();
    lifecycle = MockSystemLifecycleCubit();
    camera = MockCameraDirectorService();
    execution = MockProgramExecutionBloc();
    routeStates = StreamController<RouteManagementState>.broadcast();
    configurationStates =
        StreamController<MachineConfigurationState>.broadcast();
    coordinateStates = StreamController<MachineCoordinatesState>.broadcast();
    lifecycleStates = StreamController<SystemLifecycleState>.broadcast();
    executionStates = StreamController<ProgramExecutionState>.broadcast();

    when(() => routes.stream).thenAnswer((_) => routeStates.stream);
    when(() => routes.state).thenReturn(const RouteManagementInitial());
    when(() => routes.currentRoutes).thenReturn(const {});
    when(() => routes.routesRebuilt).thenAnswer((_) => const Stream.empty());
    when(
      () => configuration.stream,
    ).thenAnswer((_) => configurationStates.stream);
    when(
      () => configuration.state,
    ).thenReturn(const MachineConfigurationInitial());
    when(() => configuration.currentConfiguration).thenReturn(null);
    when(() => coordinates.stream).thenAnswer((_) => coordinateStates.stream);
    when(() => coordinates.state).thenReturn(const MachineCoordinatesInitial());
    when(() => lifecycle.stream).thenAnswer((_) => lifecycleStates.stream);
    when(() => lifecycle.state).thenReturn(_disconnected);
    when(() => execution.stream).thenAnswer((_) => executionStates.stream);
    when(() => execution.state).thenReturn(const ProgramExecutionInitial());

    backend = RecordingBackend();
    sceneManager = buildSceneManager(
      routes: routes,
      configuration: configuration,
      coordinates: coordinates,
      lifecycle: lifecycle,
      camera: camera,
      gcode: MockGCodeProcessingService(),
      execution: execution,
    );
  });

  tearDown(() async {
    sceneManager.dispose();
    await routeStates.close();
    await configurationStates.close();
    await coordinateStates.close();
    await lifecycleStates.close();
    await executionStates.close();
  });

  group('machine coordinates', () {
    test('a position update is reported', () async {
      await emitCoordinates(
        MachineCoordinatesUpdated(
          machinePosition: Point.xyz(10, 20, 5),
          workPosition: Point.xyz(4, 15, 5),
          workCoordinateSystem: WorkCoordinateSystem.g55,
        ),
      );

      expect(sceneManager.currentMachinePosition, vm.Vector3(10, 20, 5));
      // With no explicit offsets, the offset is MPos - WPos, so the work
      // position round-trips.
      expect(sceneManager.currentWorkPosition, vm.Vector3(4, 15, 5));
      expect(sceneManager.currentWcsLabel, 'G55');
    });

    test(
      'explicit work coordinate offsets win over the derived offset',
      () async {
        await emitCoordinates(
          MachineCoordinatesUpdated(
            machinePosition: Point.xyz(10, 20, 5),
            workPosition: Point.xyz(0, 0, 0),
            workCoordinateOffsets: Point.xyz(1, 2, 3),
          ),
        );

        expect(sceneManager.currentWorkPosition, vm.Vector3(9, 18, 2));
      },
    );

    test('with no coordinates there is no position or label', () async {
      await emitCoordinates(const MachineCoordinatesInitial());

      expect(sceneManager.currentMachinePosition, isNull);
      expect(sceneManager.currentWorkPosition, isNull);
      expect(sceneManager.currentWcsLabel, isNull);
    });
  });

  /// @spec §spec:reference-frame-transforms — the machine position places the tool indicator with its category's transform
  group('tool indicator', () {
    Future<void> emitPosition(double x, double y, double z) => emitCoordinates(
      MachineCoordinatesUpdated(
        machinePosition: Point.xyz(x, y, z),
        workPosition: Point.xyz(x, y, z),
      ),
    );

    Iterable<Object?> meshKeys(SceneCategory? category) => [
      for (final element in category?.elements ?? const <SceneElement>[])
        if (element case PrimitiveElement(:final MeshPrimitive primitive))
          primitive.key,
    ];

    test('a position update moves the tool category to the position', () async {
      sceneManager.registerBackend(backend);
      backend.calls.clear();

      await emitPosition(10, 20, 5);

      expect(backend.calls, contains('transform:tool:10.0,20.0,5.0'));
    });

    test('entering operational with a position builds the tool, holder, '
        'spindle nose and collet in the tool category', () async {
      sceneManager.registerBackend(backend);
      await emitPosition(10, 20, 5);

      await emitLifecycle(_operational());

      expect(backend.calls, contains('category:tool:set'));
      final scene = sceneManager.sceneDescription;
      expect(meshKeys(scene.toolCategory), [
        LineCategory.machinePosition,
        LineCategory.toolHolder,
        LineCategory.spindleNose,
        LineCategory.toolHolder,
      ]);
      expect(meshKeys(scene.machineCategory), isEmpty);
    });

    /// @spec §spec:callout-label-size — labels draw again at a new display
    /// pixel ratio
    test('redrawing labels rebuilds the drawn categories', () async {
      sceneManager.registerBackend(backend);
      await emitPosition(10, 20, 5);
      await emitLifecycle(_operational());
      backend.calls.clear();

      sceneManager.redrawLabels();

      expect(
        backend.calls,
        containsAll(['category:tool:set', 'category:static:set']),
      );
    });

    test('a jog moves the tool without rebuilding it', () async {
      sceneManager.registerBackend(backend);
      await emitPosition(10, 20, 5);
      await emitLifecycle(_operational());
      backend.calls.clear();

      await emitPosition(11, 20, 5);

      expect(backend.calls, contains('transform:tool:11.0,20.0,5.0'));
      expect(
        backend.calls.where((call) => call.startsWith('category:tool')),
        isEmpty,
      );
    });

    /// @spec §spec:renderer-interface — the tool category's transform moves the machine position callout
    test('the machine position callout is built in the tool category at '
        'the origin', () async {
      sceneManager.registerBackend(backend);
      await emitPosition(10, 20, 5);
      await emitLifecycle(_operational());

      final scene = sceneManager.sceneDescription;
      final callouts = [
        for (final element in scene.toolCategory!.elements)
          if (element is CalloutElement) element,
      ];
      expect(callouts.single.id, 'machine_position_callout');
      expect(callouts.single.anchor, vm.Vector3.zero());
      expect(
        scene.machineCategory?.elements.whereType<CalloutElement>() ?? [],
        isEmpty,
      );
    });

    /// @spec §spec:live-label-textures — each report that changes the coordinates redraws the callout's text
    test('a jog sends the callout its coordinates as text', () async {
      sceneManager.registerBackend(backend);
      await emitPosition(10, 20, 5);
      await emitLifecycle(_operational());
      backend.calls.clear();

      await emitCoordinates(
        MachineCoordinatesUpdated(
          machinePosition: Point.xyz(11, 20, 5),
          workPosition: Point.xyz(5, 15, 5),
          workCoordinateSystem: WorkCoordinateSystem.g55,
        ),
      );

      expect(backend.calls.where((call) => call.startsWith('text:')), [
        'text:machine_position_callout:'
            '${PositionReadout.row('WPos (G55)', 5, 15, 5)}\n'
            '${PositionReadout.row('MPos', 11, 20, 5)}',
      ]);
    });

    test(
      'a report that leaves the coordinates unchanged sends no text',
      () async {
        sceneManager.registerBackend(backend);
        await emitPosition(10, 20, 5);
        backend.calls.clear();

        await emitPosition(10, 20, 5);

        expect(
          backend.calls.where((call) => call.startsWith('text:')),
          isEmpty,
        );
      },
    );

    test('leaving operational clears the tool category', () async {
      sceneManager.registerBackend(backend);
      await emitPosition(10, 20, 5);
      await emitLifecycle(_operational());
      backend.calls.clear();

      await emitLifecycle(_disconnected);

      expect(backend.calls, contains('category:tool:null'));
    });
  });

  group('lifecycle and configuration', () {
    test('entering operational applies the configuration that arrived '
        'earlier', () async {
      sceneManager.registerBackend(backend);
      await emitConfiguration(_configuration());
      // Not operational yet: limits are cleared and there is no envelope.
      expect(sceneManager.currentWorkEnvelope, isNull);
      backend.calls.clear();

      await emitLifecycle(_operational());

      expect(sceneManager.currentWorkEnvelope, isNotNull);
      expect(toolpathLimits(), (maxFeedRate: 5000.0, maxSpindleSpeed: 24000.0));
      expect(backend.calls, contains('category:machine:set'));
    });

    test('a configuration change while operational updates the envelope and '
        'limits', () async {
      sceneManager.registerBackend(backend);
      await emitLifecycle(_operational());
      backend.calls.clear();

      await emitConfiguration(_configuration(withSpindle: false));

      expect(sceneManager.currentWorkEnvelope, isNotNull);
      // No spindle setting: spindle encoding is off.
      expect(toolpathLimits(), (maxFeedRate: 5000.0, maxSpindleSpeed: 0.0));
    });

    test('a configuration change while not operational gives no limits '
        'and no envelope', () async {
      sceneManager.registerBackend(backend);
      backend.calls.clear();

      await emitConfiguration(_configuration());

      expect(sceneManager.currentWorkEnvelope, isNull);
      expect(toolpathLimits(), SceneManager.noMachineLimits);
      expect(backend.calls, isEmpty);
    });

    test('leaving operational clears the tool, machine, route and work '
        'origin categories and the limits, and restores the idle '
        'model', () async {
      sceneManager.registerBackend(backend);
      await emitConfiguration(_configuration());
      await emitLifecycle(_operational());
      await reportPosition(10, 20, 5);
      await offerRoutes([destination]);
      backend.calls.clear();

      await emitLifecycle(_disconnected);

      expect(backend.calls, [
        'category:tool:null',
        'category:machine:null',
        'category:routes:null',
        'category:workOrigin:null',
        'category:background:set',
      ]);
      expect(toolpathLimits(), SceneManager.noMachineLimits);
    });

    test('losing jog while operational dims the routes in place', () async {
      sceneManager.registerBackend(backend);
      await emitLifecycle(_operational());
      backend.calls.clear();

      await emitLifecycle(_operational(canJog: false));
      await emitLifecycle(_operational());

      expect(backend.calls, [
        'opacity:routes:${CncLayoutConstants.dimmedRouteOpacity}',
        'opacity:routes:1.0',
      ]);
    });

    test('a profile name change while operational rebuilds the machine '
        'category only', () async {
      sceneManager.registerBackend(backend);
      await emitConfiguration(_configuration());
      await emitLifecycle(_operational(profileName: 'Bench'));
      backend.calls.clear();

      await emitLifecycle(_operational(profileName: 'Router'));

      expect(backend.calls, ['category:machine:set']);
    });
  });

  group('registering a backend', () {
    test('replays the cached categories', () async {
      await emitConfiguration(_configuration());
      await emitLifecycle(_operational());

      sceneManager.registerBackend(backend);

      expect(backend.calls, contains('category:machine:set'));
    });
  });

  group('routes', () {
    test('a state with no routes loaded clears the route category', () async {
      sceneManager.registerBackend(backend);
      await emitLifecycle(_operational());
      await reportPosition(10, 20, 5);
      await offerRoutes([destination]);
      expect(sceneManager.sceneDescription.routesCategory, isNotNull);
      backend.calls.clear();

      when(() => routes.state).thenReturn(const RouteManagementInitial());

      routeStates.add(const RouteManagementInitial());
      await pumpEventQueue();

      expect(backend.calls, ['category:routes:null']);
    });
  });

  group('program execution', () {
    test('with no program running there is no execution progress', () async {
      executionStates.add(const ProgramExecutionInitial());
      await pumpEventQueue();

      expect(sceneManager.toolpathProgress.cursor, isNull);
      expect(sceneManager.toolpathProgress.windowEnd, isNull);
    });
  });

  /// @spec §spec:off-isolate-geometry — the toolpath's program is the text and start modes of the parse the scene draws
  group('toolpath program', () {
    test('carries the start modes of the parse the scene draws', () async {
      final processor = GCodeProcessor();
      addTearDown(processor.dispose);
      final manager = buildSceneManager(
        routes: routes,
        configuration: configuration,
        coordinates: coordinates,
        lifecycle: lifecycle,
        camera: camera,
        gcode: processor,
        execution: execution,
      );
      addTearDown(manager.dispose);
      const text = 'G1 X1 F300\nG1 X2\n';
      ToolpathProgram? drawn() =>
          manager.sceneDescription.gcodeCategory?.toolpath?.program;

      await processor.processFile(
        GCodeFile(filename: 'program.nc', content: text),
      );
      await pumpEventQueue();
      expect(
        drawn(),
        const ToolpathProgram(
          text: text,
          startDistanceMode: .absolute,
          startUnits: .millimeters,
        ),
      );

      processor.reparse(startDistanceMode: .absolute, startUnits: .inches);
      await pumpEventQueue();
      expect(
        drawn(),
        const ToolpathProgram(
          text: text,
          startDistanceMode: .absolute,
          startUnits: .inches,
        ),
      );
    });
  });

  /// @spec §spec:scene-composition — the toolpath's per-vertex colors come from the visualizer theme
  group('visualizer theme', () {
    late SceneManager loaded;

    setUp(() async {
      loaded = buildSceneManager(
        routes: routes,
        configuration: configuration,
        coordinates: coordinates,
        lifecycle: lifecycle,
        camera: camera,
        gcode: _LoadedGCodeProcessingService(
          'G0 X0 Y0 Z5\nG1 X10 F600\nG1 Y10 F1200',
        ),
        execution: execution,
      );
      // The manager composes its first scene in a microtask.
      await pumpEventQueue();
    });

    tearDown(() => loaded.dispose());

    ToolpathSource toolpath() =>
        loaded.sceneDescription.gcodeCategory!.toolpath!;

    test('the toolpath is built with the theme in effect', () {
      final theme = _FixedTheme(const SceneColor(1, 0, 1, 1));

      loaded.setVisualizerTheme(theme);

      expect(toolpath().style.theme, same(theme));
    });

    test('feedrate colors show once the machine limits and theme are '
        'known', () async {
      await emitConfiguration(_configuration());
      await emitLifecycle(_operational());

      loaded.setVisualizerTheme(_FixedTheme(const SceneColor(1, 0, 1, 1)));

      final source = toolpath();
      final cuts = source
          .buildSegments(source.program.parse())
          .map((s) => s.key! as ToolpathSegmentKey)
          .where((k) => k.category == LineCategory.linearMove);
      expect(cuts, isNotEmpty);
      expect(cuts.map((k) => k.color), everyElement(isNotNull));
    });

    test('the renderer gets a new theme before the toolpath built in '
        'it', () {
      loaded.registerBackend(backend);
      backend.calls.clear();

      loaded.setVisualizerTheme(_FixedTheme(const SceneColor(1, 0, 1, 1)));

      expect(backend.calls.first, 'theme');
      expect(backend.calls, contains('category:gcode:set'));
    });

    /// @spec §spec:theming — a label is sized in the theme's text style,
    /// so a new theme composes every labelled category again
    test('a new theme recomposes every category that draws a label', () async {
      await emitConfiguration(_configuration());
      await emitLifecycle(_operational());
      await emitCoordinates(
        MachineCoordinatesUpdated(
          machinePosition: Point.xyz(-10, -10, -5),
          workPosition: Point.xyz(0, 0, 0),
        ),
      );
      loaded.registerBackend(backend);
      backend.calls.clear();

      loaded.setVisualizerTheme(_FixedTheme(const SceneColor(1, 0, 1, 1)));

      expect(
        backend.calls,
        containsAll(<String>[
          'category:static:set',
          'category:machine:set',
          'category:${CncSceneDescription.toolCategoryName}:set',
          'category:${CncSceneDescription.workOriginCategoryName}:set',
          'category:${CncSceneDescription.jobEnvelopeCategoryName}:set',
        ]),
      );
    });

    /// @spec §spec:memoized-derivations — a build reads only the style it
    /// is handed, so one scene's theme cannot reach another's toolpath
    test('each scene rebuilds its machine-frame toolpath in its own '
        'theme', () async {
      SceneManager loadedWith(String text) {
        final manager = buildSceneManager(
          routes: routes,
          configuration: configuration,
          coordinates: coordinates,
          lifecycle: lifecycle,
          camera: camera,
          gcode: _LoadedGCodeProcessingService(text),
          execution: execution,
        );
        addTearDown(manager.dispose);
        return manager;
      }

      const text = 'G0 X0 Y0 Z5\nG53 G0 X0 Y0 Z0\nG53 G0 X10 Y0 Z0';
      final first = loadedWith(text);
      final second = loadedWith(text);
      await pumpEventQueue();
      const firstWidth = 2.0;
      const secondWidth = 7.0;
      first.setVisualizerTheme(
        _FixedTheme(const SceneColor(1, 0, 1, 1), width: firstWidth),
      );
      second.setVisualizerTheme(
        _FixedTheme(const SceneColor(0, 1, 1, 1), width: secondWidth),
      );

      // New limits recolor both scenes' toolpaths.
      await emitConfiguration(_configuration());
      await emitLifecycle(_operational());

      final widths = [
        for (final element
            in first.sceneDescription.gcodeMachineCategory!.elements)
          if (element case PrimitiveElement(
            primitive: final LinePrimitive line,
          ))
            line.widthPixels,
      ];
      expect(widths, isNotEmpty);
      expect(widths, everyElement(firstWidth));
    });

    test('setting the same theme again rebuilds nothing', () {
      final theme = _FixedTheme(const SceneColor(1, 0, 1, 1));
      loaded.setVisualizerTheme(theme);
      final built = loaded.sceneDescription.gcodeCategory;

      loaded.setVisualizerTheme(theme);

      expect(loaded.sceneDescription.gcodeCategory, same(built));
    });
  });
}

/// A G-code service that has parsed [text] in the power-on modes.
class _LoadedGCodeProcessingService extends Mock
    implements GCodeProcessingService {
  _LoadedGCodeProcessingService(String text)
    : program = GCodeParser().parseString(text),
      currentParseKey = GCodeParseKey(
        program: GCodeFile(filename: 'program.nc', content: text),
        startDistanceMode: .absolute,
        startUnits: .millimeters,
      );

  final GCodePath program;

  @override
  final GCodeParseKey currentParseKey;

  @override
  Stream<GCodeProcessingEvent> get events => const Stream.empty();

  @override
  bool get hasValidFile => true;

  @override
  GCodePath? get currentParsedData => program;
}

/// A theme that draws every key in one [color] and one line width.
class _FixedTheme implements CncSceneTheme {
  _FixedTheme(this.color, {this.width = 1});

  final SceneColor color;

  /// The width of every line.
  final double width;

  @override
  SceneColor colorOf(Object? key) => color;

  @override
  SceneLineStyle lineStyleOf(Object? key) => SceneLineStyle(widthPixels: width);
}
