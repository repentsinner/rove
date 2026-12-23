import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_ui/rove_ui.dart';

import '../helpers/mock_blocs.dart';
import '../helpers/pump_helpers.dart';

void main() {
  group('Validation gate on Run Job', () {
    late MockSystemLifecycleCubit lifecycleCubit;
    late MockFileManagementBloc fileBloc;
    late MockProgramExecutionBloc executionBloc;
    late MockPreRunValidationCubit validationCubit;

    setUp(() {
      lifecycleCubit = MockSystemLifecycleCubit();
      fileBloc = MockFileManagementBloc();
      executionBloc = MockProgramExecutionBloc();
      validationCubit = MockPreRunValidationCubit();

      when(() => lifecycleCubit.state).thenReturn(operationalIdle());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());

      when(() => fileBloc.state).thenReturn(
        FileManagementState(
          selectedFile: GCodeFile(filename: 'test.nc', sizeBytes: 100),
        ),
      );
      when(() => fileBloc.stream).thenAnswer((_) => const Stream.empty());

      when(() => executionBloc.state).thenReturn(const ProgramExecutionIdle());
      when(() => executionBloc.stream).thenAnswer((_) => const Stream.empty());
    });

    testWidgets('status chip says Aborting during the abort drain, not Ready', (
      tester,
    ) async {
      // The chip is the one program-FSM-sourced execution surface; it must
      // handle Aborting rather than falling through to a misleading idle label
      // while motion is still cutting (§spec:program-execution).
      when(() => executionBloc.state).thenReturn(
        ProgramExecutionAborting(
          programFile: GCodeFile(filename: 'test.nc', sizeBytes: 100),
          startTime: DateTime.now(),
          currentLineIndex: 42,
          controllerMessage: 'Requested tool 2 not found in the tool table',
        ),
      );
      when(() => validationCubit.state).thenReturn(
        PreRunValidationCompleted(
          program: _validatedProgram,
          report: ValidationReport.empty,
        ),
      );
      when(
        () => validationCubit.stream,
      ).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const RunJob(),
        lifecycleCubit: lifecycleCubit,
        fileManagementBloc: fileBloc,
        programExecutionBloc: executionBloc,
        preRunValidationCubit: validationCubit,
      );

      expect(find.text('Aborting'), findsOneWidget);
      expect(find.text('Ready'), findsNothing);
    });

    /// Pumps the sidebar with the execution bloc in [state].
    Future<void> pumpWithExecution(
      WidgetTester tester,
      ProgramExecutionState state,
    ) async {
      when(() => executionBloc.state).thenReturn(state);
      when(() => validationCubit.state).thenReturn(
        PreRunValidationCompleted(
          program: _validatedProgram,
          report: ValidationReport.empty,
        ),
      );
      when(
        () => validationCubit.stream,
      ).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const RunJob(),
        lifecycleCubit: lifecycleCubit,
        fileManagementBloc: fileBloc,
        programExecutionBloc: executionBloc,
        preRunValidationCubit: validationCubit,
      );
    }

    // @spec §spec:derived-state — after a run ends, no steady surface shows
    // its outcome, its last line or its duration: how it ended is an event
    // the journal holds.
    final ended = <String, ProgramExecutionState>{
      'stopped': ProgramExecutionStopped(
        programFile: GCodeFile(filename: 'test.nc', sizeBytes: 100),
        elapsedTime: const Duration(minutes: 1, seconds: 3),
        lineReached: 41,
      ),
      'ended in an alarm': ProgramExecutionError(
        programFile: GCodeFile(filename: 'test.nc', sizeBytes: 100),
        alarmCode: 2,
        lineReached: 41,
        startTime: DateTime(2026),
      ),
      'ended on an e-stop': ProgramExecutionError(
        programFile: GCodeFile(filename: 'test.nc', sizeBytes: 100),
        eStopped: true,
        lineReached: 41,
        startTime: DateTime(2026),
      ),
      'ended when the machine turned off': ProgramExecutionError(
        programFile: GCodeFile(filename: 'test.nc', sizeBytes: 100),
        machineOff: true,
        lineReached: 41,
        startTime: DateTime(2026),
      ),
      'was interrupted': ProgramExecutionInterrupted(
        programFile: GCodeFile(filename: 'test.nc', sizeBytes: 100),
        elapsedTime: const Duration(minutes: 2, seconds: 5),
        lineReached: 41,
      ),
    };
    for (final MapEntry(key: how, value: state) in ended.entries) {
      testWidgets('a run that $how shows no outcome, line or duration', (
        tester,
      ) async {
        await pumpWithExecution(tester, state);

        for (final outcome in [
          'Stopped',
          'Alarm',
          'E-stop',
          'Machine off',
          'Aborted',
          'Interrupted',
        ]) {
          expect(find.text(outcome), findsNothing);
        }
        expect(find.text('Line 42'), findsNothing);
        expect(find.text('1m 3s'), findsNothing);
        expect(find.text('2m 5s'), findsNothing);
      });
    }

    testWidgets('Start disabled when blocking validation errors exist', (
      tester,
    ) async {
      final report = ValidationReport(
        errors: [
          const ValidationError(
            lineIndex: 0,
            commandText: 'G1 X999',
            errorCode: -1,
            severity: ValidationSeverity.blocking,
            stage: ValidationStage.envelope,
            description: 'Exceeds work envelope',
          ),
        ],
      );
      when(() => validationCubit.state).thenReturn(
        PreRunValidationCompleted(program: _validatedProgram, report: report),
      );
      when(
        () => validationCubit.stream,
      ).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const RunJob(),
        lifecycleCubit: lifecycleCubit,
        fileManagementBloc: fileBloc,
        programExecutionBloc: executionBloc,
        preRunValidationCubit: validationCubit,
      );

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Start'),
      );
      expect(button.onPressed, isNull, reason: 'Blocking errors should gate');

      // The Current Job status chip reflects the gate — not a green "Ready".
      expect(find.text('Validation Failed'), findsOneWidget);
      expect(find.text('Ready'), findsNothing);
    });

    testWidgets('Start enabled when only warnings exist', (tester) async {
      final report = ValidationReport(
        errors: [
          const ValidationError(
            lineIndex: 0,
            commandText: 'G28.1',
            errorCode: 20,
            severity: ValidationSeverity.warning,
            stage: ValidationStage.parser,
          ),
        ],
      );
      when(() => validationCubit.state).thenReturn(
        PreRunValidationCompleted(program: _validatedProgram, report: report),
      );
      when(
        () => validationCubit.stream,
      ).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const RunJob(),
        lifecycleCubit: lifecycleCubit,
        fileManagementBloc: fileBloc,
        programExecutionBloc: executionBloc,
        preRunValidationCubit: validationCubit,
      );

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Start'),
      );
      expect(button.onPressed, isNotNull, reason: 'Warnings do not gate');
    });

    testWidgets('Start enabled when validation passes clean', (tester) async {
      when(() => validationCubit.state).thenReturn(
        PreRunValidationCompleted(
          program: _validatedProgram,
          report: ValidationReport.empty,
        ),
      );
      when(
        () => validationCubit.stream,
      ).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const RunJob(),
        lifecycleCubit: lifecycleCubit,
        fileManagementBloc: fileBloc,
        programExecutionBloc: executionBloc,
        preRunValidationCubit: validationCubit,
      );

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Start'),
      );
      expect(button.onPressed, isNotNull);
    });

    final blockingReport = ValidationReport(
      errors: [
        const ValidationError(
          lineIndex: 0,
          commandText: 'G1 X999',
          errorCode: -1,
          severity: ValidationSeverity.blocking,
          stage: ValidationStage.envelope,
          description: 'Exceeds work envelope',
        ),
      ],
    );

    testWidgets('Override checkbox writes the shared override decision', (
      tester,
    ) async {
      when(() => validationCubit.state).thenReturn(
        PreRunValidationCompleted(
          program: _validatedProgram,
          report: blockingReport,
        ),
      );
      when(
        () => validationCubit.stream,
      ).thenAnswer((_) => const Stream.empty());
      when(() => validationCubit.setOverride(any())).thenReturn(null);

      await pumpWithProviders(
        tester,
        const RunJob(),
        lifecycleCubit: lifecycleCubit,
        fileManagementBloc: fileBloc,
        programExecutionBloc: executionBloc,
        preRunValidationCubit: validationCubit,
      );

      // Start is disabled while blocking and not overridden.
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Start'),
      );
      expect(button.onPressed, isNull);

      // The checkbox writes the shared override on the validation cubit — not
      // widget-local state — so every start surface re-gates together.
      await tester.tap(find.byType(Checkbox));
      await tester.pump();
      verify(() => validationCubit.setOverride(true)).called(1);
    });

    testWidgets('Start enabled and dispatches once validation is overridden', (
      tester,
    ) async {
      when(() => validationCubit.state).thenReturn(
        PreRunValidationCompleted(
          program: _validatedProgram,
          report: blockingReport,
          overridden: true,
        ),
      );
      when(
        () => validationCubit.stream,
      ).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const RunJob(),
        lifecycleCubit: lifecycleCubit,
        fileManagementBloc: fileBloc,
        programExecutionBloc: executionBloc,
        preRunValidationCubit: validationCubit,
      );

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Start'),
      );
      expect(button.onPressed, isNotNull);

      // Plain start — the gate reads the shared override, the event carries no
      // validation flag (§spec:program-execution).
      await tester.tap(find.widgetWithText(FilledButton, 'Start'));
      await tester.pump();
      verify(
        () => executionBloc.add(const ProgramExecutionStartRequested()),
      ).called(1);
    });

    testWidgets('validation banner shows green for clean report', (
      tester,
    ) async {
      when(() => validationCubit.state).thenReturn(
        PreRunValidationCompleted(
          program: _validatedProgram,
          report: ValidationReport.empty,
        ),
      );
      when(
        () => validationCubit.stream,
      ).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const RunJob(),
        lifecycleCubit: lifecycleCubit,
        fileManagementBloc: fileBloc,
        programExecutionBloc: executionBloc,
        preRunValidationCubit: validationCubit,
      );

      expect(find.text('Validation passed'), findsOneWidget);
      expect(find.byIcon(Symbols.check_circle_outline_rounded), findsOneWidget);
    });

    testWidgets('validation banner says when the program could not be read', (
      tester,
    ) async {
      when(
        () => validationCubit.state,
      ).thenReturn(PreRunValidationUnreadable(_validatedProgram));
      when(
        () => validationCubit.stream,
      ).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const RunJob(),
        lifecycleCubit: lifecycleCubit,
        fileManagementBloc: fileBloc,
        programExecutionBloc: executionBloc,
        preRunValidationCubit: validationCubit,
      );

      expect(find.text('Program could not be read'), findsOneWidget);
      expect(find.text('Waiting for validation...'), findsNothing);
    });

    testWidgets('validation banner shows red for blocking errors', (
      tester,
    ) async {
      final report = ValidationReport(
        errors: [
          const ValidationError(
            lineIndex: 0,
            commandText: 'G1 X999',
            errorCode: -1,
            severity: ValidationSeverity.blocking,
            stage: ValidationStage.envelope,
          ),
        ],
      );
      when(() => validationCubit.state).thenReturn(
        PreRunValidationCompleted(program: _validatedProgram, report: report),
      );
      when(
        () => validationCubit.stream,
      ).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const RunJob(),
        lifecycleCubit: lifecycleCubit,
        fileManagementBloc: fileBloc,
        programExecutionBloc: executionBloc,
        preRunValidationCubit: validationCubit,
      );

      expect(find.textContaining('blocking error'), findsOneWidget);
      expect(find.byIcon(Symbols.error_rounded), findsOneWidget);
    });
  });
}

/// The program the validation states in this file are for. These surfaces
/// read the verdict's findings, not which program it is for.
final _validatedProgram = GCodeFile(filename: 'job.nc', content: 'G0 X0');
