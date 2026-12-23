import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_ui/rove_ui.dart';

import '../helpers/mock_blocs.dart';
import '../helpers/pump_helpers.dart';

/// §spec:profile-readiness — the connection block is two persistent
/// controls (a profile selector and a connect/disconnect button) present
/// whenever at least one profile exists. Neither appears or disappears
/// with lifecycle state; only their enabled state and the button label
/// derive from the composed ProfileManagement × SystemLifecycle condition.
void main() {
  MachineProfile router() => MachineProfile(
    id: '1',
    name: 'Router',
    controllerAddress: 'ws://localhost:81',
  );

  MachineProfile laser() => MachineProfile(
    id: '2',
    name: 'Laser',
    controllerAddress: 'ws://localhost:82',
  );

  ProfileManagementLoaded twoProfilesActive(MachineProfile active) =>
      ProfileManagementLoaded(
        profiles: [router(), laser()],
        activeProfile: active,
      );

  late MockSystemLifecycleCubit lifecycleCubit;
  late MockProfileManagementBloc profileBloc;

  setUpAll(() {
    registerFallbackValue(const ProfileManagementSwitchRequested('1'));
  });

  setUp(() {
    lifecycleCubit = MockSystemLifecycleCubit();
    profileBloc = MockProfileManagementBloc();
    when(() => profileBloc.stream).thenAnswer((_) => const Stream.empty());
    when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());
  });

  DropdownButton<MachineProfile> selector(WidgetTester tester) =>
      tester.widget<DropdownButton<MachineProfile>>(
        find.byType(DropdownButton<MachineProfile>),
      );

  testWidgets('disconnected: selector visible+enabled naming active profile; '
      'button reads Connect', (tester) async {
    when(() => lifecycleCubit.state).thenReturn(disconnectedState());
    when(() => profileBloc.state).thenReturn(twoProfilesActive(router()));

    await pumpWithProviders(
      tester,
      const SessionInitialization(),
      lifecycleCubit: lifecycleCubit,
      profileBloc: profileBloc,
    );

    // Selector is present and enabled (onChanged != null).
    expect(find.byType(DropdownButton<MachineProfile>), findsOneWidget);
    expect(selector(tester).onChanged, isNotNull);
    // It names the active profile.
    expect(selector(tester).value, router());

    // Static "Connect" label, enabled.
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Connect'),
    );
    expect(button.onPressed, isNotNull);
    expect(find.text('Connect to Router'), findsNothing);
  });

  testWidgets(
    'disconnected: tapping the selector switches the active profile',
    (tester) async {
      when(() => lifecycleCubit.state).thenReturn(disconnectedState());
      when(() => profileBloc.state).thenReturn(twoProfilesActive(router()));
      when(() => profileBloc.add(any())).thenReturn(null);

      await pumpWithProviders(
        tester,
        const SessionInitialization(),
        lifecycleCubit: lifecycleCubit,
        profileBloc: profileBloc,
      );

      await tester.tap(find.byType(DropdownButton<MachineProfile>));
      await tester.pumpAndSettle();
      // Tap the inactive profile in the open menu (last match — the menu
      // overlay entry, not the closed selection).
      await tester.tap(find.text('Laser').last);
      await tester.pumpAndSettle();

      verify(
        () => profileBloc.add(const ProfileManagementSwitchRequested('2')),
      ).called(1);
    },
  );

  testWidgets(
    'operational: selector visible but disabled and still naming active; '
    'button reads Disconnect',
    (tester) async {
      when(() => lifecycleCubit.state).thenReturn(operationalIdle());
      when(() => profileBloc.state).thenReturn(twoProfilesActive(router()));

      await pumpWithProviders(
        tester,
        const SessionInitialization(),
        lifecycleCubit: lifecycleCubit,
        profileBloc: profileBloc,
      );

      // Selector still present, but disabled (onChanged == null).
      expect(find.byType(DropdownButton<MachineProfile>), findsOneWidget);
      expect(selector(tester).onChanged, isNull);
      expect(selector(tester).value, router());

      // Static "Disconnect" label, enabled.
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Disconnect'),
      );
      expect(button.onPressed, isNotNull);
      expect(find.text('Disconnect from Router'), findsNothing);
    },
  );

  testWidgets(
    'neither control appears nor disappears across connect/disconnect',
    (tester) async {
      // Drive the lifecycle through a real stream so the single mounted
      // tree rebuilds on connect (rather than re-pumping a fresh tree).
      final lifecycleController =
          StreamController<SystemLifecycleState>.broadcast();
      addTearDown(lifecycleController.close);
      var current = disconnectedState();
      when(() => lifecycleCubit.state).thenAnswer((_) => current);
      when(
        () => lifecycleCubit.stream,
      ).thenAnswer((_) => lifecycleController.stream);
      when(() => profileBloc.state).thenReturn(twoProfilesActive(router()));

      await pumpWithProviders(
        tester,
        const SessionInitialization(),
        lifecycleCubit: lifecycleCubit,
        profileBloc: profileBloc,
      );

      // Disconnected: both controls present.
      expect(find.byType(DropdownButton<MachineProfile>), findsOneWidget);
      expect(find.text('Connect'), findsOneWidget);

      // Connect (operational): both still present, same widget type.
      current = operationalIdle();
      lifecycleController.add(current);
      await tester.pump();

      expect(find.byType(DropdownButton<MachineProfile>), findsOneWidget);
      expect(find.text('Disconnect'), findsOneWidget);

      // Disconnect again: both still present.
      current = disconnectedState();
      lifecycleController.add(current);
      await tester.pump();

      expect(find.byType(DropdownButton<MachineProfile>), findsOneWidget);
      expect(find.text('Connect'), findsOneWidget);
    },
  );

  testWidgets(
    'connecting: selector disabled naming active; button is lifecycle-driven',
    (tester) async {
      when(() => lifecycleCubit.state).thenReturn(connectingState());
      when(() => profileBloc.state).thenReturn(twoProfilesActive(router()));

      await pumpWithProviders(
        tester,
        const SessionInitialization(),
        lifecycleCubit: lifecycleCubit,
        profileBloc: profileBloc,
      );

      expect(find.byType(DropdownButton<MachineProfile>), findsOneWidget);
      expect(selector(tester).onChanged, isNull);
      expect(selector(tester).value, router());

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Connecting...'),
      );
      expect(button.onPressed, isNull);
    },
  );

  testWidgets('profiles exist but none active: selector enabled with hint; '
      'button reads Connect but is disabled', (tester) async {
    when(() => lifecycleCubit.state).thenReturn(disconnectedState());
    when(() => profileBloc.state).thenReturn(
      ProfileManagementLoaded(
        profiles: [router(), laser()],
        activeProfile: null,
      ),
    );

    await pumpWithProviders(
      tester,
      const SessionInitialization(),
      lifecycleCubit: lifecycleCubit,
      profileBloc: profileBloc,
    );

    expect(find.byType(DropdownButton<MachineProfile>), findsOneWidget);
    expect(selector(tester).onChanged, isNotNull);
    expect(selector(tester).value, isNull);
    expect(find.text('Select a profile'), findsOneWidget);

    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Connect'),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('no profiles: Create Profile button, no selector, no Connect', (
    tester,
  ) async {
    when(() => lifecycleCubit.state).thenReturn(disconnectedState());
    when(() => profileBloc.state).thenReturn(const ProfileManagementEmpty());

    await pumpWithProviders(
      tester,
      const SessionInitialization(),
      lifecycleCubit: lifecycleCubit,
      profileBloc: profileBloc,
    );

    expect(find.text('Create Profile'), findsOneWidget);
    expect(find.byType(DropdownButton<MachineProfile>), findsNothing);
    expect(find.text('Connect'), findsNothing);
    expect(find.text('Disconnect'), findsNothing);
  });
}
