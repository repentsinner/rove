import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_ui/rove_ui.dart';

import '../helpers/mock_blocs.dart';
import '../helpers/pump_helpers.dart';

void main() {
  group('Profile empty state', () {
    late MockSystemLifecycleCubit lifecycleCubit;
    late MockProfileManagementBloc profileBloc;

    setUp(() {
      lifecycleCubit = MockSystemLifecycleCubit();
      profileBloc = MockProfileManagementBloc();
      when(() => lifecycleCubit.state).thenReturn(disconnectedState());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());
    });

    testWidgets('shows Create Profile button when ProfileManagementEmpty', (
      tester,
    ) async {
      when(() => profileBloc.state).thenReturn(const ProfileManagementEmpty());
      when(() => profileBloc.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const SessionInitialization(),
        lifecycleCubit: lifecycleCubit,
        profileBloc: profileBloc,
      );

      expect(find.text('Create Profile'), findsOneWidget);
      // The button should be enabled (tappable)
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Create Profile'),
      );
      expect(button.onPressed, isNotNull);
    });

    testWidgets('shows profile selector when profiles exist but none active', (
      tester,
    ) async {
      when(() => profileBloc.state).thenReturn(
        ProfileManagementLoaded(
          profiles: [
            MachineProfile(
              id: '1',
              name: 'CNC Router',
              controllerAddress: 'ws://localhost:81',
            ),
            MachineProfile(
              id: '2',
              name: 'Laser',
              controllerAddress: 'ws://localhost:82',
            ),
          ],
          activeProfile: null,
        ),
      );
      when(() => profileBloc.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const SessionInitialization(),
        lifecycleCubit: lifecycleCubit,
        profileBloc: profileBloc,
      );

      // Should show dropdown, not connect button
      expect(find.byType(DropdownButton<MachineProfile>), findsOneWidget);
      expect(find.text('Select a profile'), findsOneWidget);

      // Dropdown renders at the compact density (matching the
      // DropdownButtonFormField dropdowns), not Material's 48px default.
      final dropdown = tester.widget<DropdownButton<MachineProfile>>(
        find.byType(DropdownButton<MachineProfile>),
      );
      expect(dropdown.isDense, isTrue);
    });

    testWidgets('shows connect button when profile is active', (tester) async {
      when(() => profileBloc.state).thenReturn(
        ProfileManagementLoaded(
          profiles: const [],
          activeProfile: MachineProfile(
            id: '1',
            name: 'Test CNC',
            controllerAddress: 'ws://localhost:81',
          ),
        ),
      );
      when(() => profileBloc.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const SessionInitialization(),
        lifecycleCubit: lifecycleCubit,
        profileBloc: profileBloc,
      );

      // Persistent selector names the active profile; static Connect label.
      expect(find.byType(DropdownButton<MachineProfile>), findsOneWidget);
      expect(find.text('Connect'), findsOneWidget);
    });
  });

  group('Gap 1 – Connect/Disconnect enablement', () {
    late MockSystemLifecycleCubit lifecycleCubit;
    late MockProfileManagementBloc profileBloc;

    setUp(() {
      lifecycleCubit = MockSystemLifecycleCubit();
      profileBloc = MockProfileManagementBloc();

      // Profile loaded with an active profile
      when(() => profileBloc.state).thenReturn(
        ProfileManagementLoaded(
          profiles: const [],
          activeProfile: MachineProfile(
            id: '1',
            name: 'Test CNC',
            controllerAddress: 'ws://localhost:81',
          ),
        ),
      );
      when(() => profileBloc.stream).thenAnswer((_) => const Stream.empty());
    });

    testWidgets('disabled during connecting phase', (tester) async {
      when(() => lifecycleCubit.state).thenReturn(connectingState());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const SessionInitialization(),
        lifecycleCubit: lifecycleCubit,
        profileBloc: profileBloc,
      );

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Connecting...'),
      );
      expect(button.onPressed, isNull);
    });

    testWidgets('disabled during initializing phase', (tester) async {
      when(() => lifecycleCubit.state).thenReturn(initializingState());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const SessionInitialization(),
        lifecycleCubit: lifecycleCubit,
        profileBloc: profileBloc,
      );

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Initializing...'),
      );
      expect(button.onPressed, isNull);
    });

    testWidgets('enabled when disconnected with profile', (tester) async {
      when(() => lifecycleCubit.state).thenReturn(disconnectedState());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const SessionInitialization(),
        lifecycleCubit: lifecycleCubit,
        profileBloc: profileBloc,
      );

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Connect'),
      );
      expect(button.onPressed, isNotNull);
    });

    testWidgets('enabled when operational (shows Disconnect)', (tester) async {
      when(() => lifecycleCubit.state).thenReturn(operationalIdle());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const SessionInitialization(),
        lifecycleCubit: lifecycleCubit,
        profileBloc: profileBloc,
      );

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Disconnect'),
      );
      expect(button.onPressed, isNotNull);
    });
  });

  group('Connect button during transient profile states', () {
    late MockSystemLifecycleCubit lifecycleCubit;
    late MockProfileManagementBloc profileBloc;

    setUp(() {
      lifecycleCubit = MockSystemLifecycleCubit();
      profileBloc = MockProfileManagementBloc();
      when(() => lifecycleCubit.state).thenReturn(disconnectedState());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());
    });

    testWidgets(
      'shows connect button during ProfileManagementOperationInProgress',
      (tester) async {
        when(() => profileBloc.state).thenReturn(
          ProfileManagementOperationInProgress(
            operation: 'update',
            profiles: const [],
            activeProfile: MachineProfile(
              id: '1',
              name: 'Test CNC',
              controllerAddress: 'ws://localhost:81',
            ),
          ),
        );
        when(() => profileBloc.stream).thenAnswer((_) => const Stream.empty());

        await pumpWithProviders(
          tester,
          const SessionInitialization(),
          lifecycleCubit: lifecycleCubit,
          profileBloc: profileBloc,
        );

        expect(find.text('Connect'), findsOneWidget);
      },
    );
  });

  group('Gap 2 – Home Machine enablement', () {
    late MockSystemLifecycleCubit lifecycleCubit;
    late MockHomingBloc homingBloc;

    setUp(() {
      lifecycleCubit = MockSystemLifecycleCubit();
      homingBloc = MockHomingBloc();
      when(() => homingBloc.stream).thenAnswer((_) => const Stream.empty());
    });

    testWidgets('disabled when disconnected', (tester) async {
      when(() => lifecycleCubit.state).thenReturn(disconnectedState());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());
      when(() => homingBloc.state).thenReturn(const HomingIdle());

      await pumpWithProviders(
        tester,
        const SessionInitialization(),
        lifecycleCubit: lifecycleCubit,
        homingBloc: homingBloc,
      );

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Home Machine'),
      );
      expect(button.onPressed, isNull);
    });

    testWidgets('enabled when operational + idle + HomingIdle', (tester) async {
      when(() => lifecycleCubit.state).thenReturn(operationalIdle());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());
      when(() => homingBloc.state).thenReturn(const HomingIdle());

      await pumpWithProviders(
        tester,
        const SessionInitialization(),
        lifecycleCubit: lifecycleCubit,
        homingBloc: homingBloc,
      );

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Home Machine'),
      );
      expect(button.onPressed, isNotNull);
    });

    testWidgets('enabled when operational + alarm + HomingIdle', (
      tester,
    ) async {
      when(() => lifecycleCubit.state).thenReturn(operationalAlarm());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());
      when(() => homingBloc.state).thenReturn(const HomingIdle());

      await pumpWithProviders(
        tester,
        const SessionInitialization(),
        lifecycleCubit: lifecycleCubit,
        homingBloc: homingBloc,
      );

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Home Machine'),
      );
      expect(button.onPressed, isNotNull);
    });

    testWidgets('disabled when operational + idle + HomingInProgress', (
      tester,
    ) async {
      when(() => lifecycleCubit.state).thenReturn(operationalIdle());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());
      when(() => homingBloc.state).thenReturn(const HomingInProgress());

      await pumpWithProviders(
        tester,
        const SessionInitialization(),
        lifecycleCubit: lifecycleCubit,
        homingBloc: homingBloc,
      );

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Home Machine'),
      );
      expect(button.onPressed, isNull);
    });

    // The control and the homing request read one predicate
    // (HomingPolicy.canHome).
    for (final (safety, enabled) in const [
      (SafetyAlarm(code: 11), true),
      (SafetyOk(), false),
    ]) {
      testWidgets('initializing + $safety: enabled is $enabled', (
        tester,
      ) async {
        when(() => lifecycleCubit.state).thenReturn(
          SystemLifecycleState(
            SystemLifecycle.initializing(),
            lastKnownSafetyState: safety,
          ),
        );
        when(
          () => lifecycleCubit.stream,
        ).thenAnswer((_) => const Stream.empty());
        when(() => homingBloc.state).thenReturn(const HomingIdle());

        await pumpWithProviders(
          tester,
          const SessionInitialization(),
          lifecycleCubit: lifecycleCubit,
          homingBloc: homingBloc,
        );

        final button = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Home Machine'),
        );
        expect(button.onPressed != null, enabled);
      });
    }

    testWidgets('disabled when operational + running', (tester) async {
      when(() => lifecycleCubit.state).thenReturn(operationalRunning());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());
      when(() => homingBloc.state).thenReturn(const HomingIdle());

      await pumpWithProviders(
        tester,
        const SessionInitialization(),
        lifecycleCubit: lifecycleCubit,
        homingBloc: homingBloc,
      );

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Home Machine'),
      );
      expect(button.onPressed, isNull);
    });
  });

  group('Gap 3 – Probe Surface enablement', () {
    late MockSystemLifecycleCubit lifecycleCubit;

    setUp(() {
      lifecycleCubit = MockSystemLifecycleCubit();
    });

    testWidgets('disabled when disconnected', (tester) async {
      when(() => lifecycleCubit.state).thenReturn(disconnectedState());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const WorkpieceSetup(),
        lifecycleCubit: lifecycleCubit,
      );

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Probe Work Surface'),
      );
      expect(button.onPressed, isNull);
    });

    testWidgets('enabled when operational + idle', (tester) async {
      when(() => lifecycleCubit.state).thenReturn(operationalIdle());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const WorkpieceSetup(),
        lifecycleCubit: lifecycleCubit,
      );

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Probe Work Surface'),
      );
      expect(button.onPressed, isNotNull);
    });

    testWidgets('disabled when operational + running', (tester) async {
      when(() => lifecycleCubit.state).thenReturn(operationalRunning());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const WorkpieceSetup(),
        lifecycleCubit: lifecycleCubit,
      );

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Probe Work Surface'),
      );
      expect(button.onPressed, isNull);
    });
  });

  group('Gap 4 – Work Zero enablement', () {
    late MockSystemLifecycleCubit lifecycleCubit;

    setUp(() {
      lifecycleCubit = MockSystemLifecycleCubit();
    });

    testWidgets('disabled when disconnected', (tester) async {
      when(() => lifecycleCubit.state).thenReturn(disconnectedState());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const WorkpieceSetup(),
        lifecycleCubit: lifecycleCubit,
      );

      final buttons = tester
          .widgetList<FilledButton>(find.widgetWithText(FilledButton, 'X Zero'))
          .toList();
      expect(buttons, hasLength(1));
      expect(buttons.first.onPressed, isNull);
    });

    testWidgets('enabled when canSetWorkOffset (operational idle) and the '
        'active WCS is reported', (tester) async {
      // Capability-gated, not backend-gated (§spec:work-coordinate-control):
      // the state adapter advertises canSetWorkOffset in idle.
      when(() => lifecycleCubit.state).thenReturn(operationalIdle());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());
      final coordinates = MockMachineCoordinatesCubit();
      when(() => coordinates.state).thenReturn(
        const MachineCoordinatesUpdated(
          workPosition: null,
          machinePosition: null,
          workCoordinateSystem: WorkCoordinateSystem.g54,
        ),
      );
      when(() => coordinates.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const WorkpieceSetup(),
        lifecycleCubit: lifecycleCubit,
        coordinatesCubit: coordinates,
      );

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'X Zero'),
      );
      expect(button.onPressed, isNotNull);
    });

    testWidgets('disabled while running (no canSetWorkOffset)', (tester) async {
      // Work-zero runs through the interpreter/parser, available only when
      // the machine is idle — a running job has no canSetWorkOffset.
      when(() => lifecycleCubit.state).thenReturn(operationalRunning());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const WorkpieceSetup(),
        lifecycleCubit: lifecycleCubit,
      );

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'X Zero'),
      );
      expect(button.onPressed, isNull);
    });
  });

  group('Jogging refinement – JoggingDisabled guard', () {
    late MockSystemLifecycleCubit lifecycleCubit;
    late MockJoggingBloc joggingBloc;

    setUp(() {
      lifecycleCubit = MockSystemLifecycleCubit();
      joggingBloc = MockJoggingBloc();
    });

    testWidgets('jog buttons disabled when JoggingDisabled', (tester) async {
      when(() => lifecycleCubit.state).thenReturn(operationalIdle());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());
      when(
        () => joggingBloc.state,
      ).thenReturn(JoggingDisabled(settings: JogSettings.defaultSettings));
      when(() => joggingBloc.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const WorkpieceSetup(),
        lifecycleCubit: lifecycleCubit,
        joggingBloc: joggingBloc,
      );

      // Z+ button should be disabled
      final zPlusButton = tester.widget<FilledButton>(
        find.descendant(
          of: find.byTooltip('Z+'),
          matching: find.byType(FilledButton),
        ),
      );
      expect(zPlusButton.onPressed, isNull);
    });

    testWidgets('jog buttons enabled when JoggingReady + operational idle', (
      tester,
    ) async {
      when(() => lifecycleCubit.state).thenReturn(operationalIdle());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());
      when(
        () => joggingBloc.state,
      ).thenReturn(JoggingReady(settings: defaultJogSettings()));
      when(() => joggingBloc.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const WorkpieceSetup(),
        lifecycleCubit: lifecycleCubit,
        joggingBloc: joggingBloc,
      );

      // Z+ button should be enabled
      final zPlusButton = tester.widget<FilledButton>(
        find.descendant(
          of: find.byTooltip('Z+'),
          matching: find.byType(FilledButton),
        ),
      );
      expect(zPlusButton.onPressed, isNotNull);
    });
  });
}
