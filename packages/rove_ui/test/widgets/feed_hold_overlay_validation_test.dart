import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:rove_ui/rove_ui.dart';

import '../helpers/mock_blocs.dart';
import '../helpers/pump_helpers.dart';

void main() {
  group('FeedHoldOverlay validation gate (§spec:program-execution)', () {
    late MockFileManagementBloc fileBloc;
    late MockProgramExecutionBloc executionBloc;
    late MockPreRunValidationCubit validationCubit;
    late MockRunJobPanelCubit runJob;

    /// The run panel's start availability: the machine can run a program
    /// and no jog is active, unless [available] says otherwise.
    void startAvailable({bool available = true}) {
      when(() => runJob.state).thenReturn(
        RunJobViewState(
          startRefusal: available ? null : StartRefusal.machineNotReady,
        ),
      );
    }

    final blockingReport = ValidationReport(
      errors: const [
        ValidationError(
          lineIndex: 18,
          commandText: 'M6 T2',
          errorCode: -1,
          description: 'Requested tool 2 not found in the tool table',
          severity: ValidationSeverity.blocking,
          stage: ValidationStage.interpreter,
        ),
      ],
    );

    setUp(() {
      fileBloc = MockFileManagementBloc();
      executionBloc = MockProgramExecutionBloc();
      validationCubit = MockPreRunValidationCubit();
      runJob = MockRunJobPanelCubit();
      when(() => runJob.stream).thenAnswer((_) => const Stream.empty());
      startAvailable();

      when(() => fileBloc.state).thenReturn(
        FileManagementState(
          selectedFile: GCodeFile(filename: 'test.nc', sizeBytes: 100),
        ),
      );
      when(() => fileBloc.stream).thenAnswer((_) => const Stream.empty());
      when(() => executionBloc.state).thenReturn(const ProgramExecutionIdle());
      when(() => executionBloc.stream).thenAnswer((_) => const Stream.empty());
      when(
        () => validationCubit.stream,
      ).thenAnswer((_) => const Stream.empty());
    });

    testWidgets('FAB Start is disabled when validation is blocking', (
      tester,
    ) async {
      when(() => validationCubit.state).thenReturn(
        PreRunValidationCompleted(
          program: _validatedProgram,
          report: blockingReport,
        ),
      );
      when(() => runJob.state).thenReturn(
        const RunJobViewState(startRefusal: StartRefusal.validationBlocked),
      );

      await pumpWithProviders(
        tester,
        const FeedHoldOverlay(),
        fileManagementBloc: fileBloc,
        programExecutionBloc: executionBloc,
        preRunValidationCubit: validationCubit,
        runJobPanelCubit: runJob,
      );

      final button = tester.widget<IconButton>(find.byType(IconButton));
      expect(button.onPressed, isNull);
      expect(button.tooltip, contains('blocked'));
    });

    /// @spec §spec:jogging — every start control reads one start
    /// availability, which a jog withholds
    testWidgets('FAB Start is disabled while the start is unavailable', (
      tester,
    ) async {
      when(() => validationCubit.state).thenReturn(
        PreRunValidationCompleted(
          program: _validatedProgram,
          report: ValidationReport.empty,
        ),
      );
      startAvailable(available: false);

      await pumpWithProviders(
        tester,
        const FeedHoldOverlay(),
        fileManagementBloc: fileBloc,
        programExecutionBloc: executionBloc,
        preRunValidationCubit: validationCubit,
        runJobPanelCubit: runJob,
      );

      final button = tester.widget<IconButton>(find.byType(IconButton));
      expect(button.onPressed, isNull);
    });

    /// @spec §spec:state-management — the control reads the verdict that
    /// refuses the request, and says what lifts it
    testWidgets("FAB Start is disabled until the last run's outcome is "
        'reset, and says so', (tester) async {
      when(() => validationCubit.state).thenReturn(
        PreRunValidationCompleted(
          program: _validatedProgram,
          report: ValidationReport.empty,
        ),
      );
      when(
        () => runJob.state,
      ).thenReturn(const RunJobViewState(startRefusal: StartRefusal.notIdle));

      await pumpWithProviders(
        tester,
        const FeedHoldOverlay(),
        fileManagementBloc: fileBloc,
        programExecutionBloc: executionBloc,
        preRunValidationCubit: validationCubit,
        runJobPanelCubit: runJob,
      );

      final button = tester.widget<IconButton>(find.byType(IconButton));
      expect(button.onPressed, isNull);
      expect(button.tooltip, contains('reset the job'));
    });

    /// @spec §spec:state-management — the tooltip names the refusal the
    /// start gate gives
    group('FAB Start says why the start is refused', () {
      const wording = {
        StartRefusal.machineNotReady: 'the machine is not ready',
        StartRefusal.configurationOwed: 'settings have not loaded',
        StartRefusal.inchReports: 'reports inches',
        StartRefusal.jogActive: 'jog',
        StartRefusal.programNotValidated: 'has not been checked',
      };
      for (final MapEntry(key: refusal, value: words) in wording.entries) {
        testWidgets(refusal.name, (tester) async {
          when(() => validationCubit.state).thenReturn(
            PreRunValidationCompleted(
              program: _validatedProgram,
              report: ValidationReport.empty,
            ),
          );
          when(
            () => runJob.state,
          ).thenReturn(RunJobViewState(startRefusal: refusal));

          await pumpWithProviders(
            tester,
            const FeedHoldOverlay(),
            fileManagementBloc: fileBloc,
            programExecutionBloc: executionBloc,
            preRunValidationCubit: validationCubit,
            runJobPanelCubit: runJob,
          );

          final button = tester.widget<IconButton>(find.byType(IconButton));
          expect(button.onPressed, isNull);
          expect(button.tooltip, contains(words));
        });
      }
    });

    testWidgets('FAB Start is enabled when validation is clean', (
      tester,
    ) async {
      when(() => validationCubit.state).thenReturn(
        PreRunValidationCompleted(
          program: _validatedProgram,
          report: ValidationReport.empty,
        ),
      );

      await pumpWithProviders(
        tester,
        const FeedHoldOverlay(),
        fileManagementBloc: fileBloc,
        programExecutionBloc: executionBloc,
        preRunValidationCubit: validationCubit,
        runJobPanelCubit: runJob,
      );

      final button = tester.widget<IconButton>(find.byType(IconButton));
      expect(button.onPressed, isNotNull);
      expect(button.tooltip, 'Start Job');
    });

    testWidgets('FAB Start is enabled when blocking is overridden', (
      tester,
    ) async {
      // The run-job override is shared reactive state, so the FAB re-enables
      // with it — every start surface reflects one decision.
      when(() => validationCubit.state).thenReturn(
        PreRunValidationCompleted(
          program: _validatedProgram,
          report: blockingReport,
          overridden: true,
        ),
      );

      await pumpWithProviders(
        tester,
        const FeedHoldOverlay(),
        fileManagementBloc: fileBloc,
        programExecutionBloc: executionBloc,
        preRunValidationCubit: validationCubit,
        runJobPanelCubit: runJob,
      );

      final button = tester.widget<IconButton>(find.byType(IconButton));
      expect(button.onPressed, isNotNull);
      expect(button.tooltip, 'Start Job');
    });
  });

  group('FeedHoldOverlay rebuild scope (§spec:widget-rebuild-scope)', () {
    /// @spec §spec:widget-rebuild-scope — the overlay follows the motion
    /// executor while execution progress leaves it untouched
    testWidgets('a hold turns Feed Hold into Resume mid-run', (tester) async {
      final file = GCodeFile(filename: 'test.nc', sizeBytes: 100);
      final fileBloc = MockFileManagementBloc();
      when(
        () => fileBloc.state,
      ).thenReturn(FileManagementState(selectedFile: file));
      when(() => fileBloc.stream).thenAnswer((_) => const Stream.empty());

      final startTime = DateTime(2026);
      final running = ProgramExecutionRunning(
        programFile: file,
        totalCommands: 10,
        commandsSent: 1,
        commandsAcknowledged: 1,
        startTime: startTime,
        lastUpdate: startTime,
      );
      final executionBloc = MockProgramExecutionBloc();
      when(() => executionBloc.state).thenReturn(running);
      when(() => executionBloc.stream).thenAnswer((_) => const Stream.empty());

      final lifecycleUpdates =
          StreamController<SystemLifecycleState>.broadcast();
      addTearDown(lifecycleUpdates.close);
      var lifecycleState = operationalRunning();
      final lifecycle = MockSystemLifecycleCubit();
      when(() => lifecycle.state).thenAnswer((_) => lifecycleState);
      when(() => lifecycle.stream).thenAnswer((_) => lifecycleUpdates.stream);

      await pumpWithProviders(
        tester,
        const FeedHoldOverlay(),
        lifecycleCubit: lifecycle,
        fileManagementBloc: fileBloc,
        programExecutionBloc: executionBloc,
      );
      expect(
        tester.widget<IconButton>(find.byType(IconButton)).tooltip,
        'Feed Hold',
      );

      lifecycleState = SystemLifecycleState(
        SystemLifecycle.operational(
          activityState: const ActivityHolding(phase: HoldPhase.complete),
          capabilities: const {
            MachineCapability.canResume,
            MachineCapability.canAbort,
          },
        ),
      );
      lifecycleUpdates.add(lifecycleState);
      await tester.pump();

      expect(
        tester.widget<IconButton>(find.byType(IconButton)).tooltip,
        'Resume',
      );
    });
  });
}

/// The program the validation states in this file are for. These surfaces
/// read the verdict's findings, not which program it is for.
final _validatedProgram = GCodeFile(filename: 'job.nc', content: 'G0 X0');
