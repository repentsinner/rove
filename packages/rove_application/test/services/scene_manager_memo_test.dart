import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'scene_manager_harness.dart';

class _MockCameraDirectorService extends Mock
    implements CameraDirectorService {}

/// Delivers the patches a test sends, in the order it sends them.
class _Patches implements SceneInputContributor {
  void Function(ScenePatch patch)? _onPatch;

  @override
  void attach(void Function(ScenePatch patch) onPatch) => _onPatch = onPatch;

  @override
  void dispose() => _onPatch = null;

  void send(ScenePatch patch) => _onPatch!(patch);
}

class _Snapshots implements SceneSnapshots {
  @override
  ExecutionTimeProfile? timeProfileFor(GCodeFile? program) => null;

  @override
  int get feedOverridePercent => fullOverridePercent;

  @override
  int get rapidOverridePercent => fullOverridePercent;

  @override
  bool isOperational = false;

  @override
  String? wcsLabel;

  @override
  List<Destination>? destinations;

  @override
  Map<String, ClearanceRoute> currentRoutes = const {};
}

/// A G-code service that has parsed [text] in the power-on modes, or holds
/// no program.
class _GCodeService extends Mock implements GCodeProcessingService {
  _GCodeService([String? text])
    : program = text == null ? null : GCodeParser().parseString(text),
      currentParseKey = text == null
          ? null
          : GCodeParseKey(
              program: GCodeFile(filename: 'program.nc', content: text),
              startDistanceMode: .absolute,
              startUnits: .millimeters,
            );

  final GCodePath? program;

  @override
  final GCodeParseKey? currentParseKey;

  @override
  Stream<GCodeProcessingEvent> get events => const Stream.empty();

  @override
  bool get hasValidFile => program != null;

  @override
  GCodePath? get currentParsedData => program;
}

/// A scene manager fed by patches the test sends.
class _Scene {
  _Scene({String? program}) {
    manager = SceneManager(
      [patches],
      snapshots,
      _MockCameraDirectorService(),
      _GCodeService(program),
      const FakeLabelTextResolver(),
    );
  }

  final patches = _Patches();
  final snapshots = _Snapshots();
  late final SceneManager manager;
}

const _dominantAxisRate = 5000.0;
const _spindleMaxRpm = 24000.0;

MachineConfiguration _configuration({
  bool withRates = true,
  String xRate = '$_dominantAxisRate',
  bool withSpindle = true,
}) => MachineConfiguration(
  settings: {
    if (withRates) ...{
      110: ConfigurationEntry(index: 110, value: xRate),
      111: const ConfigurationEntry(index: 111, value: '4000.0'),
      112: const ConfigurationEntry(index: 112, value: '1000.0'),
    },
    130: const ConfigurationEntry(index: 130, value: '300.0'),
    131: const ConfigurationEntry(index: 131, value: '200.0'),
    132: const ConfigurationEntry(index: 132, value: '100.0'),
    if (withSpindle)
      30: const ConfigurationEntry(index: 30, value: '$_spindleMaxRpm'),
  },
);

LifecyclePatch _lifecycle({
  required bool operational,
  MachineConfiguration? configuration,
}) => LifecyclePatch(
  isOperational: operational,
  canJog: operational,
  machineName: null,
  configuration: MachineConfigurationPatch(
    isOperational: operational,
    configuration: configuration,
  ),
);

typedef _Limits = ({double maxFeedRate, double maxSpindleSpeed});

/// The inputs of the toolpath's machine limits.
typedef _LimitInputs = ({
  bool operational,
  MachineConfiguration? configuration,
});

/// The inputs of the route structure.
typedef _RouteInputs = ({
  bool operational,
  Point? position,
  vm.Vector3? workOffset,
  String? wcsLabel,
  Map<String, ClearanceRoute>? routes,
  List<Destination> destinations,
});

final _origin = Point.xyz(10, 10, -5);

ClearanceRoute _route(Point start, Point end, int blendSlots) {
  final basic = ClearanceRoute.withClearance(start, end, 0);
  if (blendSlots == 0) return basic;
  return ClearanceRoute.fromSlots(
    start: start,
    end: end,
    clearanceHeight: 0,
    lift: basic.lift,
    liftBlend: List.filled(blendSlots, basic.lift),
    traverse: basic.traverse,
    traverseBlend: List.filled(blendSlots, basic.traverse),
    descend: basic.descend,
    blendSlotCount: blendSlots,
  );
}

NamedDestination _destination(String id, double x) => NamedDestination(
  id: id,
  label: 'Destination $id',
  coordinates: Point.xyz(x, 40, -20),
);

final _destinations = [
  _destination('a', 60),
  _destination('b', 90),
  _destination('c', 120),
];

/// Each route segment's id, which names its destination and slot: the
/// structure a routes category is built with.
List<String> _structure(SceneManager manager) => [
  ...?manager.sceneDescription.routesCategory?.routeSegments?.segments.map(
    (segment) => segment.id,
  ),
];

/// Each element the routes and work origin categories draw, with its
/// label, and each route segment's id: everything the categories are
/// composed from apart from segment endpoints and dimming.
List<String> _routesDrawn(SceneManager manager) {
  final scene = manager.sceneDescription;

  return [
    for (final category in [scene.routesCategory, scene.workOriginCategory])
      for (final view in category?.elements.views ?? const <ElementView>[])
        '${view.kind.name}:${view.id}:${view.text ?? ''}',
    ..._structure(manager),
  ];
}

/// The text of the work origin's callout, in whichever category draws it,
/// or null while none is drawn.
String? _workOriginText(SceneManager manager) =>
    [
          for (final MapEntry(value: category)
              in manager.sceneDescription.allCategories)
            ...?category?.elements.views,
        ]
        .where(
          (view) =>
              view.kind == ElementKind.callout &&
              view.lineCategory == LineCategory.workOriginActive,
        )
        .firstOrNull
        ?.text;

/// The destination a route segment's [id] names: `a` in `route_a_seg_0`.
String _destinationOf(String id) => _segmentId.firstMatch(id)!.group(1)!;

final _segmentId = RegExp(r'^route_(.+)_seg_\d+$');

/// @spec §spec:memoized-derivations — the scene's route structure and the
/// toolpath's machine limits are keyed by their inputs.
void main() {
  const program = 'G0 X0 Y0 Z5\nG1 X10 F600\nG1 Y10 F1200 S12000 M3';
  final scenes = <SceneManager>[];

  _Scene scene({String? program}) {
    final built = _Scene(program: program);
    scenes.add(built.manager);
    return built;
  }

  tearDown(() {
    for (final manager in scenes) {
      manager.dispose();
    }
    scenes.clear();
  });

  _Limits toolpathLimits(SceneManager manager) {
    final style = manager.sceneDescription.gcodeCategory!.toolpath!.style;
    return (
      maxFeedRate: style.maxFeedRate,
      maxSpindleSpeed: style.maxSpindleSpeed,
    );
  }

  group('toolpath machine limits', () {
    test('a controller without axis rates does not inherit the limits of '
        'the controller before it', () async {
      final loaded = scene(program: program);
      // The manager composes its first scene in a microtask.
      await pumpEventQueue();
      loaded.patches.send(
        _lifecycle(operational: true, configuration: _configuration()),
      );
      expect(toolpathLimits(loaded.manager), (
        maxFeedRate: _dominantAxisRate,
        maxSpindleSpeed: _spindleMaxRpm,
      ));

      loaded.patches.send(_lifecycle(operational: false));
      loaded.patches.send(
        _lifecycle(
          operational: true,
          configuration: _configuration(withRates: false, withSpindle: false),
        ),
      );

      expect(toolpathLimits(loaded.manager), (
        maxFeedRate: 0.0,
        maxSpindleSpeed: 0.0,
      ));
    });

    test(
      'the limits match a fresh computation over the configuration',
      () async {
        final loaded = scene(program: program);
        await pumpEventQueue();
        final configurations = [
          _configuration(),
          _configuration(xRate: '6000.0'),
          _configuration(withSpindle: false),
          _configuration(withRates: false),
        ];
        _LimitInputs applied = (operational: false, configuration: null);

        checkMemoEquivalence<_LimitInputs, _Limits>(
          seed: 11,
          initial: applied,
          inputs: [
            MemoInput<_LimitInputs, MachineConfiguration?>(
              'machine configuration',
              draw: (r) => configurations[r.nextInt(configurations.length)],
              write: (s, v) => (operational: s.operational, configuration: v),
              absent: (value: null),
            ),
          ],
          link: MemoLink(
            disconnect: (s) => (operational: false, configuration: null),
            reconnect: (s, r) => (
              operational: true,
              configuration: configurations[r.nextInt(configurations.length)],
            ),
          ),
          memo: (s) {
            if (s.operational != applied.operational) {
              loaded.patches.send(
                _lifecycle(
                  operational: s.operational,
                  configuration: s.configuration,
                ),
              );
            } else if (!identical(s.configuration, applied.configuration)) {
              loaded.patches.send(
                MachineConfigurationPatch(
                  isOperational: s.operational,
                  configuration: s.configuration,
                ),
              );
            }
            applied = s;
            return toolpathLimits(loaded.manager);
          },
          fresh: (s) => SceneManager.machineLimits(
            s.operational ? s.configuration : null,
          ),
        );
      },
    );
  });

  group('route structure', () {
    /// Makes [operational] the level the lifecycle holds, then notifies.
    void operate(_Scene target, {required bool operational}) {
      target.snapshots.isOperational = operational;
      target.patches.send(_lifecycle(operational: operational));
    }

    void route(_Scene target, Map<String, ClearanceRoute> routes) {
      target.snapshots
        ..currentRoutes = routes
        ..destinations = _destinations;
      target.patches.send(const RoutesPatch());
    }

    final routes = {
      for (final d in _destinations) d.id: _route(_origin, d.coordinates, 0),
    };

    test('routes that arrive while the link is not operational are not '
        'drawn', () {
      final routed = scene();

      route(routed, routes);

      expect(_structure(routed.manager), isEmpty);
    });

    test('the routes draw the same whichever of the routes and the '
        'lifecycle arrives first', () {
      final routesFirst = scene();
      route(routesFirst, routes);
      operate(routesFirst, operational: true);
      final lifecycleFirst = scene();
      operate(lifecycleFirst, operational: true);
      route(lifecycleFirst, routes);

      expect(_structure(routesFirst.manager), isNotEmpty);
      expect(
        _structure(routesFirst.manager),
        _structure(lifecycleFirst.manager),
      );
    });

    /// The route owner's state carries no geometry, so the scene reads the
    /// owner's current routes when one of their inputs changes.
    final blended = {
      for (final d in _destinations) d.id: _route(_origin, d.coordinates, 2),
    };

    void reportPosition(_Scene target, Point position) => target.patches.send(
      MachineCoordinatesPatch(
        machinePosition: position,
        workCoordinateOffset: null,
      ),
    );

    test('a configuration change redraws routes whose structure it '
        'changed', () {
      final routed = scene();
      operate(routed, operational: true);
      route(routed, routes);
      final sharp = _structure(routed.manager);

      // The owner builds blended routes under the configuration, and its
      // state names the same destinations, so it emits nothing and
      // announces the routes it built.
      routed.snapshots.currentRoutes = blended;
      routed.patches.send(const RoutesRebuiltPatch());

      expect(_structure(routed.manager), isNot(sharp));
      expect(_structure(routed.manager), hasLength(greaterThan(sharp.length)));
    });

    test('an emission while the owner knows no start point leaves the '
        'routes drawn, and the routes it builds next replace them', () {
      final routed = scene();
      operate(routed, operational: true);
      reportPosition(routed, _origin);
      route(routed, routes);
      final drawn = _structure(routed.manager);
      expect(drawn, isNotEmpty);

      // The owner emits with no start point to build a route from.
      route(routed, const {});
      expect(_structure(routed.manager), drawn);

      routed.snapshots.currentRoutes = blended;
      reportPosition(routed, Point.xyz(20, 10, -5));
      routed.patches.send(const RoutesRebuiltPatch());

      expect(_structure(routed.manager), isNot(drawn));
      expect(_structure(routed.manager), hasLength(greaterThan(drawn.length)));
    });

    test('routes held while no start point is known are drawn only to '
        'destinations still offered', () {
      final routed = scene();
      operate(routed, operational: true);
      route(routed, routes);

      routed.snapshots
        ..currentRoutes = const {}
        ..destinations = [_destinations.first];
      routed.patches.send(const RoutesPatch());

      expect(_structure(routed.manager).map(_destinationOf).toSet(), {
        _destinations.first.id,
      });
    });

    test('a position report draws no routes while the owner has none '
        'loaded', () {
      final routed = scene();
      operate(routed, operational: true);
      routed.snapshots.destinations = null;
      routed.patches.send(const RoutesPatch());

      routed.snapshots.currentRoutes = routes;
      reportPosition(routed, _origin);
      routed.patches.send(const RoutesRebuiltPatch());

      expect(_structure(routed.manager), isEmpty);
    });

    test('an operational link with a work offset and no route state shows '
        'the work origin, and leaving operational removes it', () {
      final connected = scene();
      operate(connected, operational: true);
      connected.snapshots.wcsLabel = 'G54';
      connected.patches.send(
        MachineCoordinatesPatch(
          machinePosition: _origin,
          workCoordinateOffset: vm.Vector3(-100, -50, -20),
        ),
      );

      expect(_workOriginText(connected.manager), contains('G54'));

      operate(connected, operational: false);

      expect(_workOriginText(connected.manager), isNull);
    });

    test('a work coordinate system change with an equal offset relabels '
        'the work origin', () {
      final routed = scene();
      operate(routed, operational: true);
      routed.snapshots.wcsLabel = 'G54';
      routed.patches.send(
        MachineCoordinatesPatch(
          machinePosition: _origin,
          workCoordinateOffset: vm.Vector3(-100, -50, -20),
        ),
      );
      route(routed, routes);
      expect(_workOriginText(routed.manager), contains('G54'));

      routed.snapshots.wcsLabel = 'G55';
      routed.patches.send(
        MachineCoordinatesPatch(
          machinePosition: _origin,
          workCoordinateOffset: vm.Vector3(-100, -50, -20),
        ),
      );

      expect(_workOriginText(routed.manager), contains('G55'));
    });

    test('the routes category matches one built fresh over the lifecycle, '
        'the machine position, the work offset, the work coordinate '
        'system, the routes and the destinations', () {
      final routed = scene();
      const none = (
        operational: false,
        position: null,
        workOffset: null,
        wcsLabel: null,
        routes: null,
        destinations: <Destination>[],
      );
      _RouteInputs applied = none;

      _RouteInputs with_(
        _RouteInputs s, {
        bool? operational,
        ({Point? value})? position,
        ({vm.Vector3? value})? workOffset,
        ({String? value})? wcsLabel,
        ({Map<String, ClearanceRoute>? value})? routes,
        List<Destination>? destinations,
      }) => (
        operational: operational ?? s.operational,
        position: position == null ? s.position : position.value,
        workOffset: workOffset == null ? s.workOffset : workOffset.value,
        wcsLabel: wcsLabel == null ? s.wcsLabel : wcsLabel.value,
        routes: routes == null ? s.routes : routes.value,
        destinations: destinations ?? s.destinations,
      );

      /// The coordinates report, which carries the position, the work
      /// offset and the work coordinate system together.
      void deliverPosition(_Scene target, _RouteInputs from, _RouteInputs to) {
        if (from.position == to.position &&
            from.workOffset == to.workOffset &&
            from.wcsLabel == to.wcsLabel) {
          return;
        }
        target.snapshots.wcsLabel = to.wcsLabel;
        target.patches.send(
          MachineCoordinatesPatch(
            machinePosition: to.position,
            workCoordinateOffset: to.workOffset,
          ),
        );
      }

      void deliverRoutes(_Scene target, _RouteInputs from, _RouteInputs to) {
        final routes = to.routes;
        if (identical(from.routes, routes) &&
            identical(from.destinations, to.destinations)) {
          return;
        }
        target.snapshots
          ..currentRoutes = routes ?? const {}
          ..destinations = routes == null ? null : to.destinations;
        target.patches.send(const RoutesPatch());
      }

      void deliverLifecycle(_Scene target, _RouteInputs from, _RouteInputs to) {
        if (from.operational != to.operational) {
          operate(target, operational: to.operational);
        }
      }

      Map<String, ClearanceRoute> drawRoutes(Point start, int Function() n) => {
        for (final d in _destinations)
          if (n() > 0) d.id: _route(start, d.coordinates, n() % 3),
      };

      final workOffsets = [
        vm.Vector3(-100, -50, -20),
        vm.Vector3(-100, -50, -20),
        vm.Vector3(-90, -50, -20),
      ];
      const wcsLabels = ['G54', 'G55'];

      checkMemoEquivalence<_RouteInputs, List<String>>(
        seed: 13,
        initial: applied,
        inputs: [
          MemoInput<_RouteInputs, bool>(
            'lifecycle operational',
            draw: (r) => r.nextBool(),
            write: (s, v) => with_(s, operational: v),
          ),
          MemoInput<_RouteInputs, Point?>(
            'machine position',
            draw: (r) => Point.xyz(r.nextInt(100).toDouble(), 10, -5),
            write: (s, v) => with_(s, position: (value: v)),
            absent: (value: null),
          ),
          MemoInput<_RouteInputs, vm.Vector3?>(
            'work offset',
            // Equal offsets arrive as new instances, as each report
            // carries one.
            draw: (r) => workOffsets[r.nextInt(workOffsets.length)].clone(),
            write: (s, v) => with_(s, workOffset: (value: v)),
            absent: (value: null),
          ),
          MemoInput<_RouteInputs, String?>(
            'work coordinate system',
            draw: (r) => wcsLabels[r.nextInt(wcsLabels.length)],
            write: (s, v) => with_(s, wcsLabel: (value: v)),
            absent: (value: null),
          ),
          MemoInput<_RouteInputs, Map<String, ClearanceRoute>?>(
            'routes',
            draw: (r) => drawRoutes(_origin, () => r.nextInt(4)),
            // An owner that builds no route leaves the routes drawn, so
            // the scene's input is the routes last built.
            write: (s, v) => with_(
              s,
              routes: (
                value: v != null && v.isEmpty && s.routes != null
                    ? s.routes
                    : v,
              ),
              destinations: v == null ? const [] : null,
            ),
            absent: (value: null),
          ),
          MemoInput<_RouteInputs, List<Destination>>(
            'destinations',
            draw: (r) => [
              for (final d in _destinations)
                if (r.nextBool()) d,
            ],
            write: (s, v) => with_(s, destinations: v),
          ),
        ],
        link: MemoLink(
          disconnect: (s) => none,
          reconnect: (s, r) => (
            operational: true,
            position: _origin,
            workOffset: workOffsets[r.nextInt(workOffsets.length)].clone(),
            wcsLabel: wcsLabels[r.nextInt(wcsLabels.length)],
            routes: drawRoutes(_origin, () => r.nextInt(4)),
            destinations: _destinations,
          ),
        ),
        // The memo takes each change as it comes: the lifecycle first.
        memo: (s) {
          deliverLifecycle(routed, applied, s);
          deliverPosition(routed, applied, s);
          deliverRoutes(routed, applied, s);
          applied = s;
          return _routesDrawn(routed.manager);
        },
        // The fresh scene takes the routes before the lifecycle.
        fresh: (s) {
          final built = scene();
          deliverPosition(built, none, s);
          deliverRoutes(built, none, s);
          deliverLifecycle(built, none, s);
          return _routesDrawn(built.manager);
        },
        equals: (a, b) => a.join(',') == b.join(','),
      );
    });
  });

  /// @spec §spec:scene-composition — the home-return travel ends at the
  /// destinations their owner offers as the scene composes it
  group('home-return travel', () {
    const homing = 'G0 X0 Y0 Z5\nG1 Z-1 F300\nG1 X10 Y0\nG28 Z10\n';
    final home = MachineDestination(
      kind: MachineDestinationKind.machineHome,
      label: 'Machine Home',
      coordinates: Point.xyz(0, 0, 0),
    );

    bool drawsTravel(SceneManager manager) =>
        manager.sceneDescription.homeReturnCategory != null;

    /// The route owner offers [destinations], then notifies.
    void offer(_Scene target, List<Destination> destinations) {
      target.snapshots.destinations = destinations;
      target.patches.send(const RoutesPatch());
    }

    /// The route owner stops offering routes, as on leaving operational,
    /// then notifies.
    void withdraw(_Scene target) {
      target.snapshots.destinations = null;
      target.patches.send(const RoutesPatch());
    }

    test('leaves the scene when the route owner stops offering '
        'routes', () async {
      final homed = scene(program: homing);
      await pumpEventQueue();
      offer(homed, [home]);
      expect(drawsTravel(homed.manager), isTrue);

      withdraw(homed);

      expect(drawsTravel(homed.manager), isFalse);
    });

    test('stays out of the scene when a work offset arrives after the '
        'route owner stopped offering routes', () async {
      final homed = scene(program: homing);
      await pumpEventQueue();
      offer(homed, [home]);
      withdraw(homed);

      homed.patches.send(
        MachineCoordinatesPatch(
          machinePosition: null,
          workCoordinateOffset: vm.Vector3(-100, -50, -20),
        ),
      );

      expect(drawsTravel(homed.manager), isFalse);
    });
  });

  /// @spec §spec:scene-composition — the machine and tool categories draw
  /// from the lifecycle and the machine position as the scene composes them
  group('machine category', () {
    void operate(_Scene target, {required bool operational}) {
      target.snapshots.isOperational = operational;
      target.patches.send(
        _lifecycle(operational: operational, configuration: _configuration()),
      );
    }

    void reportPosition(_Scene target, Point? position) => target.patches.send(
      MachineCoordinatesPatch(
        machinePosition: position,
        workCoordinateOffset: null,
      ),
    );

    test('a position that arrives after entering operational draws the '
        'tool', () {
      final connected = scene();
      operate(connected, operational: true);
      expect(connected.manager.sceneDescription.toolCategory, isNull);

      reportPosition(connected, _origin);

      expect(connected.manager.sceneDescription.toolCategory, isNotNull);
    });

    test('a lost position removes the tool', () {
      final connected = scene();
      operate(connected, operational: true);
      reportPosition(connected, _origin);

      reportPosition(connected, null);

      expect(connected.manager.sceneDescription.toolCategory, isNull);
    });

    test('a profile change while not operational draws neither the '
        'envelope nor the tool', () {
      final left = scene();
      operate(left, operational: true);
      reportPosition(left, _origin);
      operate(left, operational: false);

      left.patches.send(
        const ProfilePatch(
          clearanceHeightOffset: 5,
          machineFront: MachineFront.standard,
        ),
      );

      expect(left.manager.sceneDescription.machineCategory, isNull);
      expect(left.manager.sceneDescription.toolCategory, isNull);
    });
  });

  /// @spec §spec:scene-composition — the idle model stands in only while no machine is operational
  group('idle model', () {
    bool hasIdleModel(SceneManager manager) =>
        manager.sceneDescription.backgroundCategory != null;

    void operate(_Scene target, {required bool operational}) {
      target.snapshots.isOperational = operational;
      target.patches.send(_lifecycle(operational: operational));
    }

    test('leaves the scene while the machine is operational', () async {
      final connected = scene();
      await pumpEventQueue();
      expect(hasIdleModel(connected.manager), isTrue);

      operate(connected, operational: true);

      expect(hasIdleModel(connected.manager), isFalse);
    });

    test('returns when the machine stops being operational', () async {
      final disconnected = scene();
      await pumpEventQueue();
      operate(disconnected, operational: true);

      operate(disconnected, operational: false);

      expect(hasIdleModel(disconnected.manager), isTrue);
    });
  });
}
