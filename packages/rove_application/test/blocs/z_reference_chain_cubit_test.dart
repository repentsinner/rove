import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/src/blocs/machine_configuration_cubit.dart';
import 'package:rove_application/src/blocs/machine_coordinates_cubit.dart';
import 'package:rove_application/src/blocs/system_lifecycle/system_lifecycle_cubit.dart';
import 'package:rove_application/src/blocs/system_lifecycle/system_lifecycle_state.dart';
import 'package:rove_application/src/blocs/z_reference_chain_cubit.dart';
import 'package:test/test.dart';

class MockMachineCoordinatesCubit extends MockCubit<MachineCoordinatesState>
    implements MachineCoordinatesCubit {}

class MockMachineConfigurationCubit extends MockCubit<MachineConfigurationState>
    implements MachineConfigurationCubit {}

class MockSystemLifecycleCubit extends MockCubit<SystemLifecycleState>
    implements SystemLifecycleCubit {}

void main() {
  late MockMachineCoordinatesCubit mockCoordinatesCubit;
  late MockMachineConfigurationCubit mockConfigurationCubit;
  late MockSystemLifecycleCubit mockSystemLifecycleCubit;

  setUp(() {
    mockCoordinatesCubit = MockMachineCoordinatesCubit();
    mockConfigurationCubit = MockMachineConfigurationCubit();
    mockSystemLifecycleCubit = MockSystemLifecycleCubit();

    when(
      () => mockCoordinatesCubit.state,
    ).thenReturn(const MachineCoordinatesInitial());
    when(
      () => mockConfigurationCubit.state,
    ).thenReturn(const MachineConfigurationInitial());
    when(
      () => mockSystemLifecycleCubit.state,
    ).thenReturn(SystemLifecycleState(SystemLifecycle.disconnected()));
  });

  ZReferenceChainCubit createCubit() {
    return ZReferenceChainCubit(
      coordinatesCubit: mockCoordinatesCubit,
      configurationCubit: mockConfigurationCubit,
      systemLifecycleCubit: mockSystemLifecycleCubit,
    );
  }

  group('ZReferenceChainCubit', () {
    // grblHAL can be idle and unhomed when homing is not required at
    // start-up, so the homed state is the controller's report, not an
    // inference from the mode (§spec:z-axis-reference-chain).
    group('machine home', () {
      SystemLifecycleState idle({bool? isHomed}) => SystemLifecycleState(
        SystemLifecycle.operational(),
        lastKnownActivityState: const ActivityIdle(),
        isHomed: isHomed,
      );

      for (final isHomed in const [false, null]) {
        test('stays unknown on an idle machine whose homed state is '
            '$isHomed', () {
          when(
            () => mockSystemLifecycleCubit.state,
          ).thenReturn(idle(isHomed: isHomed));

          final cubit = createCubit();

          expect(
            cubit.state.chain.machineHome.validity,
            ZReferenceValidity.unknown,
          );
          cubit.close();
        });
      }

      // A reset during motion loses the position, and grblHAL reports the
      // machine unhomed; a restart leaves the homed state unknown.
      for (final isHomed in const [false, null]) {
        test('is invalidated, with what depends on it, when the homed state '
            'becomes $isHomed', () async {
          final lifecycleController =
              StreamController<SystemLifecycleState>.broadcast();
          when(
            () => mockSystemLifecycleCubit.stream,
          ).thenAnswer((_) => lifecycleController.stream);
          when(
            () => mockSystemLifecycleCubit.state,
          ).thenReturn(idle(isHomed: true));
          final cubit = createCubit();
          expect(
            cubit.state.chain.machineHome.validity,
            ZReferenceValidity.valid,
          );

          lifecycleController.add(idle(isHomed: isHomed));
          await Future<void>.delayed(Duration.zero);

          expect(
            cubit.state.chain.machineHome.validity,
            ZReferenceValidity.invalidated,
          );
          expect(
            cubit.state.chain.tlsReference.validity,
            isNot(ZReferenceValidity.valid),
          );
          await lifecycleController.close();
          await cubit.close();
        });
      }

      test('is valid once the controller reports the machine homed', () {
        when(
          () => mockSystemLifecycleCubit.state,
        ).thenReturn(idle(isHomed: true));

        final cubit = createCubit();

        expect(
          cubit.state.chain.machineHome.validity,
          ZReferenceValidity.valid,
        );
        cubit.close();
      });
    });

    test('initial state has no effective envelope', () {
      final cubit = createCubit();
      expect(cubit.state.effectiveEnvelope, isNull);
      expect(cubit.state.hasEffectiveEnvelope, false);
      cubit.close();
    });

    test('computes effective envelope when WCO and max travel available', () {
      // Set up initial state with WCO.
      when(() => mockCoordinatesCubit.state).thenReturn(
        MachineCoordinatesUpdated(
          workPosition: Point.xyz(0, 0, 0),
          machinePosition: Point.xyz(0, 0, 0),
          workCoordinateOffsets: Point.xyz(0.0, 0.0, -50.0),
        ),
      );
      when(() => mockConfigurationCubit.state).thenReturn(
        MachineConfigurationUpdated(
          configuration: MachineConfiguration(
            settings: {
              132: const ConfigurationEntry(index: 132, value: '200.000'),
            },
          ),
        ),
      );

      final cubit = createCubit();

      expect(cubit.state.hasEffectiveEnvelope, true);
      expect(cubit.state.effectiveEnvelope!.availableAbove, 50.0);
      expect(cubit.state.effectiveEnvelope!.availableBelow, 150.0);

      cubit.close();
    });

    test(
      'measures the effective envelope from the derived machine Z range',
      () {
        // Force-origin ($22 bit 3) with Z homing negative ($23 bit 2): the
        // Z range is 0 to +100, so a WCO of +60 leaves 40 above and 60
        // below.
        when(() => mockCoordinatesCubit.state).thenReturn(
          MachineCoordinatesUpdated(
            workPosition: Point.xyz(0, 0, 0),
            machinePosition: Point.xyz(0, 0, 60),
            workCoordinateOffsets: Point.xyz(0.0, 0.0, 60.0),
          ),
        );
        when(() => mockConfigurationCubit.state).thenReturn(
          MachineConfigurationUpdated(
            configuration: MachineConfiguration(
              settings: {
                for (final (index, value) in const [
                  (132, '100'),
                  (22, '9'),
                  (23, '4'),
                ])
                  index: ConfigurationEntry(index: index, value: value),
              },
            ),
          ),
        );

        final cubit = createCubit();

        expect(cubit.state.effectiveEnvelope!.availableAbove, 40.0);
        expect(cubit.state.effectiveEnvelope!.availableBelow, 60.0);
        cubit.close();
      },
    );

    test('no effective envelope when only WCO is known', () {
      when(() => mockCoordinatesCubit.state).thenReturn(
        MachineCoordinatesUpdated(
          workPosition: Point.xyz(0, 0, 0),
          machinePosition: Point.xyz(0, 0, 0),
          workCoordinateOffsets: Point.xyz(0.0, 0.0, -50.0),
        ),
      );

      final cubit = createCubit();

      expect(cubit.state.hasEffectiveEnvelope, false);
      cubit.close();
    });

    test('no effective envelope when only max travel is known', () {
      when(() => mockConfigurationCubit.state).thenReturn(
        MachineConfigurationUpdated(
          configuration: MachineConfiguration(
            settings: {
              132: const ConfigurationEntry(index: 132, value: '200.000'),
            },
          ),
        ),
      );

      final cubit = createCubit();

      expect(cubit.state.hasEffectiveEnvelope, false);
      cubit.close();
    });

    test('tool change invalidates WCS Z and TLO in chain', () async {
      when(() => mockCoordinatesCubit.state).thenReturn(
        MachineCoordinatesUpdated(
          workPosition: Point.xyz(0, 0, 0),
          machinePosition: Point.xyz(0, 0, 0),
          workCoordinateOffsets: Point.xyz(0.0, 0.0, -50.0),
        ),
      );
      when(() => mockConfigurationCubit.state).thenReturn(
        MachineConfigurationUpdated(
          configuration: MachineConfiguration(
            settings: {
              132: const ConfigurationEntry(index: 132, value: '200.000'),
            },
          ),
        ),
      );

      final lifecycleController =
          StreamController<SystemLifecycleState>.broadcast();
      when(
        () => mockSystemLifecycleCubit.stream,
      ).thenAnswer((_) => lifecycleController.stream);

      final cubit = createCubit();

      // WCS Z origin should be valid initially (from WCO).
      expect(cubit.state.chain.wcsZOrigin.validity, ZReferenceValidity.valid);

      // Emit tool change via SystemLifecycleState.
      lifecycleController.add(
        SystemLifecycleState(
          SystemLifecycle.operational(
            activityState: const ActivityToolChanging(),
          ),
          lastKnownActivityState: const ActivityToolChanging(),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(
        cubit.state.chain.wcsZOrigin.validity,
        ZReferenceValidity.invalidated,
      );
      expect(
        cubit.state.chain.currentTlo.validity,
        ZReferenceValidity.invalidated,
      );

      await lifecycleController.close();
      await cubit.close();
    });

    // A touch-off inside a tool change validates the origin, and the next
    // report of the same tool change does not invalidate it again: only an
    // entry into a tool change does, read from the lifecycle's own pair.
    test('a touch-off during a tool change stands through the tool '
        "change's later reports", () async {
      final toolChanging = SystemLifecycleState(
        SystemLifecycle.operational(
          activityState: const ActivityToolChanging(),
        ),
        lastKnownActivityState: const ActivityToolChanging(),
      );
      MachineCoordinatesUpdated offsetAt(double z) => MachineCoordinatesUpdated(
        workPosition: Point.xyz(0, 0, 0),
        machinePosition: Point.xyz(0, 0, 0),
        workCoordinateOffsets: Point.xyz(0.0, 0.0, z),
      );
      when(() => mockCoordinatesCubit.state).thenReturn(offsetAt(-50.0));
      when(() => mockSystemLifecycleCubit.state).thenReturn(toolChanging);
      final lifecycleController =
          StreamController<SystemLifecycleState>.broadcast();
      when(
        () => mockSystemLifecycleCubit.stream,
      ).thenAnswer((_) => lifecycleController.stream);
      final coordController =
          StreamController<MachineCoordinatesState>.broadcast();
      when(
        () => mockCoordinatesCubit.stream,
      ).thenAnswer((_) => coordController.stream);

      // Composed while the machine is already changing tools.
      final cubit = createCubit();
      expect(
        cubit.state.chain.wcsZOrigin.validity,
        ZReferenceValidity.invalidated,
      );

      coordController.add(offsetAt(-40.0));
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.chain.wcsZOrigin.validity, ZReferenceValidity.valid);

      lifecycleController.add(
        SystemLifecycleState(
          SystemLifecycle.operational(
            activityState: const ActivityToolChanging(),
          ),
          lastKnownActivityState: const ActivityToolChanging(),
          isHomed: true,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.chain.wcsZOrigin.validity, ZReferenceValidity.valid);

      await lifecycleController.close();
      await coordController.close();
      await cubit.close();
    });

    test('a tool change on a later connection invalidates the chain, '
        'though the previous link closed mid tool change', () async {
      final coordinates = MachineCoordinatesUpdated(
        workPosition: Point.xyz(0, 0, 0),
        machinePosition: Point.xyz(0, 0, 0),
        workCoordinateOffsets: Point.xyz(0.0, 0.0, -50.0),
      );
      final toolChanging = SystemLifecycleState(
        SystemLifecycle.operational(
          activityState: const ActivityToolChanging(),
        ),
        lastKnownActivityState: const ActivityToolChanging(),
      );
      when(() => mockCoordinatesCubit.state).thenReturn(coordinates);

      final lifecycleController =
          StreamController<SystemLifecycleState>.broadcast();
      when(
        () => mockSystemLifecycleCubit.stream,
      ).thenAnswer((_) => lifecycleController.stream);
      final coordController =
          StreamController<MachineCoordinatesState>.broadcast();
      when(
        () => mockCoordinatesCubit.stream,
      ).thenAnswer((_) => coordController.stream);

      final cubit = createCubit();

      // The link closes while the machine is changing tools.
      lifecycleController.add(toolChanging);
      await Future<void>.delayed(Duration.zero);
      lifecycleController.add(
        SystemLifecycleState(SystemLifecycle.disconnected()),
      );
      coordController.add(const MachineCoordinatesInitial());
      await Future<void>.delayed(Duration.zero);

      // A later connection reports its work offset, then changes tools.
      coordController.add(coordinates);
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.chain.wcsZOrigin.validity, ZReferenceValidity.valid);

      lifecycleController.add(toolChanging);
      await Future<void>.delayed(Duration.zero);

      expect(
        cubit.state.chain.wcsZOrigin.validity,
        ZReferenceValidity.invalidated,
      );

      await lifecycleController.close();
      await coordController.close();
      await cubit.close();
    });

    test('coordinates reset clears effective envelope', () async {
      when(() => mockCoordinatesCubit.state).thenReturn(
        MachineCoordinatesUpdated(
          workPosition: Point.xyz(0, 0, 0),
          machinePosition: Point.xyz(0, 0, 0),
          workCoordinateOffsets: Point.xyz(0.0, 0.0, -50.0),
        ),
      );
      when(() => mockConfigurationCubit.state).thenReturn(
        MachineConfigurationUpdated(
          configuration: MachineConfiguration(
            settings: {
              132: const ConfigurationEntry(index: 132, value: '200.000'),
            },
          ),
        ),
      );

      final coordController =
          StreamController<MachineCoordinatesState>.broadcast();
      when(
        () => mockCoordinatesCubit.stream,
      ).thenAnswer((_) => coordController.stream);

      final cubit = createCubit();
      expect(cubit.state.hasEffectiveEnvelope, true);

      // Disconnect — coordinates go to initial.
      when(
        () => mockCoordinatesCubit.state,
      ).thenReturn(const MachineCoordinatesInitial());
      coordController.add(const MachineCoordinatesInitial());
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.hasEffectiveEnvelope, false);

      await coordController.close();
      await cubit.close();
    });

    // The envelope is a function of the coordinates' work offset and the
    // current configuration (§spec:derived-state): a configuration that
    // stops giving a Z range takes the envelope with it.
    group('a configuration that no longer gives a Z range', () {
      final travel200 = MachineConfigurationUpdated(
        configuration: MachineConfiguration(
          settings: {
            132: const ConfigurationEntry(index: 132, value: '200.000'),
          },
        ),
      );
      final cases = <String, MachineConfigurationState>{
        'one without the Z travel': MachineConfigurationUpdated(
          configuration: MachineConfiguration(),
        ),
        'none at all': const MachineConfigurationInitial(),
      };
      for (final MapEntry(key: name, value: next) in cases.entries) {
        test('leaves no effective envelope when it becomes $name', () async {
          when(() => mockCoordinatesCubit.state).thenReturn(
            MachineCoordinatesUpdated(
              workPosition: Point.xyz(0, 0, 0),
              machinePosition: Point.xyz(0, 0, 0),
              workCoordinateOffsets: Point.xyz(0.0, 0.0, -50.0),
            ),
          );
          when(() => mockConfigurationCubit.state).thenReturn(travel200);
          final configController =
              StreamController<MachineConfigurationState>.broadcast();
          when(
            () => mockConfigurationCubit.stream,
          ).thenAnswer((_) => configController.stream);
          final cubit = createCubit();
          expect(cubit.state.hasEffectiveEnvelope, true);

          when(() => mockConfigurationCubit.state).thenReturn(next);
          configController.add(next);
          await Future<void>.delayed(Duration.zero);

          expect(cubit.state.effectiveEnvelope, isNull);
          await configController.close();
          await cubit.close();
        });
      }
    });

    // A restart reports neither an activity nor a homed state yet: the
    // position the chain rests on is gone all the same.
    test('machine home is invalidated when the activity and the homed '
        'state both become unknown', () async {
      final lifecycleController =
          StreamController<SystemLifecycleState>.broadcast();
      when(
        () => mockSystemLifecycleCubit.stream,
      ).thenAnswer((_) => lifecycleController.stream);
      when(() => mockSystemLifecycleCubit.state).thenReturn(
        SystemLifecycleState(
          SystemLifecycle.operational(),
          lastKnownActivityState: const ActivityIdle(),
          isHomed: true,
        ),
      );
      final cubit = createCubit();
      expect(cubit.state.chain.machineHome.validity, ZReferenceValidity.valid);

      lifecycleController.add(
        SystemLifecycleState(SystemLifecycle.operational()),
      );
      await Future<void>.delayed(Duration.zero);

      expect(
        cubit.state.chain.machineHome.validity,
        ZReferenceValidity.invalidated,
      );
      await lifecycleController.close();
      await cubit.close();
    });

    // §spec:z-axis-reference-chain: machine home is invalidated when the
    // homed state becomes unknown. A phase before operational reports
    // none, so the position the chain rests on is gone.
    for (final MapEntry(key: name, value: phase) in {
      'connecting': SystemLifecycle.connecting(),
      'initializing': SystemLifecycle.initializing(),
    }.entries) {
      test('machine home is invalidated when the lifecycle goes back to '
          '$name', () async {
        final lifecycleController =
            StreamController<SystemLifecycleState>.broadcast();
        when(
          () => mockSystemLifecycleCubit.stream,
        ).thenAnswer((_) => lifecycleController.stream);
        when(() => mockSystemLifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.operational(),
            lastKnownActivityState: const ActivityIdle(),
            isHomed: true,
          ),
        );
        final cubit = createCubit();
        expect(
          cubit.state.chain.machineHome.validity,
          ZReferenceValidity.valid,
        );

        lifecycleController.add(SystemLifecycleState(phase));
        await Future<void>.delayed(Duration.zero);

        expect(
          cubit.state.chain.machineHome.validity,
          ZReferenceValidity.invalidated,
        );
        await lifecycleController.close();
        await cubit.close();
      });
    }

    test('WCO update recomputes effective envelope', () async {
      when(() => mockConfigurationCubit.state).thenReturn(
        MachineConfigurationUpdated(
          configuration: MachineConfiguration(
            settings: {
              132: const ConfigurationEntry(index: 132, value: '200.000'),
            },
          ),
        ),
      );

      final coordController =
          StreamController<MachineCoordinatesState>.broadcast();
      when(
        () => mockCoordinatesCubit.stream,
      ).thenAnswer((_) => coordController.stream);

      final cubit = createCubit();
      expect(cubit.state.hasEffectiveEnvelope, false);

      // WCO arrives.
      final withOffset = MachineCoordinatesUpdated(
        workPosition: Point.xyz(0, 0, 0),
        machinePosition: Point.xyz(0, 0, 0),
        workCoordinateOffsets: Point.xyz(0.0, 0.0, -60.0),
      );
      when(() => mockCoordinatesCubit.state).thenReturn(withOffset);
      coordController.add(withOffset);
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.hasEffectiveEnvelope, true);
      expect(cubit.state.effectiveEnvelope!.availableAbove, 60.0);
      expect(cubit.state.effectiveEnvelope!.availableBelow, 140.0);

      await coordController.close();
      await cubit.close();
    });
  });
}
