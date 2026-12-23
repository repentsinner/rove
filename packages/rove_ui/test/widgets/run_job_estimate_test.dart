import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:rove_ui/rove_ui.dart';

import '../helpers/mock_blocs.dart';
import '../helpers/pump_helpers.dart';
import '../helpers/stub_source.dart';

/// The Current Job pane scales the estimate its view state carries by the
/// run's remaining progress (§spec:execution-time-estimation). The run
/// state holds no profile, so an estimate that arrives during the run
/// shows on the next emit (§spec:memoized-derivations).
void main() {
  final file = GCodeFile(filename: 'job.nc', sizeBytes: 100);
  final startTime = DateTime(2026);

  RunJobViewState midRun({
    Duration? estimatedTotalTime,
    bool elapsedObserved = true,
    double? moveProgress,
  }) => RunJobViewState(
    elapsedObserved: elapsedObserved,
    moveProgress: moveProgress,
    selectedFile: file,
    programExecutionState: ProgramExecutionRunning(
      programFile: file,
      totalCommands: 10,
      commandsSent: 0,
      commandsAcknowledged: 0,
      startTime: startTime,
      lastUpdate: startTime,
      // Line 5 of 10: half the program remains.
      currentLineIndex: 4,
    ),
    estimatedTotalTime: estimatedTotalTime,
  );

  testWidgets('a run shows no remaining time without an estimate, and takes '
      'one that arrives during the run', (tester) async {
    final panelCubit = MockRunJobPanelCubit();
    final source = StubSource(midRun())..stub(panelCubit);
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
    expect(find.text('0m 50s'), findsNothing);

    source.emit(midRun(estimatedTotalTime: const Duration(seconds: 100)));
    await tester.pump();

    // Remaining and the estimated total (elapsed is zero) both read 50 s.
    expect(find.text('0m 50s'), findsNWidgets(2));
  });

  // @spec §spec:derived-state — the panel states no duration the app did
  // not measure: a run it did not watch whole shows no elapsed time, and
  // no total built on it.
  testWidgets('a run the app did not watch whole shows no elapsed time', (
    tester,
  ) async {
    final panelCubit = MockRunJobPanelCubit();
    final source = StubSource(
      midRun(
        estimatedTotalTime: const Duration(seconds: 100),
        elapsedObserved: false,
      ),
    )..stub(panelCubit);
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

    // Remaining is the estimate's, so it shows; elapsed and the total do not.
    expect(find.text('0m 50s'), findsOneWidget);
    expect(find.text('0m 0s'), findsNothing);
  });

  // @spec §spec:derived-state — the panel advances with the cursor along
  // the active move, not only at line reports.
  testWidgets('a run shows its progress along the active move', (tester) async {
    final panelCubit = MockRunJobPanelCubit();
    final source = StubSource(
      midRun(
        estimatedTotalTime: const Duration(seconds: 100),
        moveProgress: 0.25,
      ),
    )..stub(panelCubit);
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

    // A quarter through the motion, not the half the line reports say,
    // and three quarters of the estimate remaining.
    expect(find.text('25.0%'), findsOneWidget);
    expect(find.text('1m 15s'), findsWidgets);
  });
}
