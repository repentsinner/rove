import 'dart:async';

import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

import '../../support/in_memory_profile_repository.dart';

class _MockMachineCoordinatesCubit extends Mock
    implements MachineCoordinatesCubit {}

class _MockMachineConfigurationCubit extends Mock
    implements MachineConfigurationCubit {}

class _MockFixtureTableCubit extends Mock implements FixtureTableCubit {}

/// A jogging bloc that reports the jog rule's verdict a test gives it.
class _Jogging extends Fake implements JoggingBloc {
  final _changes = StreamController<bool>.broadcast(sync: true);

  @override
  bool jogAvailable = true;

  @override
  Stream<bool> get jogAvailableChanges => _changes.stream;

  /// Reports [available] the way the bloc does: the getter holds it before
  /// the stream delivers it.
  void report({required bool available}) {
    jogAvailable = available;
    _changes.add(available);
  }
}

class _MockSystemLifecycleCubit extends Mock implements SystemLifecycleCubit {}

/// The clearance floor below the traversal plane when a profile sets no
/// offset of its own, matching the cubit's fallback.
const _defaultClearanceOffset = 5.0;

/// Route destinations and clearance read from the profile repository, the
/// owner of the active profile (§spec:derived-state).
void main() {
  final machinePosition = Point.xyz(10.0, 10.0, 5.0);

  final viseCenter = NamedDestination(
    id: 'vise',
    label: 'Vise Center',
    coordinates: Point.xyz(100.0, 100.0, -20.0),
  );
  final fixturePlate = NamedDestination(
    id: 'plate',
    label: 'Fixture Plate',
    coordinates: Point.xyz(200.0, 50.0, -10.0),
  );

  final shopProfile = MachineProfile(
    id: 'shop',
    name: 'Shop',
    controllerAddress: 'controller.invalid',
    clearanceHeightOffset: 12.0,
    namedDestinations: [viseCenter],
  );
  final garageProfile = MachineProfile(
    id: 'garage',
    name: 'Garage',
    controllerAddress: 'controller.invalid',
    clearanceHeightOffset: 20.0,
    namedDestinations: [fixturePlate],
  );

  final operational = SystemLifecycleState(
    isHomed: true,
    SystemLifecycle.operational(capabilities: const {MachineCapability.canJog}),
  );
  final notHomed = SystemLifecycleState(
    isHomed: false,
    SystemLifecycle.operational(capabilities: const {MachineCapability.canJog}),
  );

  late InMemoryProfileRepository profiles;
  late _MockMachineCoordinatesCubit coordinatesCubit;
  late _MockMachineConfigurationCubit configurationCubit;
  late _MockFixtureTableCubit fixtureTableCubit;
  late _MockSystemLifecycleCubit lifecycleCubit;
  late _Jogging jogging;
  late StreamController<MachineCoordinatesState> coordinates;
  late StreamController<SystemLifecycleState> lifecycle;
  late RouteManagementCubit cubit;

  MachineCoordinatesUpdated at(Point position) => MachineCoordinatesUpdated(
    workPosition: position,
    machinePosition: position,
    workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
  );

  /// Reports [state] the way the lifecycle cubit does: its state holds it
  /// before its stream delivers it.
  Future<void> enterPhase(SystemLifecycleState state) async {
    when(() => lifecycleCubit.state).thenReturn(state);
    lifecycle.add(state);
    await pumpEventQueue();
  }

  Future<void> reportPosition(MachineCoordinatesState state) async {
    when(() => coordinatesCubit.state).thenReturn(state);
    coordinates.add(state);
    await pumpEventQueue();
  }

  RouteManagementCubit buildCubit() => RouteManagementCubit(
    machineCoordinatesCubit: coordinatesCubit,
    machineConfigurationCubit: configurationCubit,
    profileRepository: profiles,
    fixtureTableCubit: fixtureTableCubit,
    systemLifecycleCubit: lifecycleCubit,
    joggingBloc: jogging,
    routeBuilder: const DefaultRouteBuilder(),
    eventJournal: EventJournal(),
  );

  List<Destination> offered() =>
      (cubit.state as RouteManagementLoaded).destinations;

  double clearanceFloor() =>
      (cubit.state as RouteManagementLoaded).settings.clearanceFloor;

  setUp(() {
    profiles = InMemoryProfileRepository();
    coordinatesCubit = _MockMachineCoordinatesCubit();
    configurationCubit = _MockMachineConfigurationCubit();
    fixtureTableCubit = _MockFixtureTableCubit();
    lifecycleCubit = _MockSystemLifecycleCubit();
    jogging = _Jogging();
    coordinates = StreamController<MachineCoordinatesState>.broadcast();
    lifecycle = StreamController<SystemLifecycleState>.broadcast();

    when(() => coordinatesCubit.stream).thenAnswer((_) => coordinates.stream);
    when(() => coordinatesCubit.state).thenReturn(at(machinePosition));
    when(
      () => configurationCubit.stream,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => configurationCubit.state,
    ).thenReturn(const MachineConfigurationInitial());
    when(
      () => fixtureTableCubit.stream,
    ).thenAnswer((_) => const Stream.empty());
    when(() => fixtureTableCubit.state).thenReturn(FixtureTableState());
    when(() => lifecycleCubit.stream).thenAnswer((_) => lifecycle.stream);
    when(() => lifecycleCubit.state).thenReturn(operational);
  });

  tearDown(() async {
    await cubit.close();
    await coordinates.close();
    await lifecycle.close();
    await profiles.dispose();
  });

  group('deleting the active profile', () {
    setUp(() async {
      cubit = buildCubit();
      await profiles.addProfile(shopProfile);
      await pumpEventQueue();
    });

    test('withdraws its destinations and clearance', () async {
      expect(offered(), [viseCenter]);

      await profiles.deleteProfile(shopProfile.id);
      await pumpEventQueue();

      expect(offered(), isEmpty);
      expect(cubit.currentRoutes, isEmpty);
      expect(clearanceFloor(), -_defaultClearanceOffset);
    });

    test('withdraws its destinations while no position is known', () async {
      when(
        () => coordinatesCubit.state,
      ).thenReturn(const MachineCoordinatesInitial());

      await profiles.deleteProfile(shopProfile.id);
      await pumpEventQueue();

      expect(offered(), isEmpty);
      expect(
        (cubit.state as RouteManagementLoaded).routedDestinationIds,
        isEmpty,
      );
      expect(clearanceFloor(), -_defaultClearanceOffset);
    });

    test('refuses a drive to one of its destinations', () async {
      await profiles.deleteProfile(shopProfile.id);
      await pumpEventQueue();

      var sent = false;
      final outcome = await cubit.drive(viseCenter, (_) async {
        sent = true;

        return const Success(MotionPlanResult(commandsSent: 1));
      });

      expect(outcome, isA<RouteDriveRefused>());
      expect(sent, isFalse);
      expect(await cubit.freshRouteTo(viseCenter), isNull);
    });
  });

  /// @spec §spec:route-management — a destination is routed exactly while
  /// a route a drive would send leads to it
  test('a profile edit without a known position offers the destinations '
      'and routes none of them', () async {
    cubit = buildCubit();
    await profiles.addProfile(shopProfile);
    await pumpEventQueue();
    await profiles.updateProfile(
      shopProfile.id,
      (profile) =>
          profile.copyWith(namedDestinations: [viseCenter, fixturePlate]),
    );
    await pumpEventQueue();
    when(
      () => coordinatesCubit.state,
    ).thenReturn(const MachineCoordinatesInitial());

    await profiles.updateProfile(
      shopProfile.id,
      (profile) => profile.copyWith(namedDestinations: [viseCenter]),
    );
    await pumpEventQueue();

    final loaded = cubit.state as RouteManagementLoaded;
    expect(loaded.destinations, [viseCenter]);
    expect(loaded.routedDestinationIds, isEmpty);
    expect(cubit.currentRoutes, isEmpty);
  });

  test('a drive to a destination the profile has since moved is '
      'refused', () async {
    cubit = buildCubit();
    await profiles.addProfile(shopProfile);
    await pumpEventQueue();

    final moved = viseCenter.copyWith(coordinates: Point.xyz(1.0, 2.0, -3.0));
    await profiles.updateProfile(
      shopProfile.id,
      (profile) => profile.copyWith(namedDestinations: [moved]),
    );
    await pumpEventQueue();

    var sent = false;
    final outcome = await cubit.drive(viseCenter, (_) async {
      sent = true;

      return const Success(MotionPlanResult(commandsSent: 1));
    });

    expect(outcome, isA<RouteDriveRefused>());
    expect(sent, isFalse);
    expect(offered(), [moved]);
  });

  test('switching profiles moves destinations and clearance to the '
      'newly active one', () async {
    cubit = buildCubit();
    await profiles.addProfile(shopProfile);
    await profiles.addProfile(garageProfile);
    await pumpEventQueue();
    expect(offered(), [viseCenter]);
    expect(clearanceFloor(), -shopProfile.clearanceHeightOffset);

    await profiles.setActiveProfile(garageProfile.id);
    await pumpEventQueue();

    expect(offered(), [fixturePlate]);
    expect(clearanceFloor(), -garageProfile.clearanceHeightOffset);
    expect(cubit.currentRoutes.keys, [fixturePlate.id]);
  });

  test('unsetting then setting the active profile follows each '
      'step', () async {
    cubit = buildCubit();
    await profiles.addProfile(shopProfile);
    await pumpEventQueue();

    await profiles.deleteProfile(shopProfile.id);
    await pumpEventQueue();
    expect(offered(), isEmpty);
    expect(clearanceFloor(), -_defaultClearanceOffset);

    await profiles.addProfile(garageProfile);
    await pumpEventQueue();
    expect(offered(), [fixturePlate]);
    expect(clearanceFloor(), -garageProfile.clearanceHeightOffset);
  });

  test('a disconnect during initializing leaves no recalculation owed to '
      'the next connection', () async {
    when(
      () => lifecycleCubit.state,
    ).thenReturn(SystemLifecycleState(SystemLifecycle.initializing()));
    cubit = buildCubit();
    await profiles.addProfile(shopProfile);
    await reportPosition(at(machinePosition));
    expect(cubit.state, isA<RouteManagementInitial>());

    // The link closes before the session is operational; the lifecycle
    // cubit clears the machine coordinates on disconnect.
    when(
      () => coordinatesCubit.state,
    ).thenReturn(const MachineCoordinatesInitial());
    await enterPhase(SystemLifecycleState(SystemLifecycle.disconnected()));
    await enterPhase(SystemLifecycleState(SystemLifecycle.initializing()));
    await enterPhase(operational);

    expect(cubit.state, isA<RouteManagementInitial>());

    final reconnectedAt = Point.xyz(40.0, 30.0, 0.0);
    await reportPosition(at(reconnectedAt));

    final loaded = cubit.state as RouteManagementLoaded;
    expect(loaded.destinations, [viseCenter]);
    expect(loaded.routedDestinationIds, {viseCenter.id});
    expect(cubit.currentRoutes[viseCenter.id]!.start, reconnectedAt);
  });

  test('routes held back while initializing appear when the session '
      'becomes operational', () async {
    when(
      () => lifecycleCubit.state,
    ).thenReturn(SystemLifecycleState(SystemLifecycle.initializing()));
    cubit = buildCubit();
    await profiles.addProfile(shopProfile);
    await pumpEventQueue();
    expect(cubit.state, isA<RouteManagementInitial>());

    await enterPhase(operational);

    expect(offered(), [viseCenter]);
  });

  /// @spec §spec:state-management — the destination controls read the
  /// verdict that refuses the drive
  group('the drive rule', () {
    Future<RouteDrive> driveToVise({void Function()? onSent}) =>
        cubit.drive(viseCenter, (_) async {
          onSent?.call();

          return const Success(MotionPlanResult(commandsSent: 1));
        });

    RouteDriveRefusal? shown() =>
        (cubit.state as RouteManagementLoaded).driveRefusal;

    setUp(() async {
      cubit = buildCubit();
      await profiles.addProfile(shopProfile);
      await pumpEventQueue();
    });

    test('lets a drive go on a homed machine a jog may start on', () async {
      expect(shown(), isNull);
      expect(await driveToVise(), isA<RouteDriveSent>());
    });

    test('refuses a drive while the jog rule refuses a jog, and the state '
        'says so', () async {
      jogging.report(available: false);
      await pumpEventQueue();

      var sent = false;
      final outcome = await driveToVise(onSent: () => sent = true);

      expect(shown(), RouteDriveRefusal.jogUnavailable);
      expect(outcome, isA<RouteDriveRefused>());
      expect(sent, isFalse);

      jogging.report(available: true);
      await pumpEventQueue();
      expect(shown(), isNull);
    });

    test('refuses a drive on a machine not reported homed, and the state '
        'says so', () async {
      await enterPhase(notHomed);

      var sent = false;
      final outcome = await driveToVise(onSent: () => sent = true);

      expect(shown(), RouteDriveRefusal.notHomed);
      expect(outcome, isA<RouteDriveRefused>());
      expect(sent, isFalse);
    });

    test('shows the drive in progress as the refusal of the next', () async {
      final sending = Completer<void>();
      final first = cubit.drive(viseCenter, (_) async {
        await sending.future;

        return const Success(MotionPlanResult(commandsSent: 1));
      });
      await pumpEventQueue();

      expect(shown(), RouteDriveRefusal.driving);
      expect(await driveToVise(), isA<RouteDriveRefused>());

      sending.complete();
      await first;
      expect(shown(), isNull);
    });
  });
}
