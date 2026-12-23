import 'dart:async';

import 'package:collection/collection.dart' show MapEquality;
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class _MockMachineCoordinatesCubit extends Mock
    implements MachineCoordinatesCubit {}

class _MockMachineConfigurationCubit extends Mock
    implements MachineConfigurationCubit {}

class _MockProfileRepository extends Mock implements ProfileRepository {}

class _MockFixtureTableCubit extends Mock implements FixtureTableCubit {}

/// A jogging bloc whose jog rule lets a jog start, so a drive is refused
/// only by what a test sets up.
class _JogAvailable extends Fake implements JoggingBloc {
  @override
  bool get jogAvailable => true;

  @override
  Stream<bool> get jogAvailableChanges => const Stream.empty();
}

class _MockSystemLifecycleCubit extends Mock implements SystemLifecycleCubit {}

/// Every input the current clearance routes read (§spec:memoized-derivations).
typedef _Inputs = ({
  Point? position,
  FixtureTableState fixtures,
  MachineProfile? profile,
  MachineConfiguration? configuration,
});

const _toolChangeRouteId = 'machine_toolChange';
const _machineHomeRouteId = 'machine_machineHome';

MachineDestination _toolChange(double x) => MachineDestination(
  kind: MachineDestinationKind.toolChange,
  label: 'Tool Change',
  coordinates: Point.xyz(x, 20, -10),
);

MachineDestination _machineHome(double x) => MachineDestination(
  kind: MachineDestinationKind.machineHome,
  label: 'Machine Home',
  coordinates: Point.xyz(x, 0, 0),
);

MachineConfiguration _configuration(String zTravel) => MachineConfiguration(
  settings: {
    130: const ConfigurationEntry(index: 130, value: '300.0'),
    131: const ConfigurationEntry(index: 131, value: '200.0'),
    132: ConfigurationEntry(index: 132, value: zTravel),
  },
);

MachineProfile _profile(String id, double x, double clearance) =>
    MachineProfile(
      id: id,
      name: 'Profile $id',
      controllerAddress: 'controller.test',
      clearanceHeightOffset: clearance,
      namedDestinations: [
        NamedDestination(
          id: 'vise-$id',
          label: 'Vise',
          coordinates: Point.xyz(x, 40, -20),
        ),
      ],
    );

final _positions = [
  Point.xyz(10, 10, -5),
  Point.xyz(120, 80, -2),
  Point.xyz(200, 150, -30),
];
final _profiles = [_profile('a', 60, 5), _profile('b', 90, 12)];
final _configurations = [_configuration('100.0'), _configuration('80.0')];

/// Holds the owners' facts and builds route cubits over them.
class _Owners {
  final coordinates = _MockMachineCoordinatesCubit();
  final configuration = _MockMachineConfigurationCubit();
  final profiles = _MockProfileRepository();
  final fixtures = _MockFixtureTableCubit();
  final lifecycle = _MockSystemLifecycleCubit();
  final _cubits = <RouteManagementCubit>[];

  _Owners(_Inputs initial) {
    when(() => coordinates.stream).thenAnswer((_) => const Stream.empty());
    when(() => configuration.stream).thenAnswer((_) => const Stream.empty());
    when(
      () => profiles.activeProfileStream,
    ).thenAnswer((_) => const Stream.empty());
    when(() => fixtures.stream).thenAnswer((_) => const Stream.empty());
    when(() => lifecycle.stream).thenAnswer((_) => _lifecycleStates.stream);
    when(
      () => lifecycle.state,
    ).thenReturn(SystemLifecycleState(SystemLifecycle.disconnected()));
    hold(initial);
  }

  final _lifecycleStates = StreamController<SystemLifecycleState>.broadcast(
    sync: true,
  );

  /// Makes [phase] the lifecycle the owner holds, then notifies.
  void holdLifecycle(SystemLifecycle phase) {
    final state = SystemLifecycleState(phase);
    when(() => lifecycle.state).thenReturn(state);
    _lifecycleStates.add(state);
  }

  /// Makes [inputs] the facts each owner holds, without notifying anyone.
  void hold(_Inputs inputs) {
    final position = inputs.position;
    final coordinatesState = position == null
        ? const MachineCoordinatesInitial()
        : MachineCoordinatesUpdated(
            workPosition: position,
            machinePosition: position,
            workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
          );
    final config = inputs.configuration;
    final configurationState = config == null
        ? const MachineConfigurationInitial()
        : MachineConfigurationUpdated(configuration: config);
    when(() => coordinates.state).thenReturn(coordinatesState);
    when(() => configuration.state).thenReturn(configurationState);
    when(() => profiles.activeProfile).thenReturn(inputs.profile);
    when(() => fixtures.state).thenReturn(inputs.fixtures);
  }

  RouteManagementCubit build() {
    final cubit = RouteManagementCubit(
      machineCoordinatesCubit: coordinates,
      machineConfigurationCubit: configuration,
      profileRepository: profiles,
      fixtureTableCubit: fixtures,
      systemLifecycleCubit: lifecycle,
      joggingBloc: _JogAvailable(),
      routeBuilder: const DefaultRouteBuilder(),
      eventJournal: EventJournal(),
    );
    _cubits.add(cubit);
    return cubit;
  }

  Future<void> close() async {
    await Future.wait([for (final c in _cubits) c.close()]);
    await _lifecycleStates.close();
  }
}

/// @spec §spec:memoized-derivations — the current clearance routes are a
/// memo keyed by the machine position, the controller destinations, the
/// active profile and the machine configuration.
void main() {
  final initial = (
    position: _positions.first,
    fixtures: FixtureTableState(
      homePositions: {MachineDestinationKind.toolChange: _toolChange(50)},
    ),
    profile: _profiles.first,
    configuration: _configurations.first,
  );

  late _Owners owners;

  setUp(() => owners = _Owners(initial));
  tearDown(() => owners.close());

  test('the routes follow a controller destination as the fixture table '
      'holds it', () {
    final cubit = owners.build();
    expect(
      cubit.currentRoutes[_toolChangeRouteId]?.end,
      _toolChange(50).coordinates,
    );

    owners.hold((
      position: initial.position,
      fixtures: FixtureTableState(
        homePositions: {MachineDestinationKind.toolChange: _toolChange(75)},
      ),
      profile: initial.profile,
      configuration: initial.configuration,
    ));

    expect(
      cubit.currentRoutes[_toolChangeRouteId]?.end,
      _toolChange(75).coordinates,
    );
  });

  test('the routes follow the machine position as its owner holds it', () {
    final cubit = owners.build();

    owners.hold((
      position: _positions.last,
      fixtures: initial.fixtures,
      profile: initial.profile,
      configuration: initial.configuration,
    ));

    expect(cubit.currentRoutes[_toolChangeRouteId]?.start, _positions.last);
  });

  test('the routes match a fresh computation over every input', () {
    final cubit = owners.build();

    checkMemoEquivalence<_Inputs, Map<String, ClearanceRoute>>(
      seed: 7,
      initial: initial,
      inputs: [
        MemoInput<_Inputs, Point?>(
          'machine position',
          draw: (r) => _positions[r.nextInt(_positions.length)],
          write: (s, v) => (
            position: v,
            fixtures: s.fixtures,
            profile: s.profile,
            configuration: s.configuration,
          ),
          absent: (value: null),
        ),
        MemoInput<_Inputs, FixtureTableState>(
          'controller destinations',
          draw: (r) => FixtureTableState(
            homePositions: {
              if (r.nextBool())
                MachineDestinationKind.toolChange: _toolChange(
                  r.nextInt(100).toDouble(),
                ),
              if (r.nextBool())
                MachineDestinationKind.machineHome: _machineHome(
                  r.nextInt(100).toDouble(),
                ),
            },
          ),
          write: (s, v) => (
            position: s.position,
            fixtures: v,
            profile: s.profile,
            configuration: s.configuration,
          ),
          absent: (value: FixtureTableState()),
        ),
        MemoInput<_Inputs, MachineProfile?>(
          'active profile',
          draw: (r) => _profiles[r.nextInt(_profiles.length)],
          write: (s, v) => (
            position: s.position,
            fixtures: s.fixtures,
            profile: v,
            configuration: s.configuration,
          ),
          absent: (value: null),
        ),
        MemoInput<_Inputs, MachineConfiguration?>(
          'machine configuration',
          draw: (r) => _configurations[r.nextInt(_configurations.length)],
          write: (s, v) => (
            position: s.position,
            fixtures: s.fixtures,
            profile: s.profile,
            configuration: v,
          ),
          absent: (value: null),
        ),
      ],
      link: MemoLink(
        disconnect: (s) => (
          position: null,
          fixtures: FixtureTableState(),
          profile: s.profile,
          configuration: null,
        ),
        reconnect: (s, r) => (
          position: _positions[r.nextInt(_positions.length)],
          fixtures: FixtureTableState(
            homePositions: {
              MachineDestinationKind.machineHome: _machineHome(
                r.nextInt(100).toDouble(),
              ),
            },
          ),
          profile: s.profile,
          configuration: _configurations[r.nextInt(_configurations.length)],
        ),
      ),
      memo: (s) {
        owners.hold(s);
        return cubit.currentRoutes;
      },
      fresh: (s) {
        owners.hold(s);
        return owners.build().currentRoutes;
      },
      equals: const MapEquality<String, ClearanceRoute>().equals,
    );
  });

  test('a controller destination that goes away takes its route with '
      'it', () {
    owners.hold((
      position: initial.position,
      fixtures: FixtureTableState(
        homePositions: {MachineDestinationKind.machineHome: _machineHome(5)},
      ),
      profile: initial.profile,
      configuration: initial.configuration,
    ));
    final cubit = owners.build();
    expect(cubit.currentRoutes, contains(_machineHomeRouteId));

    owners.hold(initial);

    expect(cubit.currentRoutes, isNot(contains(_machineHomeRouteId)));
  });

  group('the emitted routes follow the lifecycle', () {
    for (final (name, phase) in [
      ('initializing', SystemLifecycle.initializing()),
      ('disconnected', SystemLifecycle.disconnected()),
    ]) {
      test('a link that leaves operational for $name withdraws them', () {
        owners.holdLifecycle(SystemLifecycle.operational());
        final cubit = owners.build();
        expect(cubit.state, isA<RouteManagementLoaded>());

        owners.holdLifecycle(phase);

        expect(cubit.state, const RouteManagementInitial());
      });
    }

    test('a link that returns to operational emits them again', () {
      owners.holdLifecycle(SystemLifecycle.operational());
      final cubit = owners.build();
      owners.holdLifecycle(SystemLifecycle.disconnected());

      owners.holdLifecycle(SystemLifecycle.operational());

      expect(
        cubit.state,
        isA<RouteManagementLoaded>().having(
          (s) => s.routedDestinationIds,
          'routed destinations',
          contains(_toolChangeRouteId),
        ),
      );
    });
  });
}
