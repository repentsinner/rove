import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:rove_ui/rove_ui.dart';

import '../../../helpers/mock_blocs.dart';
import '../../../helpers/pump_helpers.dart';

class _MockPinnedStatusItemsCubit extends MockCubit<PinnedStatusItemsState>
    implements PinnedStatusItemsCubit {}

class _MockPinnedSamplesCubit extends MockCubit<PinnedSamplesState>
    implements PinnedSamplesCubit {}

/// The view model's state for [lifecycle], with the Status tree it builds.
MachineStatePanelState _panelState(SystemLifecycleState lifecycle) =>
    MachineStatePanelState(
      lifecycle: lifecycle,
      coordinates: const MachineCoordinatesInitial(),
      performance: const MachinePerformanceInitial(),
      safety: const MachineSafetyInitial(),
      settings: const SettingsManagementInitial(),
      configuration: const MachineConfigurationInitial(),
      systemInfo: const MachineSystemInfoInitial(),
      statusItems: MachineStateHierarchyBuilder.buildHierarchy(
        coordinatesState: const MachineCoordinatesInitial(),
        lifecycleState: lifecycle,
        performanceState: const MachinePerformanceInitial(),
        safetyState: const MachineSafetyInitial(),
        systemInfoState: const MachineSystemInfoInitial(),
      ),
    );

/// The Status row a panel with no controller facts shows.
const _disconnectedStatus = 'Connect to machine for state information';

/// The Status row of [_operational].
const _operationalStatus = 'SafetyOk / ActivityIdle';

SystemLifecycleState _operational() => SystemLifecycleState(
  SystemLifecycle.operational(),
  lastKnownSafetyState: const SafetyOk(),
  lastKnownActivityState: const ActivityIdle(),
);

/// The cubits the Status panel reads, with the panel state under the
/// test's control.
class _Harness {
  _Harness(MachineStatePanelState initial) {
    whenListen(panel, panelStates.stream, initialState: initial);
    when(() => pinned.state).thenReturn(const PinnedStatusItemsState());
    whenListen(pinned, const Stream<PinnedStatusItemsState>.empty());
    when(() => samples.state).thenReturn(const PinnedSamplesState());
    whenListen(samples, const Stream<PinnedSamplesState>.empty());
  }

  /// Starts unfocused (the controller's default): the panel is off-tab.
  final lifecycle = PanelLifecycleController();

  /// The view-model emits a fresh aggregate state on every 125 Hz status
  /// tick; a controller lets the test own the timing.
  final panelStates = StreamController<MachineStatePanelState>.broadcast();
  final panel = MockMachineStatePanelCubit();
  final pinned = _MockPinnedStatusItemsCubit();
  final samples = _MockPinnedSamplesCubit();

  Future<void> close() => panelStates.close();

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          extensions: <ThemeExtension>[
            defaultTestWorkbenchTheme,
            RoveDomainTheme.defaults(),
          ],
        ),
        home: Scaffold(
          body: MultiBlocProvider(
            providers: [
              BlocProvider<MachineStatePanelCubit>.value(value: panel),
              BlocProvider<PinnedStatusItemsCubit>.value(value: pinned),
              BlocProvider<PinnedSamplesCubit>.value(value: samples),
            ],
            child: HierarchicalMachineStateView(lifecycle: lifecycle),
          ),
        ),
      ),
    );
    await tester.pump();
  }
}

void main() {
  testWidgets('an unfocused panel does not rebuild on a new panel state; '
      'focusing rebuilds once with the latest state', (tester) async {
    final harness = _Harness(_panelState(disconnectedState()));
    await harness.pump(tester);
    expect(find.text(_disconnectedStatus), findsOneWidget);

    // Each build reads the pinned keys; use that read as a rebuild probe.
    // Clear the initial-build interaction so the next assertions count only
    // rebuilds triggered after this point.
    clearInteractions(harness.pinned);

    // A new panel state arrives while the panel is off-tab. The build is
    // gated on focus, so the view does not rebuild and reads no pins.
    harness.panelStates.add(_panelState(_operational()));
    await tester.pump();
    verifyNever(() => harness.pinned.state);

    // Refocusing the panel rebuilds exactly once, picking up the latest state.
    harness.lifecycle.focused = true;
    await tester.pump();
    verify(() => harness.pinned.state).called(1);
    expect(find.text(_operationalStatus), findsOneWidget);
    expect(find.text(_disconnectedStatus), findsNothing);

    await harness.close();
  });

  testWidgets('a panel hidden while operational shows the disconnected '
      'presentation when it returns after the link dropped', (tester) async {
    final harness = _Harness(_panelState(_operational()));
    harness.lifecycle.focused = true;
    await harness.pump(tester);
    expect(find.text(_operationalStatus), findsOneWidget);

    // The operator leaves the Status tab, and the link drops. A closed
    // link sends no further report, so this is the cubit's last emit.
    harness.lifecycle.focused = false;
    await tester.pump();
    harness.panelStates.add(_panelState(disconnectedState()));
    await tester.pump();

    harness.lifecycle.focused = true;
    await tester.pump();
    expect(find.text(_disconnectedStatus), findsOneWidget);
    expect(find.text(_operationalStatus), findsNothing);

    await harness.close();
  });

  testWidgets('a focused panel does not rebuild for a state that keeps its '
      'Status rows', (tester) async {
    final initial = _panelState(_operational());
    final harness = _Harness(initial);
    harness.lifecycle.focused = true;
    await harness.pump(tester);
    clearInteractions(harness.pinned);

    // A settings change re-emits the view model with the same row list.
    harness.panelStates.add(
      MachineStatePanelState(
        lifecycle: initial.lifecycle,
        coordinates: initial.coordinates,
        performance: initial.performance,
        safety: initial.safety,
        settings: const SettingsManagementError(),
        configuration: initial.configuration,
        systemInfo: initial.systemInfo,
        statusItems: initial.statusItems,
      ),
    );
    await tester.pump();
    verifyNever(() => harness.pinned.state);

    await harness.close();
  });
}
