import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class MockMachineCoordinatesCubit extends Mock
    implements MachineCoordinatesCubit {}

class MockMachineConfigurationCubit extends Mock
    implements MachineConfigurationCubit {}

class MockProfileRepository extends Mock implements ProfileRepository {}

class MockFixtureTableCubit extends Mock implements FixtureTableCubit {}

/// A jogging bloc whose jog rule lets a jog start, so a drive is refused
/// only by what a test sets up.
class _JogAvailable extends Fake implements JoggingBloc {
  @override
  bool get jogAvailable => true;

  @override
  Stream<bool> get jogAvailableChanges => const Stream.empty();
}

class MockSystemLifecycleCubit extends Mock implements SystemLifecycleCubit {}

void main() {
  group('RouteManagementCubit', () {
    late RouteManagementCubit routeManagementCubit;
    late MockMachineCoordinatesCubit mockMachineCoordinatesCubit;
    late MockMachineConfigurationCubit mockMachineConfigurationCubit;
    late MockProfileRepository mockProfileRepository;
    late MockFixtureTableCubit mockFixtureTableCubit;
    late MockSystemLifecycleCubit mockLifecycleCubit;
    late StreamController<MachineCoordinatesState> machineCoordinatesController;
    late StreamController<MachineConfigurationState>
    machineConfigurationController;
    late StreamController<MachineProfile?> activeProfileController;
    late StreamController<FixtureTableState> fixtureTableController;
    late StreamController<SystemLifecycleState> lifecycleController;

    /// The active profile the repository holds.
    MachineProfile? activeProfile;

    /// Reports [profile] the way the repository does: it holds the profile
    /// before its stream delivers it.
    void reportProfile(MachineProfile? profile) {
      activeProfile = profile;
      activeProfileController.add(profile);
    }

    setUp(() {
      activeProfile = null;
      mockMachineCoordinatesCubit = MockMachineCoordinatesCubit();
      mockMachineConfigurationCubit = MockMachineConfigurationCubit();
      mockProfileRepository = MockProfileRepository();
      mockFixtureTableCubit = MockFixtureTableCubit();
      mockLifecycleCubit = MockSystemLifecycleCubit();

      machineCoordinatesController =
          StreamController<MachineCoordinatesState>();
      machineConfigurationController =
          StreamController<MachineConfigurationState>();
      activeProfileController = StreamController<MachineProfile?>();
      fixtureTableController = StreamController<FixtureTableState>();
      lifecycleController = StreamController<SystemLifecycleState>();

      when(
        () => mockMachineCoordinatesCubit.stream,
      ).thenAnswer((_) => machineCoordinatesController.stream);
      when(
        () => mockMachineConfigurationCubit.stream,
      ).thenAnswer((_) => machineConfigurationController.stream);
      when(
        () => mockProfileRepository.activeProfileStream,
      ).thenAnswer((_) => activeProfileController.stream);
      when(
        () => mockFixtureTableCubit.stream,
      ).thenAnswer((_) => fixtureTableController.stream);
      when(
        () => mockProfileRepository.activeProfile,
      ).thenAnswer((_) => activeProfile);

      // Set up initial states
      when(
        () => mockMachineCoordinatesCubit.state,
      ).thenReturn(const MachineCoordinatesInitial());
      when(
        () => mockMachineConfigurationCubit.state,
      ).thenReturn(const MachineConfigurationInitial());
      when(() => mockFixtureTableCubit.state).thenReturn(FixtureTableState());
      when(() => mockLifecycleCubit.state).thenReturn(
        SystemLifecycleState(
          SystemLifecycle.operational(
            capabilities: const {
              MachineCapability.canJog,
              MachineCapability.canRunProgram,
              MachineCapability.canMdi,
              MachineCapability.canHome,
              MachineCapability.canOverrideFeed,
              MachineCapability.canOverrideRapid,
              MachineCapability.canOverrideSpindle,
            },
          ),
        ),
      );
      when(
        () => mockLifecycleCubit.stream,
      ).thenAnswer((_) => lifecycleController.stream);

      routeManagementCubit = RouteManagementCubit(
        machineCoordinatesCubit: mockMachineCoordinatesCubit,
        machineConfigurationCubit: mockMachineConfigurationCubit,
        profileRepository: mockProfileRepository,
        fixtureTableCubit: mockFixtureTableCubit,
        systemLifecycleCubit: mockLifecycleCubit,
        joggingBloc: _JogAvailable(),
        routeBuilder: const DefaultRouteBuilder(),
        eventJournal: EventJournal(),
      );
    });

    tearDown(() {
      machineCoordinatesController.close();
      machineConfigurationController.close();
      activeProfileController.close();
      fixtureTableController.close();
      lifecycleController.close();
      routeManagementCubit.close();
    });

    test('initial state is RouteManagementInitial', () {
      expect(routeManagementCubit.state, isA<RouteManagementInitial>());
    });

    group('route calculation', () {
      final testMachinePosition = Point.xyz(10.0, 10.0, 5.0);
      final testDestinations = [
        NamedDestination(
          id: 'dest1',
          label: 'Destination 1',
          coordinates: Point.xyz(20.0, 20.0, 5.0),
        ),
        NamedDestination(
          id: 'dest2',
          label: 'Destination 2',
          coordinates: Point.xyz(30.0, 30.0, 5.0),
        ),
      ];

      final testProfile = MachineProfile(
        id: 'profile1',
        name: 'Test Profile',
        controllerAddress: '192.168.1.100',
        namedDestinations: testDestinations,
      );

      blocTest<RouteManagementCubit, RouteManagementState>(
        'calculates routes when machine position and destinations are available',
        build: () => routeManagementCubit,
        act: (cubit) async {
          // Set machine coordinates mock state first
          when(() => mockMachineCoordinatesCubit.state).thenReturn(
            MachineCoordinatesUpdated(
              workPosition: testMachinePosition,
              machinePosition: testMachinePosition,
              workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
            ),
          );

          // Emit destinations via profile stream — triggers recalculation
          // with the already-set machine coordinates state
          reportProfile(testProfile);
        },
        expect: () => [
          isA<RouteManagementLoaded>()
              .having(
                (state) => state.routedDestinationIds.length,
                'routed destinations',
                equals(2),
              )
              .having(
                (state) => state.destinations.length,
                'destinations',
                equals(2),
              ),
        ],
      );

      /// Cubit recalculates routes internally on mPos change but does not
      /// emit — position-only changes are silent.
      blocTest<RouteManagementCubit, RouteManagementState>(
        'does not emit on position-only change but updates currentRoutes',
        build: () => routeManagementCubit,
        act: (cubit) async {
          // Set up machine coordinates state
          when(() => mockMachineCoordinatesCubit.state).thenReturn(
            MachineCoordinatesUpdated(
              workPosition: testMachinePosition,
              machinePosition: testMachinePosition,
              workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
            ),
          );

          // Emit destinations via profile stream — triggers initial calculation
          reportProfile(testProfile);

          await Future<void>.delayed(Duration.zero);

          // Change machine position — should NOT trigger a new emission
          final newPosition = Point.xyz(50.0, 50.0, 10.0);
          when(() => mockMachineCoordinatesCubit.state).thenReturn(
            MachineCoordinatesUpdated(
              workPosition: newPosition,
              machinePosition: newPosition,
              workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
            ),
          );

          machineCoordinatesController.add(
            MachineCoordinatesUpdated(
              workPosition: newPosition,
              machinePosition: newPosition,
              workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
            ),
          );

          await Future<void>.delayed(Duration.zero);

          // currentRoutes should reflect the new position
          expect(cubit.currentRoutes.length, equals(2));
        },
        expect: () => [
          // Only one emission from the profile/destination change
          isA<RouteManagementLoaded>().having(
            (s) => s.routedDestinationIds.length,
            'routed destinations',
            equals(2),
          ),
        ],
      );

      /// @spec §spec:memoized-derivations — a reader of the routes learns
      /// of each result built again, with no list of the inputs to keep
      test('announces routes built again on a position report, and not on '
          'a report that changes no input', () async {
        final cubit = routeManagementCubit;
        var announced = 0;
        final sub = cubit.routesRebuilt.listen((_) => announced++);
        addTearDown(sub.cancel);
        MachineCoordinatesUpdated at(Point position) =>
            MachineCoordinatesUpdated(
              workPosition: position,
              machinePosition: position,
              workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
            );
        when(
          () => mockMachineCoordinatesCubit.state,
        ).thenReturn(at(testMachinePosition));
        reportProfile(testProfile);
        await Future<void>.delayed(Duration.zero);
        final first = announced;
        expect(first, greaterThan(0));

        final moved = at(Point.xyz(50.0, 50.0, 10.0));
        when(() => mockMachineCoordinatesCubit.state).thenReturn(moved);
        machineCoordinatesController.add(moved);
        await Future<void>.delayed(Duration.zero);
        expect(announced, first + 1);

        // The same position again: the routes read the same inputs.
        machineCoordinatesController.add(moved);
        await Future<void>.delayed(Duration.zero);
        expect(announced, first + 1);
      });

      blocTest<RouteManagementCubit, RouteManagementState>(
        'does not emit when routes have not actually changed',
        build: () => routeManagementCubit,
        act: (cubit) async {
          // Set up machine coordinates state
          when(() => mockMachineCoordinatesCubit.state).thenReturn(
            MachineCoordinatesUpdated(
              workPosition: testMachinePosition,
              machinePosition: testMachinePosition,
              workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
            ),
          );

          // Emit destinations via profile stream
          reportProfile(testProfile);

          await Future<void>.delayed(Duration.zero);

          // Trigger same machine coordinates — should not emit again
          machineCoordinatesController.add(
            MachineCoordinatesUpdated(
              workPosition: testMachinePosition,
              machinePosition: testMachinePosition,
              workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
            ),
          );

          await Future<void>.delayed(Duration.zero);

          // Same again — still should not emit
          machineCoordinatesController.add(
            MachineCoordinatesUpdated(
              workPosition: testMachinePosition,
              machinePosition: testMachinePosition,
              workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
            ),
          );
        },
        expect: () => [
          isA<RouteManagementLoaded>().having(
            (s) => s.routedDestinationIds.length,
            'routed destinations',
            equals(2),
          ), // Only one emission from profile stream
        ],
      );

      blocTest<RouteManagementCubit, RouteManagementState>(
        'handles empty destinations list',
        build: () => routeManagementCubit,
        act: (cubit) async {
          when(() => mockMachineCoordinatesCubit.state).thenReturn(
            MachineCoordinatesUpdated(
              workPosition: testMachinePosition,
              machinePosition: testMachinePosition,
              workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
            ),
          );

          // Emit profile with empty destinations
          reportProfile(testProfile.copyWith(namedDestinations: []));
        },
        expect: () => [
          isA<RouteManagementLoaded>()
              .having(
                (state) => state.routedDestinationIds.length,
                'routed destinations',
                equals(0),
              )
              .having(
                (state) => state.destinations.length,
                'destinations',
                equals(0),
              ),
        ],
      );

      blocTest<RouteManagementCubit, RouteManagementState>(
        'handles null machine position',
        build: () => routeManagementCubit,
        act: (cubit) async {
          when(
            () => mockMachineCoordinatesCubit.state,
          ).thenReturn(const MachineCoordinatesInitial());

          // Emit profile — machine position is null, so cubit stays in initial state
          reportProfile(testProfile);
        },
        expect: () => <RouteManagementState>[
          // null machine position → emits RouteManagementInitial, same as current
          // state → bloc deduplicates, no emission
        ],
      );
    });

    group('error handling', () {
      blocTest<RouteManagementCubit, RouteManagementState>(
        'handles NaN coordinates gracefully',
        build: () => routeManagementCubit,
        act: (cubit) async {
          when(() => mockMachineCoordinatesCubit.state).thenReturn(
            MachineCoordinatesUpdated(
              workPosition: Point.xyz(double.nan, double.nan, double.nan),
              machinePosition: Point.xyz(double.nan, double.nan, double.nan),
              workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
            ),
          );

          // Emit profile with destination
          reportProfile(
            MachineProfile(
              id: 'profile1',
              name: 'Test Profile',
              controllerAddress: '192.168.1.100',
              namedDestinations: [
                NamedDestination(
                  id: 'dest1',
                  label: 'Test Destination',
                  coordinates: Point.xyz(20.0, 20.0, 5.0),
                ),
              ],
            ),
          );
        },
        expect: () => [
          // NaN coordinates don't throw — route calculation returns empty map
          isA<RouteManagementLoaded>().having(
            (state) => state.routedDestinationIds,
            'routed destinations',
            isEmpty,
          ),
        ],
      );
    });

    /// @spec §spec:clearance-route-optimization — Profile settings wire into route generation
    group('profile settings integration', () {
      final testMachinePosition = Point.xyz(10.0, 10.0, 5.0);
      final testDestination = NamedDestination(
        id: 'dest1',
        label: 'Destination 1',
        coordinates: Point.xyz(100.0, 100.0, -20.0),
      );

      final machineConfig = MachineConfiguration(
        settings: {
          110: const ConfigurationEntry(index: 110, value: '5000.0'),
          111: const ConfigurationEntry(index: 111, value: '5000.0'),
          112: const ConfigurationEntry(index: 112, value: '3000.0'),
          120: const ConfigurationEntry(index: 120, value: '2000.0'),
          121: const ConfigurationEntry(index: 121, value: '2000.0'),
          122: const ConfigurationEntry(index: 122, value: '500.0'),
          130: const ConfigurationEntry(index: 130, value: '300.0'),
          131: const ConfigurationEntry(index: 131, value: '300.0'),
          132: const ConfigurationEntry(index: 132, value: '100.0'),
        },
        isComplete: true,
        firmwareVersion: 'grblHAL 1.1',
      );

      blocTest<RouteManagementCubit, RouteManagementState>(
        'derives traversalZ from work envelope top surface',
        build: () => routeManagementCubit,
        act: (cubit) async {
          when(() => mockMachineCoordinatesCubit.state).thenReturn(
            MachineCoordinatesUpdated(
              workPosition: testMachinePosition,
              machinePosition: testMachinePosition,
              workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
            ),
          );

          // Machine config with Z max travel = 100mm → envelope Z range [-100, 0]
          // traversalZ should be maxBounds.z = 0.0
          when(() => mockMachineConfigurationCubit.state).thenReturn(
            MachineConfigurationUpdated(configuration: machineConfig),
          );
          machineConfigurationController.add(
            MachineConfigurationUpdated(configuration: machineConfig),
          );

          await Future<void>.delayed(Duration.zero);

          // Profile with custom clearance height offset of 15mm
          reportProfile(
            MachineProfile(
              id: 'profile1',
              name: 'Test Profile',
              controllerAddress: '192.168.1.100',
              namedDestinations: [testDestination],
              clearanceHeightOffset: 15.0,
            ),
          );
        },
        expect: () => [
          // First emission from machine config (no destinations yet)
          isA<RouteManagementLoaded>().having(
            (s) => s.routedDestinationIds,
            'routed destinations',
            isEmpty,
          ),
          // Second emission: traversalZ from envelope top (0.0),
          // clearanceFloor = traversalZ - offset = 0.0 - 15.0 = -15.0
          isA<RouteManagementLoaded>()
              .having(
                (s) => s.settings.traversalZ,
                'traversalZ from envelope top',
                equals(0.0),
              )
              .having(
                (s) => s.settings.clearanceFloor,
                'clearanceFloor = traversalZ - offset',
                equals(-15.0),
              ),
        ],
      );

      /// @spec §spec:clearance-route-optimization — Default settings when no machine config available
      blocTest<RouteManagementCubit, RouteManagementState>(
        'uses default traversalZ=0 and clearanceFloor=-5 without machine config',
        build: () => routeManagementCubit,
        act: (cubit) async {
          when(() => mockMachineCoordinatesCubit.state).thenReturn(
            MachineCoordinatesUpdated(
              workPosition: testMachinePosition,
              machinePosition: testMachinePosition,
              workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
            ),
          );

          // Profile with no clearance height offset, no machine config
          reportProfile(
            MachineProfile(
              id: 'profile1',
              name: 'Test Profile',
              controllerAddress: '192.168.1.100',
              namedDestinations: [testDestination],
            ),
          );
        },
        expect: () => [
          isA<RouteManagementLoaded>()
              .having(
                (s) => s.settings.traversalZ,
                'default traversalZ',
                equals(0.0),
              )
              .having(
                (s) => s.settings.clearanceFloor,
                'default clearanceFloor',
                equals(-5.0),
              ),
        ],
      );

      blocTest<RouteManagementCubit, RouteManagementState>(
        'gates optimization on useRouteCornerOptimization flag',
        build: () => routeManagementCubit,
        act: (cubit) async {
          when(() => mockMachineCoordinatesCubit.state).thenReturn(
            MachineCoordinatesUpdated(
              workPosition: testMachinePosition,
              machinePosition: testMachinePosition,
              workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
            ),
          );

          // Provide machine configuration before profile
          when(() => mockMachineConfigurationCubit.state).thenReturn(
            MachineConfigurationUpdated(configuration: machineConfig),
          );
          machineConfigurationController.add(
            MachineConfigurationUpdated(configuration: machineConfig),
          );

          await Future<void>.delayed(Duration.zero);

          // Profile with optimization disabled — should use basic routes
          reportProfile(
            MachineProfile(
              id: 'profile1',
              name: 'Test Profile',
              controllerAddress: '192.168.1.100',
              namedDestinations: [testDestination],
            ),
          );
        },
        expect: () => [
          // First emission from machine config change (no destinations yet)
          isA<RouteManagementLoaded>().having(
            (s) => s.routedDestinationIds,
            'routed destinations',
            isEmpty,
          ),
          // Second emission from profile: the destination is routed.
          isA<RouteManagementLoaded>().having(
            (s) => s.routedDestinationIds,
            'routed destinations',
            {'dest1'},
          ),
        ],
        verify: (cubit) {
          // Optimization disabled: basic routes use only RapidSegment and
          // LinearSegment. The state holds no geometry, so the route is
          // read from the cubit.
          final route = cubit.currentRoutes['dest1']!;
          expect(
            route.segments.every(
              (seg) => seg is RapidSegment || seg is LinearSegment,
            ),
            isTrue,
            reason: 'all segments are basic (no arc optimization)',
          );
        },
      );
    });

    /// Gate: _onMachineConfigurationChanged must not forward partial configs
    /// to _calculateRoutesFromStates. Travel limits $130/$131/$132 must all
    /// be present before route recalculation proceeds.
    ///
    /// During the connection handshake, dozens of $N=value settings arrive
    /// individually. Without this gate each one triggers a full route
    /// recalculation; when the config-availability bit flips (null→non-null),
    /// a spurious route state emission fires, visible as route flicker.
    group('travel limit config gating', () {
      final testMachinePosition = Point.xyz(-10.0, -10.0, -5.0);
      final testDestination = NamedDestination(
        id: 'dest1',
        label: 'Destination 1',
        coordinates: Point.xyz(-100.0, -100.0, -20.0),
      );

      final testProfile = MachineProfile(
        id: 'profile1',
        name: 'Test Profile',
        controllerAddress: '192.168.1.100',
        namedDestinations: [testDestination],
      );

      MachineConfiguration configWith(Map<int, String> entries) {
        return MachineConfiguration(
          settings: {
            for (final e in entries.entries)
              e.key: ConfigurationEntry(index: e.key, value: e.value),
          },
        );
      }

      /// @spec §spec:route-management — the state holds no geometry, so a
      /// configuration that changes none of its fields emits nothing, and
      /// a reader of the current routes gets them built under it
      test('a complete configuration that leaves the settings unchanged '
          'emits no state, and the current routes are built again', () async {
        when(() => mockMachineCoordinatesCubit.state).thenReturn(
          MachineCoordinatesUpdated(
            workPosition: testMachinePosition,
            machinePosition: testMachinePosition,
            workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
          ),
        );
        reportProfile(testProfile);
        await Future<void>.delayed(Duration.zero);
        final cubit = routeManagementCubit;
        final before = cubit.state;
        final routesBefore = cubit.currentRoutes;
        final emitted = <RouteManagementState>[];
        final sub = cubit.stream.listen(emitted.add);
        addTearDown(sub.cancel);

        final complete = configWith({130: '300.0', 131: '300.0', 132: '100.0'});
        when(
          () => mockMachineConfigurationCubit.state,
        ).thenReturn(MachineConfigurationUpdated(configuration: complete));
        machineConfigurationController.add(
          MachineConfigurationUpdated(configuration: complete),
        );
        await Future<void>.delayed(Duration.zero);

        expect(cubit.state, before);
        expect(emitted, isEmpty);
        expect(cubit.currentRoutes, isNot(same(routesBefore)));
        expect(cubit.currentRoutes.keys, routesBefore.keys);
      });

      blocTest<RouteManagementCubit, RouteManagementState>(
        'does NOT recalculate when only \$130 is present',
        build: () => routeManagementCubit,
        act: (cubit) async {
          when(() => mockMachineCoordinatesCubit.state).thenReturn(
            MachineCoordinatesUpdated(
              workPosition: testMachinePosition,
              machinePosition: testMachinePosition,
              workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
            ),
          );
          reportProfile(testProfile);
          await Future<void>.delayed(Duration.zero);

          final partialConfig = configWith({130: '300.0'});
          when(() => mockMachineConfigurationCubit.state).thenReturn(
            MachineConfigurationUpdated(configuration: partialConfig),
          );
          machineConfigurationController.add(
            MachineConfigurationUpdated(configuration: partialConfig),
          );
        },
        expect: () => [
          // Only profile-triggered emission; partial config is gated out
          isA<RouteManagementLoaded>().having(
            (s) => s.routedDestinationIds.length,
            'routed destinations',
            equals(1),
          ),
        ],
      );

      blocTest<RouteManagementCubit, RouteManagementState>(
        'does NOT recalculate when \$130+\$131 present but \$132 missing',
        build: () => routeManagementCubit,
        act: (cubit) async {
          when(() => mockMachineCoordinatesCubit.state).thenReturn(
            MachineCoordinatesUpdated(
              workPosition: testMachinePosition,
              machinePosition: testMachinePosition,
              workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
            ),
          );
          reportProfile(testProfile);
          await Future<void>.delayed(Duration.zero);

          final partialConfig = configWith({130: '300.0', 131: '300.0'});
          when(() => mockMachineConfigurationCubit.state).thenReturn(
            MachineConfigurationUpdated(configuration: partialConfig),
          );
          machineConfigurationController.add(
            MachineConfigurationUpdated(configuration: partialConfig),
          );
        },
        expect: () => [
          // Only profile-triggered emission; partial config is gated out
          isA<RouteManagementLoaded>().having(
            (s) => s.routedDestinationIds.length,
            'routed destinations',
            equals(1),
          ),
        ],
      );

      // Note: a positive-path test (complete config flips the config-
      // availability bit, forcing a second emission) previously lived here.
      // The opencore DefaultRouteBuilder produces sharp routes regardless of
      // machine configuration, so the before/after states are value-equal
      // and Cubit drops the duplicate emission. The gate is still exercised
      // by the two negative tests above.
    });

    group('G28/G30 controller destination merge', () {
      final testMachinePosition = Point.xyz(10.0, 10.0, 5.0);

      final g28Destination = MachineDestination(
        kind: MachineDestinationKind.machineHome,
        label: 'Machine Home',
        coordinates: Point.xyz(0.0, 0.0, 0.0),
      );

      final g30Destination = MachineDestination(
        kind: MachineDestinationKind.toolChange,
        label: 'Tool Change',
        coordinates: Point.xyz(50.0, 60.0, -10.0),
      );

      final profileDestination = NamedDestination(
        id: 'dest1',
        label: 'Vise Center',
        coordinates: Point.xyz(100.0, 100.0, -20.0),
      );

      final testProfile = MachineProfile(
        id: 'profile1',
        name: 'Test Profile',
        controllerAddress: '192.168.1.100',
        namedDestinations: [profileDestination],
      );

      blocTest<RouteManagementCubit, RouteManagementState>(
        'merges G28/G30 destinations from fixture table into route state',
        build: () => routeManagementCubit,
        act: (cubit) async {
          when(() => mockMachineCoordinatesCubit.state).thenReturn(
            MachineCoordinatesUpdated(
              workPosition: testMachinePosition,
              machinePosition: testMachinePosition,
              workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
            ),
          );

          // Profile provides one sender destination
          reportProfile(testProfile);
          await Future<void>.delayed(Duration.zero);

          // Fixture table emits G28/G30 home positions
          when(() => mockFixtureTableCubit.state).thenReturn(
            FixtureTableState(
              homePositions: {
                MachineDestinationKind.machineHome: g28Destination,
                MachineDestinationKind.toolChange: g30Destination,
              },
            ),
          );
          fixtureTableController.add(
            FixtureTableState(
              homePositions: {
                MachineDestinationKind.machineHome: g28Destination,
                MachineDestinationKind.toolChange: g30Destination,
              },
            ),
          );
        },
        expect: () => [
          // First: profile-only destinations
          isA<RouteManagementLoaded>().having(
            (s) => s.destinations.length,
            'dest count',
            equals(1),
          ),
          // Second: merged — controller G28/G30 + profile destination
          isA<RouteManagementLoaded>()
              .having((s) => s.destinations.length, 'dest count', equals(3))
              .having(
                (s) => s.destinations.whereType<MachineDestination>().length,
                'controller dest count',
                equals(2),
              ),
        ],
      );

      blocTest<RouteManagementCubit, RouteManagementState>(
        'controller destinations use well-known IDs g28 and g30',
        build: () => routeManagementCubit,
        act: (cubit) async {
          when(() => mockMachineCoordinatesCubit.state).thenReturn(
            MachineCoordinatesUpdated(
              workPosition: testMachinePosition,
              machinePosition: testMachinePosition,
              workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
            ),
          );

          // Fixture table emits G28 home position
          when(() => mockFixtureTableCubit.state).thenReturn(
            FixtureTableState(
              homePositions: {
                MachineDestinationKind.machineHome: g28Destination,
              },
            ),
          );
          fixtureTableController.add(
            FixtureTableState(
              homePositions: {
                MachineDestinationKind.machineHome: g28Destination,
              },
            ),
          );
          await Future<void>.delayed(Duration.zero);

          reportProfile(testProfile);
        },
        expect: () => [
          // First: fixture table G28 only (no profile destinations yet)
          isA<RouteManagementLoaded>()
              .having(
                (s) => s.destinations.any(
                  (d) =>
                      d is MachineDestination &&
                      d.kind == MachineDestinationKind.machineHome,
                ),
                'has g28 destination',
                isTrue,
              )
              .having((s) => s.destinations.length, 'dest count', equals(1)),
          // Second: profile adds sender destination alongside G28
          isA<RouteManagementLoaded>()
              .having(
                (s) => s.destinations.any(
                  (d) =>
                      d is MachineDestination &&
                      d.kind == MachineDestinationKind.machineHome,
                ),
                'has g28 destination',
                isTrue,
              )
              .having((s) => s.destinations.length, 'dest count', equals(2)),
        ],
      );

      blocTest<RouteManagementCubit, RouteManagementState>(
        'controller destination coordinates update reactively',
        build: () => routeManagementCubit,
        act: (cubit) async {
          when(() => mockMachineCoordinatesCubit.state).thenReturn(
            MachineCoordinatesUpdated(
              workPosition: testMachinePosition,
              machinePosition: testMachinePosition,
              workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
            ),
          );

          reportProfile(testProfile);
          await Future<void>.delayed(Duration.zero);

          // Initial G28 position
          final initialG28 = MachineDestination(
            kind: MachineDestinationKind.machineHome,
            label: 'Machine Home',
            coordinates: Point.xyz(0.0, 0.0, 0.0),
          );
          when(() => mockFixtureTableCubit.state).thenReturn(
            FixtureTableState(
              homePositions: {MachineDestinationKind.machineHome: initialG28},
            ),
          );
          fixtureTableController.add(
            FixtureTableState(
              homePositions: {MachineDestinationKind.machineHome: initialG28},
            ),
          );
          await Future<void>.delayed(Duration.zero);

          // Updated G28 position
          final updatedG28 = MachineDestination(
            kind: MachineDestinationKind.machineHome,
            label: 'Machine Home',
            coordinates: Point.xyz(5.0, 10.0, -2.0),
          );
          when(() => mockFixtureTableCubit.state).thenReturn(
            FixtureTableState(
              homePositions: {MachineDestinationKind.machineHome: updatedG28},
            ),
          );
          fixtureTableController.add(
            FixtureTableState(
              homePositions: {MachineDestinationKind.machineHome: updatedG28},
            ),
          );
        },
        expect: () => [
          // Profile-only
          isA<RouteManagementLoaded>().having(
            (s) => s.destinations.length,
            'dest count',
            equals(1),
          ),
          // Merged with initial G28
          isA<RouteManagementLoaded>().having(
            (s) => s.destinations.length,
            'dest count',
            equals(2),
          ),
          // Updated G28 coordinates
          isA<RouteManagementLoaded>().having(
            (s) => s.destinations
                .firstWhere(
                  (d) =>
                      d is MachineDestination &&
                      d.kind == MachineDestinationKind.machineHome,
                )
                .coordinates,
            'updated g28 coords',
            equals(Point.xyz(5.0, 10.0, -2.0)),
          ),
        ],
      );
    });

    group('lifecycle suppression', () {
      final testMachinePosition = Point.xyz(10.0, 10.0, 5.0);
      final testDestination = NamedDestination(
        id: 'dest1',
        label: 'Destination 1',
        coordinates: Point.xyz(20.0, 20.0, 5.0),
      );

      final testProfile = MachineProfile(
        id: 'profile1',
        name: 'Test Profile',
        controllerAddress: '192.168.1.100',
        namedDestinations: [testDestination],
      );

      blocTest<RouteManagementCubit, RouteManagementState>(
        'suppresses emissions during initializing phase',
        setUp: () {
          // Close existing cubit's subscriptions before creating a new one
          routeManagementCubit.close();

          // Start in initializing state
          when(
            () => mockLifecycleCubit.state,
          ).thenReturn(SystemLifecycleState(SystemLifecycle.initializing()));

          // Recreate controllers (previous cubit closed them via listen)
          machineCoordinatesController =
              StreamController<MachineCoordinatesState>();
          machineConfigurationController =
              StreamController<MachineConfigurationState>();
          activeProfileController = StreamController<MachineProfile?>();
          fixtureTableController = StreamController<FixtureTableState>();
          lifecycleController = StreamController<SystemLifecycleState>();

          when(
            () => mockMachineCoordinatesCubit.stream,
          ).thenAnswer((_) => machineCoordinatesController.stream);
          when(
            () => mockMachineConfigurationCubit.stream,
          ).thenAnswer((_) => machineConfigurationController.stream);
          when(
            () => mockProfileRepository.activeProfileStream,
          ).thenAnswer((_) => activeProfileController.stream);
          when(
            () => mockFixtureTableCubit.stream,
          ).thenAnswer((_) => fixtureTableController.stream);
          when(
            () => mockLifecycleCubit.stream,
          ).thenAnswer((_) => lifecycleController.stream);
        },
        build: () => RouteManagementCubit(
          machineCoordinatesCubit: mockMachineCoordinatesCubit,
          machineConfigurationCubit: mockMachineConfigurationCubit,
          profileRepository: mockProfileRepository,
          fixtureTableCubit: mockFixtureTableCubit,
          systemLifecycleCubit: mockLifecycleCubit,
          joggingBloc: _JogAvailable(),
          routeBuilder: const DefaultRouteBuilder(),
          eventJournal: EventJournal(),
        ),
        act: (cubit) async {
          when(() => mockMachineCoordinatesCubit.state).thenReturn(
            MachineCoordinatesUpdated(
              workPosition: testMachinePosition,
              machinePosition: testMachinePosition,
              workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
            ),
          );
          reportProfile(testProfile);
          await Future<void>.delayed(Duration.zero);
        },
        expect: () => <RouteManagementState>[],
      );

      blocTest<RouteManagementCubit, RouteManagementState>(
        'emits routes held back while initializing on operational entry',
        setUp: () {
          routeManagementCubit.close();

          when(
            () => mockLifecycleCubit.state,
          ).thenReturn(SystemLifecycleState(SystemLifecycle.initializing()));

          machineCoordinatesController =
              StreamController<MachineCoordinatesState>();
          machineConfigurationController =
              StreamController<MachineConfigurationState>();
          activeProfileController = StreamController<MachineProfile?>();
          fixtureTableController = StreamController<FixtureTableState>();
          lifecycleController = StreamController<SystemLifecycleState>();

          when(
            () => mockMachineCoordinatesCubit.stream,
          ).thenAnswer((_) => machineCoordinatesController.stream);
          when(
            () => mockMachineConfigurationCubit.stream,
          ).thenAnswer((_) => machineConfigurationController.stream);
          when(
            () => mockProfileRepository.activeProfileStream,
          ).thenAnswer((_) => activeProfileController.stream);
          when(
            () => mockFixtureTableCubit.stream,
          ).thenAnswer((_) => fixtureTableController.stream);
          when(
            () => mockLifecycleCubit.stream,
          ).thenAnswer((_) => lifecycleController.stream);
        },
        build: () => RouteManagementCubit(
          machineCoordinatesCubit: mockMachineCoordinatesCubit,
          machineConfigurationCubit: mockMachineConfigurationCubit,
          profileRepository: mockProfileRepository,
          fixtureTableCubit: mockFixtureTableCubit,
          systemLifecycleCubit: mockLifecycleCubit,
          joggingBloc: _JogAvailable(),
          routeBuilder: const DefaultRouteBuilder(),
          eventJournal: EventJournal(),
        ),
        act: (cubit) async {
          when(() => mockMachineCoordinatesCubit.state).thenReturn(
            MachineCoordinatesUpdated(
              workPosition: testMachinePosition,
              machinePosition: testMachinePosition,
              workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
            ),
          );

          // Destinations arrive during initializing — suppressed
          reportProfile(testProfile);
          await Future<void>.delayed(Duration.zero);

          // Transition to operational: the lifecycle cubit's state holds
          // the phase before its stream delivers it.
          final operational = SystemLifecycleState(
            SystemLifecycle.operational(
              capabilities: const {
                MachineCapability.canJog,
                MachineCapability.canRunProgram,
                MachineCapability.canMdi,
                MachineCapability.canHome,
                MachineCapability.canOverrideFeed,
                MachineCapability.canOverrideRapid,
                MachineCapability.canOverrideSpindle,
              },
            ),
          );
          when(() => mockLifecycleCubit.state).thenReturn(operational);
          lifecycleController.add(operational);
          await Future<void>.delayed(Duration.zero);
        },
        expect: () => [
          // Single emission on operational entry
          isA<RouteManagementLoaded>().having(
            (s) => s.routedDestinationIds.length,
            'routed destinations',
            equals(1),
          ),
        ],
      );
    });

    group('subscription lifecycle', () {
      test('disposes subscriptions on close', () async {
        await routeManagementCubit.close();

        // After close, adding events to upstream controllers should not
        // trigger new state emissions on the closed cubit.
        machineCoordinatesController.add(const MachineCoordinatesInitial());
        reportProfile(null);

        // Allow microtask queue to drain
        await Future<void>.delayed(Duration.zero);

        // State remains unchanged (initial) — subscriptions are severed
        expect(routeManagementCubit.state, isA<RouteManagementInitial>());
      });
    });
  });
}
