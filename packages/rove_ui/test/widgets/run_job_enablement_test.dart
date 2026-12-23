import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_ui/rove_ui.dart';

import '../helpers/mock_blocs.dart';
import '../helpers/pump_helpers.dart';

void main() {
  group('Gap 5 – Job Controls start requires operational + idle', () {
    late MockSystemLifecycleCubit lifecycleCubit;
    late MockFileManagementBloc fileBloc;
    late MockProgramExecutionBloc executionBloc;

    setUp(() {
      lifecycleCubit = MockSystemLifecycleCubit();
      fileBloc = MockFileManagementBloc();
      executionBloc = MockProgramExecutionBloc();

      // File selected so hasJob = true
      when(() => fileBloc.state).thenReturn(
        FileManagementState(
          selectedFile: GCodeFile(filename: 'test.nc', sizeBytes: 100),
        ),
      );
      when(() => fileBloc.stream).thenAnswer((_) => const Stream.empty());

      when(() => executionBloc.state).thenReturn(const ProgramExecutionIdle());
      when(() => executionBloc.stream).thenAnswer((_) => const Stream.empty());
    });

    testWidgets('Start disabled when disconnected', (tester) async {
      when(() => lifecycleCubit.state).thenReturn(disconnectedState());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const RunJob(),
        lifecycleCubit: lifecycleCubit,
        fileManagementBloc: fileBloc,
        programExecutionBloc: executionBloc,
      );

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Start'),
      );
      expect(button.onPressed, isNull);
    });

    testWidgets('Start enabled when operational + idle', (tester) async {
      when(() => lifecycleCubit.state).thenReturn(operationalIdle());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const RunJob(),
        lifecycleCubit: lifecycleCubit,
        fileManagementBloc: fileBloc,
        programExecutionBloc: executionBloc,
      );

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Start'),
      );
      expect(button.onPressed, isNotNull);
    });

    /// @spec §spec:machine-state-abstraction — no program runs while the
    /// controller reports inches, though its configuration has loaded
    testWidgets('Start disabled while the controller reports inches', (
      tester,
    ) async {
      when(() => lifecycleCubit.state).thenReturn(
        SystemLifecycleState(
          SystemLifecycle.operational(
            capabilities: const {MachineCapability.canMdi},
          ),
          withheldCapabilities: const {MachineCapability.canRunProgram},
        ),
      );
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());
      final configCubit = MockMachineConfigurationCubit();
      when(() => configCubit.state).thenReturn(
        MachineConfigurationUpdated(
          configuration: MachineConfiguration(
            settings: {13: const ConfigurationEntry(index: 13, value: '1')},
          ),
        ),
      );
      when(() => configCubit.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const RunJob(),
        lifecycleCubit: lifecycleCubit,
        configurationCubit: configCubit,
        fileManagementBloc: fileBloc,
        programExecutionBloc: executionBloc,
      );

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Start'),
      );
      expect(button.onPressed, isNull);
    });

    /// @spec §spec:derived-state — Start reads the verdict that refuses the
    /// request, and a start over the last run's outcome ends the outcome
    testWidgets("Start offered over the last run's outcome", (tester) async {
      when(() => lifecycleCubit.state).thenReturn(operationalIdle());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());
      final finished = DateTime(2026);
      when(() => executionBloc.state).thenReturn(
        ProgramExecutionCompleted(
          programFile: GCodeFile(filename: 'test.nc', sizeBytes: 100),
          totalCommands: 1,
          startTime: finished,
          completionTime: finished,
          executionDuration: Duration.zero,
        ),
      );

      await pumpWithProviders(
        tester,
        const RunJob(),
        lifecycleCubit: lifecycleCubit,
        fileManagementBloc: fileBloc,
        programExecutionBloc: executionBloc,
      );

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Start'),
      );
      expect(button.onPressed, isNotNull);
    });

    testWidgets('Start disabled when operational + running', (tester) async {
      when(() => lifecycleCubit.state).thenReturn(operationalRunning());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const RunJob(),
        lifecycleCubit: lifecycleCubit,
        fileManagementBloc: fileBloc,
        programExecutionBloc: executionBloc,
      );

      // When running, the button label changes to 'Running' and is disabled
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Start'),
      );
      expect(button.onPressed, isNull);
    });
  });

  group('Gap 6 – Override buttons require operational', () {
    late MockSystemLifecycleCubit lifecycleCubit;
    late MockOverrideService overrideService;

    setUp(() {
      lifecycleCubit = MockSystemLifecycleCubit();
      overrideService = MockOverrideService();
    });

    testWidgets('override buttons disabled when disconnected', (tester) async {
      when(() => lifecycleCubit.state).thenReturn(disconnectedState());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const RunJob(),
        lifecycleCubit: lifecycleCubit,
        overrideService: overrideService,
      );

      // Find the 'Reset' override button (Feed row has a Reset)
      final resetButtons = tester.widgetList<FilledButton>(
        find.widgetWithText(FilledButton, 'Reset'),
      );
      for (final button in resetButtons) {
        expect(button.onPressed, isNull);
      }
    });

    testWidgets('override buttons enabled when operational', (tester) async {
      when(() => lifecycleCubit.state).thenReturn(operationalIdle());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const RunJob(),
        lifecycleCubit: lifecycleCubit,
        overrideService: overrideService,
      );

      // Find the 'Reset' override button - should be enabled
      final resetButtons = tester.widgetList<FilledButton>(
        find.widgetWithText(FilledButton, 'Reset'),
      );
      for (final button in resetButtons) {
        expect(button.onPressed, isNotNull);
      }
    });
  });
}
