import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_ui/rove_ui.dart';

import '../helpers/mock_blocs.dart';
import '../helpers/pump_helpers.dart';

/// §spec:action-button-semantic-roles — the recoloured action buttons resolve their machine-safety
/// token in the running widget tree (not just in the helper). Guards
/// against the three corrected mis-codings: Home (caution), Disconnect
/// (neutral, not red), Probe (attended, not caution).
void main() {
  final theme = defaultTestWorkbenchTheme;

  Color? background(WidgetTester tester, String label) {
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, label),
    );
    return button.style?.backgroundColor?.resolve(<WidgetState>{});
  }

  Color? foreground(WidgetTester tester, String label) {
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, label),
    );
    return button.style?.foregroundColor?.resolve(<WidgetState>{});
  }

  Color? border(WidgetTester tester, String label) {
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, label),
    );
    return button.style?.side?.resolve(<WidgetState>{})?.color;
  }

  MachineProfile activeProfile() => MachineProfile(
    id: '1',
    name: 'Router',
    controllerAddress: 'ws://localhost:81',
  );

  setUpAll(() {
    registerFallbackValue(const HomingRequested());
  });

  testWidgets('Home Machine is a caution outline (repositionMotion)', (
    tester,
  ) async {
    final lifecycle = MockSystemLifecycleCubit();
    when(() => lifecycle.state).thenReturn(operationalIdle());
    when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());

    final profile = MockProfileManagementBloc();
    when(() => profile.state).thenReturn(
      ProfileManagementLoaded(
        profiles: [activeProfile()],
        activeProfile: activeProfile(),
      ),
    );
    when(() => profile.stream).thenAnswer((_) => const Stream.empty());

    await pumpWithProviders(
      tester,
      const SessionInitialization(),
      lifecycleCubit: lifecycle,
      profileBloc: profile,
    );

    expect(background(tester, 'Home Machine'), theme.sideBarBackground);
    expect(foreground(tester, 'Home Machine'), theme.warningForeground);
    expect(border(tester, 'Home Machine'), theme.warningForeground);
  });

  testWidgets('Disconnect is neutral, not error red', (tester) async {
    final lifecycle = MockSystemLifecycleCubit();
    when(() => lifecycle.state).thenReturn(operationalIdle());
    when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());

    final profile = MockProfileManagementBloc();
    when(() => profile.state).thenReturn(
      ProfileManagementLoaded(
        profiles: [activeProfile()],
        activeProfile: activeProfile(),
      ),
    );
    when(() => profile.stream).thenAnswer((_) => const Stream.empty());

    await pumpWithProviders(
      tester,
      const SessionInitialization(),
      lifecycleCubit: lifecycle,
      profileBloc: profile,
    );

    expect(background(tester, 'Disconnect'), theme.sideBarBackground);
    expect(background(tester, 'Disconnect'), isNot(theme.errorForeground));
    expect(foreground(tester, 'Disconnect'), theme.foreground);
  });

  testWidgets('Probe Work Surface is attended motion (tonal accent fill)', (
    tester,
  ) async {
    final lifecycle = MockSystemLifecycleCubit();
    when(() => lifecycle.state).thenReturn(operationalIdle());
    when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());

    final profile = MockProfileManagementBloc();
    when(() => profile.state).thenReturn(
      ProfileManagementLoaded(
        profiles: [activeProfile()],
        activeProfile: activeProfile(),
      ),
    );
    when(() => profile.stream).thenAnswer((_) => const Stream.empty());

    await pumpWithProviders(
      tester,
      const WorkpieceSetup(),
      lifecycleCubit: lifecycle,
      profileBloc: profile,
    );

    expect(background(tester, 'Probe Work Surface'), theme.focusBorderMuted);
    expect(foreground(tester, 'Probe Work Surface'), theme.foreground);
  });
}
