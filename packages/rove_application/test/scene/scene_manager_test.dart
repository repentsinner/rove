import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../services/scene_manager_harness.dart';
import '../support/in_memory_profile_repository.dart';

// Create mocks for SceneManager dependencies
class MockGCodeProcessingService extends Mock
    implements GCodeProcessingService {
  @override
  Stream<GCodeProcessingEvent> get events => const Stream.empty();

  @override
  bool get hasValidFile => false;
}

class MockRouteManagementCubit extends Mock implements RouteManagementCubit {
  final _controller = StreamController<RouteManagementState>.broadcast();
  final _rebuilt = StreamController<void>.broadcast();

  @override
  Stream<RouteManagementState> get stream => _controller.stream;

  @override
  Stream<void> get routesRebuilt => _rebuilt.stream;

  RouteManagementState _state = const RouteManagementInitial();

  @override
  RouteManagementState get state => _state;

  /// Holds [state], then notifies, as the cubit does.
  void emitState(RouteManagementState state) {
    _state = state;
    _controller.add(state);
  }

  /// Holds [routes] as the current routes and announces them, then emits
  /// the state that names their [destinations], as the cubit does on a
  /// change of its inputs.
  void emitRoutes(
    Map<String, ClearanceRoute> routes,
    List<Destination> destinations,
  ) {
    when(() => currentRoutes).thenReturn(routes);
    _rebuilt.add(null);
    emitState(
      RouteManagementLoaded(
        destinations: destinations,
        settings: const RouteSettings(),
        routedDestinationIds: routes.keys.toSet(),
      ),
    );
  }

  void dispose() {
    _controller.close();
    _rebuilt.close();
  }
}

class MockMachineConfigurationCubit extends Mock
    implements MachineConfigurationCubit {
  @override
  Stream<MachineConfigurationState> get stream => const Stream.empty();

  @override
  MachineConfigurationState get state => const MachineConfigurationInitial();
}

class MockMachineCoordinatesCubit extends Mock
    implements MachineCoordinatesCubit {
  @override
  Stream<MachineCoordinatesState> get stream => const Stream.empty();

  @override
  MachineCoordinatesState get state => const MachineCoordinatesInitial();
}

class MockCameraDirectorService extends Mock implements CameraDirectorService {}

class MockSystemLifecycleCubit extends Mock implements SystemLifecycleCubit {
  final _controller = StreamController<SystemLifecycleState>.broadcast();

  @override
  Stream<SystemLifecycleState> get stream => _controller.stream;

  SystemLifecycleState _state = SystemLifecycleState(
    SystemLifecycle.disconnected(),
  );

  @override
  SystemLifecycleState get state => _state;

  /// Holds [state], then notifies, as the cubit does.
  void emitState(SystemLifecycleState state) {
    _state = state;
    _controller.add(state);
  }

  void dispose() => _controller.close();
}

class MockProgramExecutionBloc extends Mock implements ProgramExecutionBloc {
  @override
  Stream<ProgramExecutionState> get stream => const Stream.empty();
}

/// Program-execution bloc mock with a controllable state stream, for driving
/// SceneManager's execution-cursor mapping.
class StreamingProgramExecutionBloc extends Mock
    implements ProgramExecutionBloc {
  final _controller = StreamController<ProgramExecutionState>.broadcast();

  @override
  Stream<ProgramExecutionState> get stream => _controller.stream;

  void emitState(ProgramExecutionState state) => _controller.add(state);

  void dispose() => _controller.close();
}

class MockZReferenceChainCubit extends Mock implements ZReferenceChainCubit {
  final _controller = StreamController<ZReferenceChainState>.broadcast();

  @override
  Stream<ZReferenceChainState> get stream => _controller.stream;

  @override
  ZReferenceChainState get state => const ZReferenceChainState();

  void emitState(ZReferenceChainState state) => _controller.add(state);

  void dispose() => _controller.close();
}

/// Recording mock for SceneRendererBackend — tracks updateCategory calls.
class RecordingBackend extends Mock implements CncSceneRendererBackend {
  final List<(String name, SceneCategory? category)> updateCategoryCalls = [];
  final List<(String name, List<(vm.Vector3, vm.Vector3)> endpoints)>
  endpointUpdateCalls = [];
  final List<(String name, double opacity)> opacityCalls = [];

  @override
  Future<void> updateCategory(String name, SceneCategory? category) async {
    updateCategoryCalls.add((name, category));
  }

  @override
  void updateLineEndpoints(
    String name,
    List<(vm.Vector3, vm.Vector3)> endpoints,
  ) {
    endpointUpdateCalls.add((name, endpoints));
  }

  @override
  void setCategoryOpacity(String name, double opacity) {
    opacityCalls.add((name, opacity));
  }
}

void main() {
  /// @spec §spec:scene-composition — SceneManager calls backend directly (no snapshot pipeline)
  group('SceneManager Direct Backend Calls', () {
    late SceneManager sceneManager;
    late MockRouteManagementCubit mockRouteManagementCubit;
    late MockMachineConfigurationCubit mockMachineConfigurationCubit;
    late MockMachineCoordinatesCubit mockMachineCoordinatesCubit;
    late MockSystemLifecycleCubit mockSystemLifecycleCubit;
    late MockCameraDirectorService mockCameraDirectorService;
    late MockGCodeProcessingService mockGCodeProcessingService;
    late MockZReferenceChainCubit mockZReferenceChainCubit;
    late RecordingBackend mockBackend;
    late InMemoryProfileRepository profiles;

    setUp(() async {
      profiles = InMemoryProfileRepository();
      mockRouteManagementCubit = MockRouteManagementCubit();
      mockMachineConfigurationCubit = MockMachineConfigurationCubit();
      mockMachineCoordinatesCubit = MockMachineCoordinatesCubit();
      mockSystemLifecycleCubit = MockSystemLifecycleCubit();
      mockCameraDirectorService = MockCameraDirectorService();
      mockGCodeProcessingService = MockGCodeProcessingService();
      mockZReferenceChainCubit = MockZReferenceChainCubit();
      mockBackend = RecordingBackend();

      sceneManager = SceneManager(
        cubitSceneContributors(
          routes: mockRouteManagementCubit,
          configuration: mockMachineConfigurationCubit,
          coordinates: mockMachineCoordinatesCubit,
          lifecycle: mockSystemLifecycleCubit,
          execution: MockProgramExecutionBloc(),
          zReferenceChain: mockZReferenceChainCubit,
          profiles: profiles,
        ),
        CubitSceneSnapshots(
          coordinates: mockMachineCoordinatesCubit,
          routes: mockRouteManagementCubit,
          lifecycle: mockSystemLifecycleCubit,
          execution: MockProgramExecutionBloc(),
          performance: MockScenePerformanceCubit(),
        ),
        mockCameraDirectorService,
        mockGCodeProcessingService,
        const FakeLabelTextResolver(),
      );
      // Routes draw only on an operational link.
      mockSystemLifecycleCubit.emitState(
        SystemLifecycleState(
          SystemLifecycle.operational(capabilities: {MachineCapability.canJog}),
        ),
      );

      // Wait for initial scene setup (Future.microtask in constructor)
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });

    tearDown(() {
      sceneManager.dispose();
      mockRouteManagementCubit.dispose();
      mockSystemLifecycleCubit.dispose();
      mockZReferenceChainCubit.dispose();
    });

    /// Takes the machine offline, so the idle model stands in for it.
    Future<void> disconnect() async {
      mockSystemLifecycleCubit.emitState(
        SystemLifecycleState(SystemLifecycle.disconnected()),
      );
      await Future<void>.delayed(Duration.zero);
    }

    test('registerBackend replays current categories to backend', () async {
      await disconnect();
      // Register the backend — should replay static + background categories
      sceneManager.registerBackend(mockBackend);

      // Allow async processing
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Should have received at least static and background categories
      final categoryNames = mockBackend.updateCategoryCalls
          .map((c) => c.$1)
          .toList();
      expect(categoryNames, contains('static'));
      expect(categoryNames, contains('background'));
    });

    /// @spec §spec:camera-front-bias — the profile's side reaches the scene and the camera
    test('the active profile\'s side rebuilds the model facing the operator '
        'and turns the camera to them', () async {
      registerFallbackValue(vm.Vector3.zero());
      await disconnect();
      sceneManager.registerBackend(mockBackend);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      mockBackend.updateCategoryCalls.clear();

      // A profile on the default side changes nothing.
      await profiles.addProfile(
        MachineProfile(id: 'bench', name: 'Bench', controllerAddress: 'a'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(mockBackend.updateCategoryCalls, isEmpty);
      expect(sceneManager.machineFront, MachineFront.negativeY);

      await profiles.addProfile(
        MachineProfile(
          id: 'mill',
          name: 'Mill',
          controllerAddress: 'b',
          machineFront: MachineFront.positiveY,
        ),
      );
      await profiles.setActiveProfile('mill');
      await Future<void>.delayed(Duration.zero);

      expect(sceneManager.machineFront, MachineFront.positiveY);
      final (name, category) = mockBackend.updateCategoryCalls.single;
      expect(name, 'background');
      final model = category!.elements.whereType<ModelElement>().single;
      expect(model.front, const SignedAxis(SpatialAxis.y));
      final front =
          verify(
                () => mockCameraDirectorService.setOperatorFront(captureAny()),
              ).captured.single
              as vm.Vector3;
      expect(front, vm.Vector3(0, 1, 0));
    });

    test('destinations the route owner offers draw the routes category', () {
      fakeAsync((async) {
        // Register backend first
        sceneManager.registerBackend(mockBackend);
        async.flushMicrotasks();

        // Provide machine position so routes pass hasMachinePosition guard
        sceneManager.updateMachinePosition(Point.xyz(0, 0, 0));
        async.flushMicrotasks();

        // Clear recorded calls from registration replay and position update
        mockBackend.updateCategoryCalls.clear();

        // Update destinations
        final destinations = [
          NamedDestination(
            id: 'dest-1',
            label: 'Test Destination',
            coordinates: Point.xyz(100.0, 200.0, 0.0),
          ),
        ];
        // The owner holds no route yet, so only the markers draw.
        when(() => mockRouteManagementCubit.currentRoutes).thenReturn(const {});
        mockRouteManagementCubit.emitState(
          RouteManagementLoaded(
            destinations: destinations,
            settings: const RouteSettings(),
          ),
        );
        async.flushMicrotasks();

        // Should have called updateCategory for 'routes'
        final routesCalls = mockBackend.updateCategoryCalls
            .where((c) => c.$1 == 'routes')
            .toList();
        expect(
          routesCalls,
          isNotEmpty,
          reason: 'offered destinations should call backend.updateCategory',
        );

        final category = routesCalls.first.$2;
        expect(category, isNotNull);
        expect(
          category!.elements.views.any((o) => o.kind == ElementKind.marker),
          isTrue,
        );
      });
    });

    test('a first machine position on an operational link builds the '
        'tool at once', () {
      fakeAsync((async) {
        // Register backend
        sceneManager.registerBackend(mockBackend);
        async.flushMicrotasks();

        // Clear recorded calls from registration
        mockBackend.updateCategoryCalls.clear();

        // The position arrives after the link became operational.
        sceneManager.updateMachinePosition(Point.xyz(10.0, 20.0, 5.0));
        async.flushMicrotasks();

        // The tool is built in the same turn, and nothing else is.
        expect(mockBackend.updateCategoryCalls.map((call) => call.$1), [
          CncSceneDescription.toolCategoryName,
        ]);
      });
    });

    test('position-only change does NOT call backend.updateCategory', () {
      fakeAsync((async) {
        // Register backend and connect machine
        sceneManager.registerBackend(mockBackend);
        async.flushMicrotasks();
        sceneManager.updateMachinePosition(Point.xyz(10.0, 20.0, 5.0));
        async.flushMicrotasks();

        // Clear recorded calls
        mockBackend.updateCategoryCalls.clear();

        // Position-only update (still connected)
        sceneManager.updateMachinePosition(Point.xyz(15.0, 25.0, 7.0));
        async.flushMicrotasks();

        // Should NOT have any() new backend calls
        expect(mockBackend.updateCategoryCalls, isEmpty);
      });
    });

    test(
      'route cubit emission with empty destinations does NOT trigger routes update',
      () async {
        // Register backend
        sceneManager.registerBackend(mockBackend);
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // Clear recorded calls
        mockBackend.updateCategoryCalls.clear();

        // Emit routes with empty destinations
        mockRouteManagementCubit.emitRoutes({
          'dest-1': ClearanceRoute.withClearance(
            Point.xyz(0.0, 0.0, 0.0),
            Point.xyz(100.0, 200.0, 0.0),
            5.0,
          ),
        }, const []);

        await Future<void>.delayed(const Duration(milliseconds: 50));

        // Route cubit emission stores routes but does NOT call backend
        // because destinations list is empty
        final routesCalls = mockBackend.updateCategoryCalls
            .where((c) => c.$1 == 'routes')
            .toList();
        expect(
          routesCalls,
          isEmpty,
          reason:
              'Route cubit emission should not trigger routes update when destinations are empty',
        );
      },
    );

    /// @spec §spec:clearance-route-optimization — Route state carries merged destinations from controller + profile
    test('route cubit emission with destinations triggers routes update', () {
      fakeAsync((async) {
        // Register backend
        sceneManager.registerBackend(mockBackend);
        async.flushMicrotasks();

        // Clear recorded calls from registration
        mockBackend.updateCategoryCalls.clear();

        final destination = NamedDestination(
          id: 'dest-1',
          label: 'Test Destination',
          coordinates: Point.xyz(100.0, 200.0, 0.0),
        );

        // Emit routes with destinations (route management merges them)
        mockRouteManagementCubit.emitRoutes(
          {
            'dest-1': ClearanceRoute.withClearance(
              Point.xyz(0.0, 0.0, 0.0),
              Point.xyz(100.0, 200.0, 0.0),
              5.0,
            ),
          },
          [destination],
        );

        async.flushMicrotasks();

        // Should have triggered a routes category update
        final routesCalls = mockBackend.updateCategoryCalls
            .where((c) => c.$1 == 'routes')
            .toList();
        expect(
          routesCalls,
          hasLength(1),
          reason:
              'Route cubit emission should trigger routes update '
              'when destinations are provided',
        );
      });
    });

    /// @spec §spec:clearance-route-optimization — Route segments = 3 + 2*blendSlotCount for basic route
    test(
      'route segments have correct count for basic route (3 fixed slots)',
      () {
        fakeAsync((async) {
          sceneManager.registerBackend(mockBackend);
          async.flushMicrotasks();

          final destination = NamedDestination(
            id: 'dest-1',
            label: 'Test Destination',
            coordinates: Point.xyz(-100.0, -200.0, -30.0),
          );
          // Route with 3 structural segments (blendSlotCount=0)
          final route = ClearanceRoute.withClearance(
            Point.xyz(-50.0, -100.0, -40.0),
            Point.xyz(-100.0, -200.0, -30.0),
            0.0, // traversalZ
          );

          mockRouteManagementCubit.emitRoutes({'dest-1': route}, [destination]);
          async.flushMicrotasks();

          // Find the routes category update with routeSegments
          final routesCalls = mockBackend.updateCategoryCalls
              .where((c) => c.$1 == 'routes' && c.$2?.routeSegments != null)
              .toList();
          expect(
            routesCalls,
            isNotEmpty,
            reason: 'Should have a routes update with routeSegments',
          );

          final segments = routesCalls.last.$2!.routeSegments!.segments;
          // Basic route: 3 structural slots, 0 blend slots
          expect(segments, hasLength(3));
          // Segments carry only identity, start and end — no role
          expect(segments[0].id, equals('route_dest-1_seg_0'));
          expect(segments[2].id, equals('route_dest-1_seg_2'));
        });
      },
    );

    /// @spec §spec:clearance-route-optimization — Zero-length lift slot still present (fixed-count model)
    test('zero-length lift slot still counted when mPos.z ≈ traversalZ', () {
      fakeAsync((async) {
        sceneManager.registerBackend(mockBackend);
        async.flushMicrotasks();

        final destination = NamedDestination(
          id: 'dest-1',
          label: 'Test Destination',
          coordinates: Point.xyz(-100.0, -200.0, -30.0),
        );
        // Start at Z=0 (same as traversalZ) → lift is zero-length
        final route = ClearanceRoute.withClearance(
          Point.xyz(-50.0, -100.0, 0.0),
          Point.xyz(-100.0, -200.0, -30.0),
          0.0, // traversalZ
        );

        mockRouteManagementCubit.emitRoutes({'dest-1': route}, [destination]);
        async.flushMicrotasks();

        final routesCalls = mockBackend.updateCategoryCalls
            .where((c) => c.$1 == 'routes' && c.$2?.routeSegments != null)
            .toList();
        expect(routesCalls, isNotEmpty);

        final segments = routesCalls.last.$2!.routeSegments!.segments;
        // Fixed-count model: always 3 slots even when lift is zero-length
        expect(segments, hasLength(3));
      });
    });

    /// @spec §spec:z-axis-reference-chain — ZReferenceChainCubit drives effective envelope in scene
    test(
      'ZReferenceChainCubit emission updates effective envelope in machine category',
      () {
        fakeAsync((async) {
          sceneManager.registerBackend(mockBackend);
          async.flushMicrotasks();

          // Provide a work envelope so the effective envelope can render
          sceneManager.updateWorkEnvelope(
            WorkEnvelope(
              bounds: BoundingBox(
                minBounds: vm.Vector3(-500, -500, -200),
                maxBounds: vm.Vector3(0, 0, 0),
              ),
            ),
          );
          async.flushMicrotasks();

          // Clear recorded calls
          mockBackend.updateCategoryCalls.clear();

          // Emit effective envelope from ZReferenceChainCubit
          final ee = EffectiveEnvelope.fromWcoAndMachineZ(
            wcoZ: -50.0,
            machineZMin: -200.0,
            machineZMax: 0.0,
          );
          mockZReferenceChainCubit.emitState(
            ZReferenceChainState(effectiveEnvelope: ee),
          );
          async.flushMicrotasks();

          // Should have triggered a machine category update containing
          // effective envelope objects.
          final machineCalls = mockBackend.updateCategoryCalls
              .where((c) => c.$1 == 'machine')
              .toList();
          expect(
            machineCalls,
            isNotEmpty,
            reason:
                'ZReferenceChainCubit emission should rebuild machine category',
          );
        });
      },
    );

    /// @spec §spec:z-axis-reference-chain — Clearing effective envelope removes it from scene
    test('ZReferenceChainCubit clearing envelope removes it from scene', () {
      fakeAsync((async) {
        sceneManager.registerBackend(mockBackend);
        async.flushMicrotasks();

        // Set effective envelope first
        sceneManager.updateEffectiveEnvelope(
          EffectiveEnvelope.fromWcoAndMachineZ(
            wcoZ: -50.0,
            machineZMin: -200.0,
            machineZMax: 0.0,
          ),
        );
        async.flushMicrotasks();
        mockBackend.updateCategoryCalls.clear();

        // Cubit emits state with null envelope (disconnect)
        mockZReferenceChainCubit.emitState(const ZReferenceChainState());
        async.flushMicrotasks();

        // Should have triggered machine category update
        final machineCalls = mockBackend.updateCategoryCalls
            .where((c) => c.$1 == 'machine')
            .toList();
        expect(
          machineCalls,
          isNotEmpty,
          reason: 'Clearing effective envelope should rebuild machine category',
        );
      });
    });

    /// @spec §spec:route-management — canJog transition uses lightweight dimming, not full rebuild
    test('canJog transition sets the routes opacity, not updateCategory', () {
      fakeAsync((async) {
        sceneManager.registerBackend(mockBackend);
        async.flushMicrotasks();

        // Transition to operational with canJog
        mockSystemLifecycleCubit.emitState(
          SystemLifecycleState(
            SystemLifecycle.operational(
              capabilities: {MachineCapability.canJog},
            ),
          ),
        );
        async.flushMicrotasks();

        // Clear all tracking
        mockBackend.updateCategoryCalls.clear();
        mockBackend.opacityCalls.clear();

        // canJog removed → lightweight dimming, no full rebuild
        mockSystemLifecycleCubit.emitState(
          SystemLifecycleState(SystemLifecycle.operational()),
        );
        async.flushMicrotasks();

        // No full routes category rebuild
        final routesCalls = mockBackend.updateCategoryCalls
            .where((c) => c.$1 == 'routes')
            .toList();
        expect(
          routesCalls,
          isEmpty,
          reason: 'canJog transition should not trigger full route rebuild',
        );

        // Lightweight dimming update called
        expect(
          mockBackend.opacityCalls,
          equals([('routes', CncLayoutConstants.dimmedRouteOpacity)]),
          reason: 'canJog lost → routes should dim',
        );

        // Restore canJog
        mockBackend.opacityCalls.clear();
        mockSystemLifecycleCubit.emitState(
          SystemLifecycleState(
            SystemLifecycle.operational(
              capabilities: {MachineCapability.canJog},
            ),
          ),
        );
        async.flushMicrotasks();

        expect(
          mockBackend.opacityCalls,
          equals([('routes', 1.0)]),
          reason: 'canJog restored → routes should undim',
        );
      });
    });

    /// Position-only route change uses lightweight endpoint update
    test('position-only route change updates the routes line endpoints', () {
      fakeAsync((async) {
        sceneManager.registerBackend(mockBackend);
        async.flushMicrotasks();

        final destination = NamedDestination(
          id: 'dest-1',
          label: 'Test Destination',
          coordinates: Point.xyz(100.0, 200.0, 0.0),
        );
        // First emission: structural change → full updateCategory
        mockRouteManagementCubit.emitRoutes(
          {
            'dest-1': ClearanceRoute.withClearance(
              Point.xyz(0.0, 0.0, 0.0),
              Point.xyz(100.0, 200.0, 0.0),
              5.0,
            ),
          },
          [destination],
        );
        async.flushMicrotasks();

        // Clear tracking
        mockBackend.updateCategoryCalls.clear();
        mockBackend.endpointUpdateCalls.clear();

        // Second emission: same structure, same destinations (value-equal),
        // different mPos → endpoint update only
        mockRouteManagementCubit.emitRoutes(
          {
            'dest-1': ClearanceRoute.withClearance(
              Point.xyz(5.0, 5.0, 0.0),
              Point.xyz(100.0, 200.0, 0.0),
              5.0,
            ),
          },
          [destination],
        );
        async.flushMicrotasks();

        // No full routes category update
        final routesCalls = mockBackend.updateCategoryCalls
            .where((c) => c.$1 == 'routes')
            .toList();
        expect(
          routesCalls,
          isEmpty,
          reason: 'Position-only change should not trigger full update',
        );

        // But endpoint update was called
        expect(
          mockBackend.endpointUpdateCalls,
          hasLength(1),
          reason: 'Position-only change should use endpoint update',
        );
        final (name, endpoints) = mockBackend.endpointUpdateCalls.single;
        expect(name, 'routes');
        expect(
          endpoints.first.$1,
          vm.Vector3(5, 5, 0),
          reason: 'The first segment starts at the machine position',
        );
      });
    });

    /// @spec §spec:route-management — routes built while jogging is unavailable draw dimmed
    test('a routes category built without canJog carries the dimmed '
        'opacity', () {
      fakeAsync((async) {
        sceneManager.registerBackend(mockBackend);
        mockSystemLifecycleCubit.emitState(
          SystemLifecycleState(SystemLifecycle.operational()),
        );
        async.flushMicrotasks();
        final destination = NamedDestination(
          id: 'dest-1',
          label: 'Test Destination',
          coordinates: Point.xyz(100.0, 200.0, 0.0),
        );
        mockRouteManagementCubit.emitRoutes(
          {
            'dest-1': ClearanceRoute.withClearance(
              Point.xyz(0.0, 0.0, 0.0),
              Point.xyz(100.0, 200.0, 0.0),
              5.0,
            ),
          },
          [destination],
        );
        async.flushMicrotasks();

        final routes = mockBackend.updateCategoryCalls
            .where((c) => c.$1 == 'routes' && c.$2 != null)
            .last
            .$2!;
        expect(_routeOpacityOf(routes), CncLayoutConstants.dimmedRouteOpacity);
      });
    });
  });

  /// @spec §spec:route-management — the route cubit's state holds no
  /// geometry, and an emission while no position is held leaves the
  /// preview drawn
  test('a drive-refusal change with no position held leaves the drawn '
      'routes in place', () {
    final routes = MockRouteManagementCubit();
    final lifecycle = MockSystemLifecycleCubit();
    final zChain = MockZReferenceChainCubit();
    final coordinates = MockMachineCoordinatesCubit();
    final backend = RecordingBackend();
    final destination = NamedDestination(
      id: 'dest-1',
      label: 'Test Destination',
      coordinates: Point.xyz(100.0, 200.0, 0.0),
    );
    final route = ClearanceRoute.withClearance(
      Point.xyz(0.0, 0.0, 0.0),
      Point.xyz(100.0, 200.0, 0.0),
      5.0,
    );
    fakeAsync((async) {
      final scene = SceneManager(
        cubitSceneContributors(
          routes: routes,
          configuration: MockMachineConfigurationCubit(),
          coordinates: coordinates,
          lifecycle: lifecycle,
          execution: MockProgramExecutionBloc(),
          zReferenceChain: zChain,
        ),
        CubitSceneSnapshots(
          coordinates: coordinates,
          routes: routes,
          lifecycle: lifecycle,
          execution: MockProgramExecutionBloc(),
          performance: MockScenePerformanceCubit(),
        ),
        MockCameraDirectorService(),
        MockGCodeProcessingService(),
        const FakeLabelTextResolver(),
      );
      lifecycle.emitState(
        SystemLifecycleState(
          SystemLifecycle.operational(capabilities: {MachineCapability.canJog}),
        ),
      );
      async.flushMicrotasks();
      scene.registerBackend(backend);
      async.flushMicrotasks();

      routes.emitRoutes({'dest-1': route}, [destination]);
      async.flushMicrotasks();
      final drawn =
          scene.sceneDescription.routesCategory?.routeSegments?.segments;
      expect(drawn, isNotEmpty);

      // The machine position is no longer held, so the owner builds no
      // route, and a drive-refusal change emits its state.
      when(() => routes.currentRoutes).thenReturn(const {});
      routes.emitState(
        RouteManagementLoaded(
          destinations: [destination],
          settings: const RouteSettings(),
          driveRefusal: RouteDriveRefusal.driving,
        ),
      );
      async.flushMicrotasks();

      final shown =
          scene.sceneDescription.routesCategory?.routeSegments?.segments;
      expect(shown, hasLength(drawn!.length));

      scene.dispose();
      routes.dispose();
      lifecycle.dispose();
      zChain.dispose();
    });
  });

  /// @spec §spec:linuxcnc-program-execution — the aborting phase keeps the
  /// 3D visualizer tracking. The interpreter faulted, but committed motion is
  /// still draining; the cursor and look-ahead must advance to the resting
  /// line rather than freezing (the regression this fixes).
  group('SceneManager aborting-phase cursor tracking', () {
    late SceneManager sceneManager;
    late StreamingProgramExecutionBloc execBloc;
    late MockRouteManagementCubit mockRouteManagementCubit;
    late MockMachineConfigurationCubit mockMachineConfigurationCubit;
    late MockMachineCoordinatesCubit mockMachineCoordinatesCubit;
    late MockSystemLifecycleCubit mockSystemLifecycleCubit;
    late MockCameraDirectorService mockCameraDirectorService;
    late MockGCodeProcessingService mockGCodeProcessingService;
    late MockZReferenceChainCubit mockZReferenceChainCubit;

    // Ten motion commands, one per line index.
    final commandToMotionIndex = {for (var i = 0; i < 10; i++) i: i};
    const totalMotionCommands = 10;

    final testFile = GCodeFile(
      filename: 'abort.nc',
      content: 'G0 X0\n',
      lineCount: 10,
    );

    ProgramExecutionRunning running(int? line) => ProgramExecutionRunning(
      programFile: testFile,
      totalCommands: 10,
      commandsSent: 0,
      commandsAcknowledged: 0,
      startTime: DateTime(2026),
      lastUpdate: DateTime(2026),
      currentLineIndex: line,
      commandToMotionIndex: commandToMotionIndex,
      totalMotionCommands: totalMotionCommands,
    );

    ProgramExecutionAborting aborting(int? line) => ProgramExecutionAborting(
      programFile: testFile,
      startTime: DateTime(2026),
      currentLineIndex: line,
      readFrontierLineIndex: 9,
      controllerMessage: 'fault',
      commandToMotionIndex: commandToMotionIndex,
      totalMotionCommands: totalMotionCommands,
    );

    setUp(() async {
      execBloc = StreamingProgramExecutionBloc();
      mockRouteManagementCubit = MockRouteManagementCubit();
      mockMachineConfigurationCubit = MockMachineConfigurationCubit();
      mockMachineCoordinatesCubit = MockMachineCoordinatesCubit();
      mockSystemLifecycleCubit = MockSystemLifecycleCubit();
      mockCameraDirectorService = MockCameraDirectorService();
      mockGCodeProcessingService = MockGCodeProcessingService();
      mockZReferenceChainCubit = MockZReferenceChainCubit();

      sceneManager = SceneManager(
        cubitSceneContributors(
          routes: mockRouteManagementCubit,
          configuration: mockMachineConfigurationCubit,
          coordinates: mockMachineCoordinatesCubit,
          lifecycle: mockSystemLifecycleCubit,
          execution: execBloc,
          zReferenceChain: mockZReferenceChainCubit,
        ),
        CubitSceneSnapshots(
          coordinates: mockMachineCoordinatesCubit,
          routes: mockRouteManagementCubit,
          lifecycle: mockSystemLifecycleCubit,
          execution: execBloc,
          performance: MockScenePerformanceCubit(),
        ),
        mockCameraDirectorService,
        mockGCodeProcessingService,
        const FakeLabelTextResolver(),
      );

      await Future<void>.delayed(const Duration(milliseconds: 50));
    });

    tearDown(() {
      sceneManager.dispose();
      execBloc.dispose();
      mockRouteManagementCubit.dispose();
      mockSystemLifecycleCubit.dispose();
      mockZReferenceChainCubit.dispose();
    });

    test(
      'aborting phase maps cursor and look-ahead identically to Running',
      () async {
        execBloc.emitState(running(2));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final runCursor = sceneManager.toolpathProgress.cursor;
        final runLookahead = sceneManager.toolpathProgress.windowEnd;

        execBloc.emitState(aborting(2));
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // (2 + 1) / 10 = 0.3 — a live, non-null cursor (not frozen).
        expect(sceneManager.toolpathProgress.cursor, closeTo(0.3, 1e-9));
        // Aborting is treated exactly like Running for cursor and look-ahead.
        expect(sceneManager.toolpathProgress.cursor, runCursor);
        expect(sceneManager.toolpathProgress.windowEnd, runLookahead);
      },
    );

    test('cursor advances through the drain instead of freezing', () async {
      // Run reaches line 2, then the interpreter faults — but motion keeps
      // draining, carrying the executing line on to 6.
      execBloc.emitState(running(2));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final atFault = sceneManager.toolpathProgress.cursor;

      execBloc.emitState(aborting(2));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      execBloc.emitState(aborting(6));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final atRest = sceneManager.toolpathProgress.cursor;

      expect(atFault, closeTo(0.3, 1e-9));
      // (6 + 1) / 10 = 0.7 — the cursor tracked the drain forward.
      expect(atRest, closeTo(0.7, 1e-9));
      expect(atRest, greaterThan(atFault!));
    });

    /// @spec §spec:work-envelope-protection — the cursor indexes the moves
    /// the parse makes, so on CAM output it follows each bare axis line.
    test('on a CAM-style modal program the cursor follows each line', () async {
      const content = 'G1 X0 Y0 F500\nX60\nY60\nG1 F200\nZ5';
      final index = motionIndexByFileLine(
        GCodeParser().parseString(content),
        content.split('\n').length,
      );
      final camFile = GCodeFile(filename: 'cam.nc', content: content);

      final progress = <double?>[];
      for (var line = 0; line < 5; line++) {
        execBloc.emitState(
          ProgramExecutionRunning(
            programFile: camFile,
            totalCommands: 5,
            commandsSent: 0,
            commandsAcknowledged: 0,
            startTime: DateTime(2026),
            lastUpdate: DateTime(2026),
            currentLineIndex: line,
            commandToMotionIndex: index.byFileLine,
            totalMotionCommands: index.totalMotionCommands,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        progress.add(sceneManager.toolpathProgress.cursor);
      }

      // Four moves: lines 0, 1, 2 and 4. Line 3 sets a feed only.
      expect(progress, [
        closeTo(1 / 4, 1e-9),
        closeTo(2 / 4, 1e-9),
        closeTo(3 / 4, 1e-9),
        closeTo(3 / 4, 1e-9),
        closeTo(4 / 4, 1e-9),
      ]);
    });
  });
}

/// The opacity the routes category [routes] draws its route lines at.
double _routeOpacityOf(SceneCategory routes) => routes.routeSegments!.opacity;
