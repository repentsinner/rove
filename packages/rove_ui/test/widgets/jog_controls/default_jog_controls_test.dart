import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_ui/src/widgets/jog_controls/default_jog_controls.dart';
import 'package:rove_ui/src/widgets/jog_controls/jog_distance_selector.dart';

import '../../helpers/mock_blocs.dart';
import '../../helpers/pump_helpers.dart';

/// Configuration that reports a full work envelope ($130–$132), which
/// with a homed machine gates the Continuous jog segment.
MachineConfiguration _configWithEnvelope() {
  return MachineConfiguration(
    settings: const {
      22: ConfigurationEntry(index: 22, value: '1'),
      130: ConfigurationEntry(index: 130, value: '500'),
      131: ConfigurationEntry(index: 131, value: '500'),
      132: ConfigurationEntry(index: 132, value: '100'),
    },
    isComplete: true,
  );
}

void main() {
  late MockSystemLifecycleCubit lifecycleCubit;
  late MockJoggingBloc joggingBloc;
  late MockMachineConfigurationCubit configCubit;

  setUp(() {
    lifecycleCubit = MockSystemLifecycleCubit();
    joggingBloc = MockJoggingBloc();
    configCubit = MockMachineConfigurationCubit();
  });

  setUpAll(() {
    registerFallbackValue(
      const JoggingSettingsUpdated(mode: JogMode.continuous),
    );
  });

  group('DefaultJogControls', () {
    void stubDefaults(JogMode mode, {bool hasEnvelope = false, bool? isHomed}) {
      when(
        () => lifecycleCubit.state,
      ).thenReturn(operationalIdle(isHomed: isHomed));
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());
      when(() => joggingBloc.state).thenReturn(
        JoggingReady(
          settings: JogSettings(
            selectedDistance: Distance.mm(1.0),
            selectedZDistance: Distance.mm(1.0),
            selectedRatePercent: 1.0,
            mode: mode,
          ),
        ),
      );
      when(() => joggingBloc.stream).thenAnswer((_) => const Stream.empty());
      when(() => configCubit.state).thenReturn(
        hasEnvelope
            ? MachineConfigurationUpdated(configuration: _configWithEnvelope())
            : const MachineConfigurationInitial(),
      );
      when(() => configCubit.stream).thenAnswer((_) => const Stream.empty());
    }

    /// @spec §spec:jogging — the jog controls follow the jogging bloc's
    /// rule as it changes, a run ending with the machine idle included
    testWidgets('the controls re-enable when the rule allows a jog again', (
      tester,
    ) async {
      stubDefaults(JogMode.discrete);
      final availability = StreamController<bool>.broadcast();
      addTearDown(availability.close);
      when(() => joggingBloc.jogAvailable).thenReturn(false);
      when(
        () => joggingBloc.jogAvailableChanges,
      ).thenAnswer((_) => availability.stream);

      await pumpWithProviders(
        tester,
        const DefaultJogControls(),
        lifecycleCubit: lifecycleCubit,
        joggingBloc: joggingBloc,
        configurationCubit: configCubit,
      );
      bool selectorEnabled() => tester
          .widget<JogDistanceSelector>(find.byType(JogDistanceSelector).first)
          .canJog;
      expect(selectorEnabled(), isFalse);

      // The run ended; the machine was already idle.
      availability.add(true);
      await tester.pump();

      expect(selectorEnabled(), isTrue);
    });

    /// @spec §spec:jogging — Step mode shows parallel distance selectors for
    /// XY and Z, no rate selector, and the Step | Continuous toggle.
    testWidgets('step mode renders XY + Z distance selectors', (tester) async {
      stubDefaults(JogMode.discrete);

      await pumpWithProviders(
        tester,
        const DefaultJogControls(),
        lifecycleCubit: lifecycleCubit,
        joggingBloc: joggingBloc,
        configurationCubit: configCubit,
      );

      // Mode toggle
      expect(find.text('Step'), findsOneWidget);
      expect(find.text('Continuous'), findsOneWidget);
      // Axis-specific distance labels
      expect(find.text('XY Jog Distance (mm)'), findsOneWidget);
      expect(find.text('Z Jog Distance (mm)'), findsOneWidget);
      // XY pad + Z direction buttons
      expect(find.text('XY'), findsOneWidget);
      expect(find.byTooltip('Z+'), findsOneWidget);
      expect(find.byTooltip('Z-'), findsOneWidget);
      // No legacy feed rate row
      expect(find.text('Jog Feed Rate (mm/min)'), findsNothing);
      // No percent labels in step mode
      expect(find.text('XY Jog Rate (% of axis max)'), findsNothing);
      expect(find.text('Z Jog Rate (% of axis max)'), findsNothing);
    });

    /// @spec §spec:jogging — Continuous mode shows parallel percent selectors
    /// for XY and Z (shared state) and hides the distance selectors.
    testWidgets('continuous mode renders XY + Z percent selectors', (
      tester,
    ) async {
      stubDefaults(JogMode.continuous);

      await pumpWithProviders(
        tester,
        const DefaultJogControls(),
        lifecycleCubit: lifecycleCubit,
        joggingBloc: joggingBloc,
        configurationCubit: configCubit,
      );

      expect(find.text('XY Jog Rate (% of axis max)'), findsOneWidget);
      expect(find.text('Z Jog Rate (% of axis max)'), findsOneWidget);
      // Distance labels are hidden in continuous mode
      expect(find.text('XY Jog Distance (mm)'), findsNothing);
      expect(find.text('Z Jog Distance (mm)'), findsNothing);
      // Direction widgets still render
      expect(find.text('XY'), findsOneWidget);
      expect(find.byTooltip('Z+'), findsOneWidget);
      expect(find.byTooltip('Z-'), findsOneWidget);
    });

    /// @spec §spec:jogging — Step / Continuous is a single-select radio. Selecting
    /// a mode dispatches [JoggingSettingsUpdated].
    testWidgets('selecting Continuous dispatches the mode update', (
      tester,
    ) async {
      stubDefaults(JogMode.discrete, hasEnvelope: true, isHomed: true);

      await pumpWithProviders(
        tester,
        const DefaultJogControls(),
        lifecycleCubit: lifecycleCubit,
        joggingBloc: joggingBloc,
        configurationCubit: configCubit,
      );

      await tester.tap(find.text('Continuous'));

      verify(
        () => joggingBloc.add(
          const JoggingSettingsUpdated(mode: JogMode.continuous),
        ),
      ).called(1);
    });

    /// @spec §spec:jogging — The Continuous segment is disabled with a tooltip
    /// until the controller reports the machine homed and its envelope,
    /// since hold-jog needs the envelope to bound motion.
    testWidgets('Continuous segment is disabled without a work envelope', (
      tester,
    ) async {
      stubDefaults(JogMode.discrete);

      await pumpWithProviders(
        tester,
        const DefaultJogControls(),
        lifecycleCubit: lifecycleCubit,
        joggingBloc: joggingBloc,
        configurationCubit: configCubit,
      );

      expect(
        segmentByLabel(tester, 'Continuous').onPressed,
        isNull,
        reason: 'Continuous needs a homed machine',
      );
      expect(
        segmentByLabel(tester, 'Step').onPressed,
        isNotNull,
        reason: 'Step is always available when jog is enabled',
      );
      // The disabled Continuous segment carries the explanatory tooltip.
      expect(
        find.byTooltip(
          'Continuous jog waits for the controller to report its homing '
          'settings.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('Continuous segment stays disabled with an envelope on a '
        'machine that is not homed', (tester) async {
      stubDefaults(JogMode.discrete, hasEnvelope: true, isHomed: false);

      await pumpWithProviders(
        tester,
        const DefaultJogControls(),
        lifecycleCubit: lifecycleCubit,
        joggingBloc: joggingBloc,
        configurationCubit: configCubit,
      );

      expect(segmentByLabel(tester, 'Continuous').onPressed, isNull);
    });

    testWidgets('Continuous segment enables once the machine is homed', (
      tester,
    ) async {
      stubDefaults(JogMode.discrete, hasEnvelope: true, isHomed: true);

      await pumpWithProviders(
        tester,
        const DefaultJogControls(),
        lifecycleCubit: lifecycleCubit,
        joggingBloc: joggingBloc,
        configurationCubit: configCubit,
      );

      expect(segmentByLabel(tester, 'Continuous').onPressed, isNotNull);
    });

    /// @spec §spec:linuxcnc-display-supplant — the limit-override recovery
    /// affordance appears only while a limit is tripped, and sends the typed
    /// [OverrideLimitsCommand] so the operator can jog back inside.
    group('limit-override recovery banner', () {
      late MockMachineSafetyCubit safetyCubit;
      late MockCommunicationService commService;

      setUp(() {
        safetyCubit = MockMachineSafetyCubit();
        commService = MockCommunicationService();
        when(
          () => commService.connectionStateStream,
        ).thenAnswer((_) => const Stream.empty());
        when(
          () => commService.sendTypedCommand(any()),
        ).thenAnswer((_) async => true);
      });

      void stubLimit({required bool tripped}) {
        when(() => safetyCubit.state).thenReturn(
          MachineSafetyUpdated(SafetyProjectionUpdate(limitTriggered: tripped)),
        );
        when(() => safetyCubit.stream).thenAnswer((_) => const Stream.empty());
      }

      setUpAll(() {
        registerFallbackValue(const OverrideLimitsCommand());
      });

      testWidgets('hidden when no limit is tripped', (tester) async {
        stubDefaults(JogMode.discrete);
        stubLimit(tripped: false);

        await pumpWithProviders(
          tester,
          const DefaultJogControls(),
          lifecycleCubit: lifecycleCubit,
          joggingBloc: joggingBloc,
          configurationCubit: configCubit,
          machineSafetyCubit: safetyCubit,
          communicationService: commService,
        );

        expect(find.text('Override limits'), findsNothing);
      });

      /// @spec §spec:state-management — the banner reads the lifecycle's
      /// capabilities, which a backend without the command does not
      /// advertise
      testWidgets('hidden on a machine that does not advertise the '
          'override', (tester) async {
        stubDefaults(JogMode.discrete);
        stubLimit(tripped: true);

        await pumpWithProviders(
          tester,
          const DefaultJogControls(),
          lifecycleCubit: lifecycleCubit,
          joggingBloc: joggingBloc,
          configurationCubit: configCubit,
          machineSafetyCubit: safetyCubit,
          communicationService: commService,
        );

        expect(find.text('Override limits'), findsNothing);
      });

      testWidgets('shows and sends OverrideLimitsCommand on a trip', (
        tester,
      ) async {
        stubDefaults(JogMode.discrete);
        when(
          () => lifecycleCubit.state,
        ).thenReturn(operationalWithManualControls());
        stubLimit(tripped: true);

        await pumpWithProviders(
          tester,
          const DefaultJogControls(),
          lifecycleCubit: lifecycleCubit,
          joggingBloc: joggingBloc,
          configurationCubit: configCubit,
          machineSafetyCubit: safetyCubit,
          communicationService: commService,
        );

        expect(find.text('Override limits'), findsOneWidget);
        expect(find.byType(OutlinedButton), findsNothing);

        await tester.tap(find.text('Override limits'));
        verify(
          () => commService.sendTypedCommand(
            any(that: isA<OverrideLimitsCommand>()),
          ),
        ).called(1);
      });
    });
  });
}
