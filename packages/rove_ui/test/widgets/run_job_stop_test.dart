import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:rove_ui/rove_ui.dart';

import '../helpers/mock_blocs.dart';
import '../helpers/pump_helpers.dart';
import '../helpers/stub_source.dart';

/// The Run Job Stop control is offered exactly when a Stop would be sent
/// (§spec:program-execution "Run Control Routing"), loaded job or not: a
/// Stop of motion no run of Rove's owns goes to the controller.
void main() {
  Future<void> pumpRunJob(WidgetTester tester, RunJobViewState state) async {
    final panelCubit = MockRunJobPanelCubit();
    final source = StubSource(state)..stub(panelCubit);
    addTearDown(source.close);
    final fileBloc = MockFileManagementBloc();
    when(() => fileBloc.state).thenReturn(FileManagementState());
    when(() => fileBloc.stream).thenAnswer((_) => const Stream.empty());
    await pumpWithProviders(
      tester,
      const RunJob(),
      runJobPanelCubit: panelCubit,
      fileManagementBloc: fileBloc,
    );
  }

  FilledButton stopButton(WidgetTester tester) => tester.widget<FilledButton>(
    find.ancestor(
      of: find.text('Stop Job'),
      matching: find.byWidgetPredicate((w) => w is FilledButton),
    ),
  );

  testWidgets('Stop is offered with no job loaded while the controller holds', (
    tester,
  ) async {
    await pumpRunJob(
      tester,
      const RunJobViewState(
        activityState: ActivityHolding(phase: HoldPhase.complete),
        capabilities: {MachineCapability.canAbort},
      ),
    );

    expect(stopButton(tester).onPressed, isNotNull);
  });

  /// @spec §spec:capability-provenance — with no run of the app's, Stop
  /// takes its enabled state from canAbort
  testWidgets('Stop is not offered for a hold the controller offers no '
      'abort for', (tester) async {
    await pumpRunJob(
      tester,
      const RunJobViewState(
        activityState: ActivityHolding(phase: HoldPhase.complete),
      ),
    );

    expect(stopButton(tester).onPressed, isNull);
  });

  testWidgets('Stop is not offered with no job loaded on an idle machine', (
    tester,
  ) async {
    await pumpRunJob(
      tester,
      const RunJobViewState(
        activityState: ActivityIdle(),
        capabilities: {MachineCapability.canAbort},
      ),
    );

    expect(stopButton(tester).onPressed, isNull);
  });
}
