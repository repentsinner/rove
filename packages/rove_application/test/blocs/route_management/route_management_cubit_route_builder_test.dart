import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class _MockMachineCoordinatesCubit extends Mock
    implements MachineCoordinatesCubit {}

class _MockMachineConfigurationCubit extends Mock
    implements MachineConfigurationCubit {}

class _MockProfileRepository extends Mock implements ProfileRepository {}

class _MockFixtureTableCubit extends Mock implements FixtureTableCubit {}

class _MockSystemLifecycleCubit extends Mock implements SystemLifecycleCubit {}

/// A jogging bloc whose jog rule lets a jog start, so a drive is refused
/// only by what a test sets up.
class _JogAvailable extends Fake implements JoggingBloc {
  @override
  bool get jogAvailable => true;

  @override
  Stream<bool> get jogAvailableChanges => const Stream.empty();
}

class _MockRouteBuilder extends Mock implements RouteBuilder {}

void main() {
  setUpAll(() {
    registerFallbackValue(Point.xyz(0.0, 0.0, 0.0));
    registerFallbackValue(const RouteSettings());
  });

  group('RouteManagementCubit delegates to RouteBuilder', () {
    late _MockMachineCoordinatesCubit mockCoordinatesCubit;
    late _MockMachineConfigurationCubit mockConfigurationCubit;
    late _MockProfileRepository mockProfileRepository;
    late _MockFixtureTableCubit mockFixtureTableCubit;
    late _MockSystemLifecycleCubit mockLifecycleCubit;
    late _MockRouteBuilder mockRouteBuilder;

    late StreamController<MachineCoordinatesState> coordinatesController;
    late StreamController<MachineConfigurationState> configurationController;
    late StreamController<MachineProfile?> activeProfileController;
    late StreamController<FixtureTableState> fixtureTableController;
    late StreamController<SystemLifecycleState> lifecycleController;

    final machinePosition = Point.xyz(10.0, 10.0, 5.0);
    final destinationPoint = Point.xyz(20.0, 20.0, 5.0);

    final destinations = [
      NamedDestination(
        id: 'dest1',
        label: 'Destination 1',
        coordinates: destinationPoint,
      ),
    ];

    final profile = MachineProfile(
      id: 'profile1',
      name: 'Test Profile',
      controllerAddress: '192.168.1.100',
      namedDestinations: destinations,
    );

    setUp(() {
      mockCoordinatesCubit = _MockMachineCoordinatesCubit();
      mockConfigurationCubit = _MockMachineConfigurationCubit();
      mockProfileRepository = _MockProfileRepository();
      mockFixtureTableCubit = _MockFixtureTableCubit();
      mockLifecycleCubit = _MockSystemLifecycleCubit();
      mockRouteBuilder = _MockRouteBuilder();

      coordinatesController = StreamController<MachineCoordinatesState>();
      configurationController = StreamController<MachineConfigurationState>();
      activeProfileController = StreamController<MachineProfile?>();
      fixtureTableController = StreamController<FixtureTableState>();
      lifecycleController = StreamController<SystemLifecycleState>();

      when(
        () => mockCoordinatesCubit.stream,
      ).thenAnswer((_) => coordinatesController.stream);
      when(
        () => mockConfigurationCubit.stream,
      ).thenAnswer((_) => configurationController.stream);
      when(
        () => mockProfileRepository.activeProfileStream,
      ).thenAnswer((_) => activeProfileController.stream);
      when(
        () => mockFixtureTableCubit.stream,
      ).thenAnswer((_) => fixtureTableController.stream);
      when(
        () => mockLifecycleCubit.stream,
      ).thenAnswer((_) => lifecycleController.stream);

      when(() => mockCoordinatesCubit.state).thenReturn(
        MachineCoordinatesUpdated(
          workPosition: machinePosition,
          machinePosition: machinePosition,
          workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
        ),
      );
      when(
        () => mockConfigurationCubit.state,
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

      // Return a real sharp route so downstream state handling works.
      when(
        () => mockRouteBuilder.build(
          start: any(named: 'start'),
          end: any(named: 'end'),
          settings: any(named: 'settings'),
          machineConfiguration: any(named: 'machineConfiguration'),
        ),
      ).thenAnswer(
        (invocation) => ClearanceRoute.withClearance(
          invocation.namedArguments[#start] as Point,
          invocation.namedArguments[#end] as Point,
          (invocation.namedArguments[#settings] as RouteSettings).traversalZ,
        ),
      );
    });

    tearDown(() {
      coordinatesController.close();
      configurationController.close();
      activeProfileController.close();
      fixtureTableController.close();
      lifecycleController.close();
    });

    blocTest<RouteManagementCubit, RouteManagementState>(
      'calls RouteBuilder.build for each destination with current mPos',
      build: () => RouteManagementCubit(
        machineCoordinatesCubit: mockCoordinatesCubit,
        machineConfigurationCubit: mockConfigurationCubit,
        profileRepository: mockProfileRepository,
        fixtureTableCubit: mockFixtureTableCubit,
        systemLifecycleCubit: mockLifecycleCubit,
        joggingBloc: _JogAvailable(),
        routeBuilder: mockRouteBuilder,
        eventJournal: EventJournal(),
      ),
      act: (cubit) async {
        when(() => mockProfileRepository.activeProfile).thenReturn(profile);
        activeProfileController.add(profile);
        await Future<void>.delayed(Duration.zero);
      },
      verify: (_) {
        verify(
          () => mockRouteBuilder.build(
            start: machinePosition,
            end: destinationPoint,
            settings: any(named: 'settings'),
            machineConfiguration: any(named: 'machineConfiguration'),
          ),
        ).called(1);
      },
    );
  });
}
