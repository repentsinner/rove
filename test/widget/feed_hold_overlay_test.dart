import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:rove_ui/rove_ui.dart';

class MockProgramExecutionBloc
    extends MockBloc<ProgramExecutionEvent, ProgramExecutionState>
    implements ProgramExecutionBloc {}

class MockFileManagementBloc
    extends MockBloc<FileManagementEvent, FileManagementState>
    implements FileManagementBloc {}

class MockSystemLifecycleCubit extends MockCubit<SystemLifecycleState>
    implements SystemLifecycleCubit {}

class MockPreRunValidationCubit extends MockCubit<PreRunValidationState>
    implements PreRunValidationCubit {}

class MockRunJobPanelCubit extends MockCubit<RunJobViewState>
    implements RunJobPanelCubit {}

final _wbTheme = WorkbenchTheme.fromVscodeColorMap(
  const VscodeColorMap(name: 'Test', baseType: 'vs-dark', colors: {}),
);

final _testTheme = ThemeData(extensions: <ThemeExtension>[_wbTheme]);

void main() {
  group('FeedHoldOverlay', () {
    late MockProgramExecutionBloc mockExecutionBloc;
    late MockFileManagementBloc mockFileBloc;
    late MockSystemLifecycleCubit mockLifecycleCubit;
    late MockPreRunValidationCubit mockValidationCubit;
    late MockRunJobPanelCubit mockRunJobCubit;

    final testFile = GCodeFile(filename: 'test.nc', content: 'G0 X0\n');

    setUp(() {
      mockExecutionBloc = MockProgramExecutionBloc();
      mockFileBloc = MockFileManagementBloc();
      mockLifecycleCubit = MockSystemLifecycleCubit();
      mockValidationCubit = MockPreRunValidationCubit();
      mockRunJobCubit = MockRunJobPanelCubit();
      // A start is available: the machine can run a program, no jog moves.
      whenListen(
        mockRunJobCubit,
        const Stream<RunJobViewState>.empty(),
        initialState: const RunJobViewState(startRefusal: null),
      );
      // Validation clean so the start FAB is not gated (§spec:program-execution).
      whenListen(
        mockValidationCubit,
        const Stream<PreRunValidationState>.empty(),
        initialState: PreRunValidationCompleted(
          program: _validatedProgram,
          report: ValidationReport.empty,
        ),
      );
    });

    Widget buildSubject() {
      return MaterialApp(
        theme: _testTheme,
        home: MultiBlocProvider(
          providers: [
            BlocProvider<ProgramExecutionBloc>.value(value: mockExecutionBloc),
            BlocProvider<FileManagementBloc>.value(value: mockFileBloc),
            BlocProvider<SystemLifecycleCubit>.value(value: mockLifecycleCubit),
            BlocProvider<PreRunValidationCubit>.value(
              value: mockValidationCubit,
            ),
            BlocProvider<RunJobPanelCubit>.value(value: mockRunJobCubit),
          ],
          child: const Scaffold(body: FeedHoldOverlay()),
        ),
      );
    }

    /// Pump the FAB with the machine in a given motion [activity] (the source
    /// of truth for the control's mode, §spec:program-execution) and program
    /// [exec] state. [file] null means no program loaded. The controller
    /// offers [capabilities], every run capability unless a test withholds
    /// one (§spec:capability-provenance).
    Future<void> pumpFab(
      WidgetTester tester, {
      required ActivityState activity,
      ProgramExecutionState exec = const ProgramExecutionIdle(),
      GCodeFile? file,
      Set<MachineCapability> capabilities = const {
        MachineCapability.canPause,
        MachineCapability.canResume,
        MachineCapability.canAbort,
      },
    }) async {
      whenListen(
        mockFileBloc,
        const Stream<FileManagementState>.empty(),
        initialState: FileManagementState(selectedFile: file),
      );
      whenListen(
        mockExecutionBloc,
        const Stream<ProgramExecutionState>.empty(),
        initialState: exec,
      );
      whenListen(
        mockLifecycleCubit,
        const Stream<SystemLifecycleState>.empty(),
        initialState: SystemLifecycleState(
          SystemLifecycle.operational(
            activityState: activity,
            capabilities: capabilities,
          ),
        ),
      );
      await tester.pumpWidget(buildSubject());
    }

    testWidgets('hidden when no file is loaded', (tester) async {
      await pumpFab(tester, activity: const ActivityIdle());

      expect(find.byType(FeedHoldOverlay), findsOneWidget);
      expect(find.byType(IconButton), findsNothing);
    });

    testWidgets('shows caution play when idle with a file', (tester) async {
      await pumpFab(tester, activity: const ActivityIdle(), file: testFile);

      final iconButton = tester.widget<IconButton>(find.byType(IconButton));
      expect(iconButton.onPressed, isNotNull);
      expect(find.byIcon(Symbols.play_circle_rounded), findsOneWidget);
    });

    group('a start blocked by validation', () {
      ValidationReport reportWith({required bool overridable}) =>
          ValidationReport(
            errors: [
              ValidationError(
                lineIndex: 0,
                commandText: 'G1 X1',
                errorCode: -1,
                severity: ValidationSeverity.blocking,
                stage: ValidationStage.characters,
                overridable: overridable,
              ),
            ],
          );

      Future<String?> tooltipFor(
        WidgetTester tester, {
        required bool overridable,
      }) async {
        whenListen(
          mockValidationCubit,
          const Stream<PreRunValidationState>.empty(),
          initialState: PreRunValidationCompleted(
            program: _validatedProgram,
            report: reportWith(overridable: overridable),
          ),
        );
        // The start gate's verdict for that report.
        whenListen(
          mockRunJobCubit,
          const Stream<RunJobViewState>.empty(),
          initialState: const RunJobViewState(
            startRefusal: StartRefusal.validationBlocked,
          ),
        );
        await pumpFab(tester, activity: const ActivityIdle(), file: testFile);
        return tester.widget<IconButton>(find.byType(IconButton)).tooltip;
      }

      testWidgets('offers the override when one would lift it', (tester) async {
        expect(
          await tooltipFor(tester, overridable: true),
          'Start blocked — resolve validation errors or override',
        );
      });

      testWidgets('offers no override when none would lift it', (tester) async {
        expect(
          await tooltipFor(tester, overridable: false),
          'Start blocked — fix the program and load it again',
        );
      });
    });

    testWidgets('tapping in idle state dispatches start event', (tester) async {
      await pumpFab(tester, activity: const ActivityIdle(), file: testFile);
      await tester.tap(find.byType(IconButton));

      verify(
        () => mockExecutionBloc.add(const ProgramExecutionStartRequested()),
      ).called(1);
    });

    testWidgets('shows pause when motion is executing', (tester) async {
      await pumpFab(
        tester,
        activity: const ActivityExecuting(context: ExecutionContext.program),
        file: testFile,
      );

      expect(find.byIcon(Symbols.pause_circle_rounded), findsOneWidget);
      final iconButton = tester.widget<IconButton>(find.byType(IconButton));
      expect(iconButton.onPressed, isNotNull);
    });

    testWidgets('tapping while executing dispatches pause event', (
      tester,
    ) async {
      await pumpFab(
        tester,
        activity: const ActivityExecuting(context: ExecutionContext.program),
        file: testFile,
      );
      await tester.tap(find.byType(IconButton));

      verify(
        () => mockExecutionBloc.add(const ProgramExecutionPauseRequested()),
      ).called(1);
    });

    testWidgets('feed-hold stays live through an interpreter-abort drain', (
      tester,
    ) async {
      // The interpreter aborted, but motion is still executing the read-ahead
      // drain (§spec:linuxcnc-program-execution) — the control follows motion,
      // not the program FSM, so feed-hold remains available.
      await pumpFab(
        tester,
        activity: const ActivityExecuting(context: ExecutionContext.program),
        exec: ProgramExecutionAborting(
          programFile: testFile,
          startTime: DateTime.now(),
          controllerMessage: 'Requested tool 2 not found in the tool table',
        ),
        file: testFile,
      );

      expect(find.byIcon(Symbols.pause_circle_rounded), findsOneWidget);
      final iconButton = tester.widget<IconButton>(find.byType(IconButton));
      expect(iconButton.onPressed, isNotNull);
      expect(iconButton.tooltip, 'Feed Hold');
    });

    /// @spec §spec:capability-provenance — the FAB offers the pause the
    /// controller offers, and shows working where it offers none
    testWidgets('disables feed-hold while the controller offers no pause', (
      tester,
    ) async {
      for (final activity in const <ActivityState>[
        ActivityWaiting(),
        ActivityExecuting(context: ExecutionContext.mdi),
      ]) {
        await pumpFab(
          tester,
          activity: activity,
          file: testFile,
          capabilities: const {MachineCapability.canAbort},
        );

        final iconButton = tester.widget<IconButton>(find.byType(IconButton));
        expect(iconButton.onPressed, isNull, reason: '$activity');
        expect(iconButton.tooltip, 'Working...', reason: '$activity');
      }
    });

    testWidgets('offers feed-hold during a wait the controller takes a '
        'pause in', (tester) async {
      await pumpFab(tester, activity: const ActivityWaiting(), file: testFile);

      final iconButton = tester.widget<IconButton>(find.byType(IconButton));
      expect(iconButton.onPressed, isNotNull);
      expect(iconButton.tooltip, 'Feed Hold');
    });

    testWidgets('disables the FAB while stopping', (tester) async {
      // A Stop is in flight (motion still draining) — no interruptible action.
      await pumpFab(
        tester,
        activity: const ActivityExecuting(context: ExecutionContext.program),
        exec: ProgramExecutionStopping(
          programFile: testFile,
          stopTime: DateTime.now(),
        ),
        file: testFile,
      );

      final iconButton = tester.widget<IconButton>(find.byType(IconButton));
      expect(iconButton.onPressed, isNull);
      expect(find.byIcon(Symbols.hourglass_top_rounded), findsOneWidget);
    });

    testWidgets('shows caution play (Resume) when holding a run', (
      tester,
    ) async {
      await pumpFab(
        tester,
        activity: const ActivityHolding(phase: HoldPhase.complete),
        exec: ProgramExecutionPaused(
          programFile: testFile,
          totalCommands: 1,
          commandsSent: 1,
          commandsAcknowledged: 0,
          startTime: DateTime(2026),
        ),
        file: testFile,
      );

      expect(find.byIcon(Symbols.play_circle_rounded), findsOneWidget);
      final iconButton = tester.widget<IconButton>(find.byType(IconButton));
      expect(iconButton.tooltip, 'Resume');
      expect(iconButton.onPressed, isNotNull);
    });

    testWidgets('names the controller when holding motion no run tracks', (
      tester,
    ) async {
      await pumpFab(
        tester,
        activity: const ActivityHolding(phase: HoldPhase.complete),
        file: testFile,
      );

      final iconButton = tester.widget<IconButton>(find.byType(IconButton));
      expect(iconButton.tooltip, 'Resume controller (not started from Rove)');
      expect(iconButton.onPressed, isNotNull);
    });

    testWidgets('tapping while holding dispatches resume event', (
      tester,
    ) async {
      await pumpFab(
        tester,
        activity: const ActivityHolding(phase: HoldPhase.complete),
        file: testFile,
      );
      await tester.tap(find.byType(IconButton));

      verify(
        () => mockExecutionBloc.add(const ProgramExecutionResumeRequested()),
      ).called(1);
    });

    testWidgets('shows disabled hourglass when starting', (tester) async {
      // Pre-motion transient: Start issued, motion not yet begun.
      await pumpFab(
        tester,
        activity: const ActivityIdle(),
        exec: ProgramExecutionStarting(
          programFile: testFile,
          startTime: DateTime.now(),
        ),
        file: testFile,
      );

      expect(find.byIcon(Symbols.hourglass_top_rounded), findsOneWidget);
      final iconButton = tester.widget<IconButton>(find.byType(IconButton));
      expect(iconButton.onPressed, isNull);
    });

    testWidgets('shows caution play with confirm tooltip during tool change', (
      tester,
    ) async {
      await pumpFab(
        tester,
        activity: const ActivityToolChanging(),
        file: testFile,
      );

      expect(find.byIcon(Symbols.play_circle_rounded), findsOneWidget);
      final iconButton = tester.widget<IconButton>(find.byType(IconButton));
      // Confirm Tool Change releases the machine into unattended job motion
      // (§spec:action-button-semantic-roles) → caution.
      expect(iconButton.color, _wbTheme.warningForeground);
      expect(iconButton.tooltip, 'Confirm Tool Change');
      expect(iconButton.onPressed, isNotNull);
    });

    testWidgets('tapping during tool change dispatches confirm event', (
      tester,
    ) async {
      await pumpFab(
        tester,
        activity: const ActivityToolChanging(),
        file: testFile,
      );
      await tester.tap(find.byType(IconButton));

      verify(
        () =>
            mockExecutionBloc.add(const ProgramExecutionToolChangeConfirmed()),
      ).called(1);
    });

    testWidgets('shows caution play after job completes', (tester) async {
      await pumpFab(
        tester,
        activity: const ActivityIdle(),
        exec: ProgramExecutionCompleted(
          programFile: testFile,
          totalCommands: 10,
          startTime: DateTime.now(),
          completionTime: DateTime.now(),
          executionDuration: const Duration(seconds: 30),
        ),
        file: testFile,
      );

      expect(find.byIcon(Symbols.play_circle_rounded), findsOneWidget);
      final iconButton = tester.widget<IconButton>(find.byType(IconButton));
      expect(iconButton.onPressed, isNotNull);
    });
  });
}

/// The program the validation states in this file are for. These surfaces
/// read the verdict's findings, not which program it is for.
final _validatedProgram = GCodeFile(filename: 'job.nc', content: 'G0 X0');
