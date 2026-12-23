import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_ui/rove_ui.dart';

import '../helpers/mock_blocs.dart';
import '../helpers/pump_helpers.dart';

/// @spec §spec:linuxcnc-display-supplant — the Manual Control pane carries
/// manual spindle and coolant controls for tool setup and warm-up. They are
/// enabled only while the machine is operational and send the typed
/// [ManualSpindleCommand] / [CoolantCommand].
void main() {
  group('WorkpieceSetup Spindle & Coolant', () {
    late MockSystemLifecycleCubit lifecycleCubit;
    late MockProfileManagementBloc profileBloc;
    late MockMachineSafetyCubit safetyCubit;
    late MockCommunicationService commService;

    setUp(() {
      lifecycleCubit = MockSystemLifecycleCubit();
      profileBloc = MockProfileManagementBloc();
      safetyCubit = MockMachineSafetyCubit();
      commService = MockCommunicationService();
      when(() => profileBloc.state).thenReturn(const ProfileManagementEmpty());
      when(() => profileBloc.stream).thenAnswer((_) => const Stream.empty());
      when(
        () => commService.connectionStateStream,
      ).thenAnswer((_) => const Stream.empty());
      when(
        () => commService.sendTypedCommand(any()),
      ).thenAnswer((_) async => true);
    });

    setUpAll(() {
      registerFallbackValue(
        const ManualSpindleCommand(SpindleDirection.clockwise),
      );
      registerFallbackValue(
        const CoolantCommand(CoolantChannel.flood, on: true),
      );
    });

    void stubLifecycle({required bool operational}) {
      when(() => lifecycleCubit.state).thenReturn(
        operational ? operationalWithManualControls() : disconnectedState(),
      );
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());
    }

    void stubSafety({
      bool spindleRunning = false,
      bool floodActive = false,
      bool mistActive = false,
    }) {
      when(() => safetyCubit.state).thenReturn(
        MachineSafetyUpdated(
          SafetyProjectionUpdate(
            spindleRunning: spindleRunning,
            floodActive: floodActive,
            mistActive: mistActive,
            coolantActive: floodActive || mistActive,
          ),
        ),
      );
      when(() => safetyCubit.stream).thenAnswer((_) => const Stream.empty());
    }

    /// The manual-output selector: the segmented control holding Spindle.
    final outputs = find
        .ancestor(
          of: find.text('Spindle'),
          matching: find.byWidgetPredicate((w) => w is SegmentedButton),
        )
        .first;

    /// The names of the outputs the selector shows as on.
    Set<String> lit(WidgetTester tester) => {
      for (final value
          in tester.widget<SegmentedButton<Object>>(outputs).selected)
        (value as Enum).name,
    };

    Future<void> tapOutput(WidgetTester tester, String label) async {
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
    }

    Future<void> pump(WidgetTester tester) => pumpWithProviders(
      tester,
      const WorkpieceSetup(),
      lifecycleCubit: lifecycleCubit,
      profileBloc: profileBloc,
      machineSafetyCubit: safetyCubit,
      communicationService: commService,
    );

    testWidgets('renders the Spindle & Coolant subsection', (tester) async {
      stubLifecycle(operational: true);
      stubSafety();
      await pump(tester);

      expect(find.text('Spindle & Coolant'), findsOneWidget);
      expect(find.text('Spindle'), findsOneWidget);
      expect(find.text('Flood'), findsOneWidget);
      expect(find.text('Mist'), findsOneWidget);
    });

    testWidgets('Spindle sends a clockwise ManualSpindleCommand', (
      tester,
    ) async {
      stubLifecycle(operational: true);
      stubSafety();
      await pump(tester);

      await tapOutput(tester, 'Spindle');
      verify(
        () => commService.sendTypedCommand(
          any(
            that: isA<ManualSpindleCommand>().having(
              (c) => c.direction,
              'direction',
              SpindleDirection.clockwise,
            ),
          ),
        ),
      ).called(1);
    });

    testWidgets('Flood sends a CoolantCommand turning flood on', (
      tester,
    ) async {
      stubLifecycle(operational: true);
      stubSafety();
      await pump(tester);

      await tester.ensureVisible(find.text('Flood'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Flood'));
      verify(
        () => commService.sendTypedCommand(
          any(
            that: isA<CoolantCommand>()
                .having((c) => c.channel, 'channel', CoolantChannel.flood)
                .having((c) => c.on, 'on', true),
          ),
        ),
      ).called(1);
    });

    testWidgets('Mist with flood on sends only the mist channel', (
      tester,
    ) async {
      stubLifecycle(operational: true);
      stubSafety(floodActive: true);
      await pump(tester);

      await tester.ensureVisible(find.text('Mist'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mist'));
      verify(
        () => commService.sendTypedCommand(
          const CoolantCommand(CoolantChannel.mist, on: true),
        ),
      ).called(1);
      verifyNoMoreInteractions(commService);
    });

    testWidgets('a running spindle lights only the Spindle toggle', (
      tester,
    ) async {
      stubLifecycle(operational: true);
      stubSafety(spindleRunning: true);
      await pump(tester);

      expect(lit(tester), {'spindle'});
    });

    testWidgets('Spindle while running sends spindle off and nothing else', (
      tester,
    ) async {
      stubLifecycle(operational: true);
      stubSafety(spindleRunning: true, floodActive: true);
      await pump(tester);

      await tapOutput(tester, 'Spindle');
      verify(
        () => commService.sendTypedCommand(
          const ManualSpindleCommand(SpindleDirection.off),
        ),
      ).called(1);
      verifyNoMoreInteractions(commService);
    });

    /// One pattern for every manual output: spindle, flood and mist are
    /// segments of one selector, not a mix of buttons and toggles.
    testWidgets('shows spindle, flood and mist as one selector', (
      tester,
    ) async {
      stubLifecycle(operational: true);
      stubSafety();
      await pump(tester);

      expect(outputs, findsOneWidget);
      for (final label in const ['Spindle', 'Flood', 'Mist']) {
        expect(
          find.descendant(of: outputs, matching: find.text(label)),
          findsOneWidget,
        );
      }
      expect(find.text('Stop'), findsNothing);
    });

    testWidgets('flood-on lights only the Flood toggle, not Mist', (
      tester,
    ) async {
      stubLifecycle(operational: true);
      stubSafety(floodActive: true);
      await pump(tester);

      expect(lit(tester), {'flood'});
    });

    testWidgets('mist-on lights only the Mist toggle, not Flood', (
      tester,
    ) async {
      stubLifecycle(operational: true);
      stubSafety(mistActive: true);
      await pump(tester);

      expect(lit(tester), {'mist'});
    });

    /// @spec §spec:state-management — the controls read the lifecycle's
    /// capabilities, which a backend without the commands does not advertise
    testWidgets('controls disable on a machine that does not advertise '
        'them', (tester) async {
      when(() => lifecycleCubit.state).thenReturn(operationalIdle());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());
      stubSafety(spindleRunning: true);
      await pump(tester);

      for (final label in const ['Spindle', 'Flood', 'Mist']) {
        final button = tester.widget<ButtonStyleButton>(
          find.ancestor(
            of: find.text(label),
            matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
          ),
        );
        expect(button.onPressed, isNull, reason: label);
      }
      verifyNever(() => commService.translates(any()));
    });

    testWidgets('controls disable when the machine is not operational', (
      tester,
    ) async {
      stubLifecycle(operational: false);
      stubSafety();
      await pump(tester);

      final spindle = tester.widget<ButtonStyleButton>(
        find.ancestor(
          of: find.text('Spindle'),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        ),
      );
      expect(spindle.onPressed, isNull);
    });

    /// @spec §spec:action-button-semantic-roles — the controls take the
    /// chrome's flat button tiers, which theme no [OutlinedButton].
    testWidgets('renders no unthemed outlined buttons', (tester) async {
      stubLifecycle(operational: true);
      stubSafety();
      await pump(tester);

      expect(find.byType(OutlinedButton), findsNothing);
    });
  });
}
