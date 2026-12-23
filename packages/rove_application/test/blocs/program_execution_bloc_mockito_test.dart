import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

import '../support/start_results.dart';

class MockProgramExecutionUseCase extends Mock
    implements ProgramExecutionUseCase {}

class MockUserTasksRepository extends Mock implements UserTasksRepository {}

class MockMachinePerformanceCubit extends Mock
    implements MachinePerformanceCubit {}

class MockSystemLifecycleCubit extends Mock implements SystemLifecycleCubit {}

class MockAlarmErrorMetadataCubit extends Mock
    implements AlarmErrorMetadataCubit {}

class MockMachineConfigurationCubit extends Mock
    implements MachineConfigurationCubit {}

void main() {
  /// @spec §spec:program-execution — ProgramExecutionBloc manages run/pause/stop workflows
  group('ProgramExecutionBloc', () {
    late ProgramExecutionBloc programExecutionBloc;
    late MockProgramExecutionUseCase mockProgramExecutionUseCase;
    late MockUserTasksRepository mockProblemsRepository;
    late EventJournal journal;

    /// The tasks the bloc published for the operator to review, oldest first.
    List<UserTask> reported() => [
      for (final entry in journal.state.entries) ?entry.event.attention,
    ];

    /// Publishes a run failure, as the bloc does when a command is refused.
    void publishRunFailure() => journal.publish(
      OperatorEvent(
        subject: ProgramExecutionBloc.runSubject,
        source: UserTaskSource.programExecution,
        summary: 'Start failed: not ready',
        attention: UserTaskFactory.programExecutionStartFailed('not ready'),
      ),
    );

    late MockMachinePerformanceCubit mockPerformanceCubit;
    late MockSystemLifecycleCubit mockLifecycleCubit;
    late MockAlarmErrorMetadataCubit mockMetadataCubit;
    late MockMachineConfigurationCubit mockConfigCubit;
    setUpAll(() {
      registerFallbackValue(
        UserTask(
          id: '',
          type: .error,
          source: .machineState,
          title: '',
          description: '',
          defaultAction: dismissAction,
        ),
      );
      registerFallbackValue(UserTaskSource.machineState);
    });

    setUp(() {
      mockProgramExecutionUseCase = MockProgramExecutionUseCase();
      when(
        () => mockProgramExecutionUseCase.runStatus,
      ).thenReturn(const RunNotRunning());
      when(
        () => mockProgramExecutionUseCase.runStatusChanges,
      ).thenAnswer((_) => const Stream.empty());
      mockProblemsRepository = MockUserTasksRepository();
      journal = EventJournal();
      addTearDown(journal.close);
      mockPerformanceCubit = MockMachinePerformanceCubit();
      mockLifecycleCubit = MockSystemLifecycleCubit();
      mockMetadataCubit = MockAlarmErrorMetadataCubit();

      when(
        () => mockPerformanceCubit.state,
      ).thenReturn(const MachinePerformanceInitial());
      when(
        () => mockPerformanceCubit.stream,
      ).thenAnswer((_) => const Stream.empty());
      when(() => mockLifecycleCubit.state).thenReturn(
        SystemLifecycleState(
          SystemLifecycle.operational(
            capabilities: const {
              MachineCapability.canJog,
              MachineCapability.canRunProgram,
              MachineCapability.canMdi,
              MachineCapability.canHome,
              MachineCapability.canOverrideFeed,
              MachineCapability.canOverrideRapid,
              MachineCapability.canOverrideSpindle,
            },
          ),
        ),
      );
      when(
        () => mockLifecycleCubit.stream,
      ).thenAnswer((_) => const Stream.empty());
      when(
        () => mockMetadataCubit.state,
      ).thenReturn(const AlarmErrorMetadataInitial());
      mockConfigCubit = MockMachineConfigurationCubit();
      when(
        () => mockConfigCubit.state,
      ).thenReturn(const MachineConfigurationInitial());
      when(() => mockProgramExecutionUseCase.reset()).thenReturn(null);

      programExecutionBloc = ProgramExecutionBloc(
        machineCoordinatesCubit: NoMachinePosition(),
        programExecutionUseCase: mockProgramExecutionUseCase,
        userTasksRepository: mockProblemsRepository,
        eventJournal: journal,
        machinePerformanceCubit: mockPerformanceCubit,
        systemLifecycleCubit: mockLifecycleCubit,
        alarmErrorMetadataCubit: mockMetadataCubit,
        machineConfigurationCubit: mockConfigCubit,
        jogActivity: noJogActivity(),
      );
    });

    tearDown(() {
      programExecutionBloc.close();
    });

    test('initial state is ProgramExecutionInitial', () {
      expect(programExecutionBloc.state, isA<ProgramExecutionInitial>());
    });

    group('ProgramExecutionStartRequested', () {
      test(
        'reports problem when trying to start from non-idle state',
        () async {
          // Arrange
          programExecutionBloc.emit(
            ProgramExecutionRunning(
              programFile: GCodeFile(
                filename: 'test.gcode',
                content: 'G0 X0 Y0',
              ),
              totalCommands: 1,
              commandsSent: 0,
              commandsAcknowledged: 0,
              startTime: DateTime.now(),
              lastUpdate: DateTime.now(),
            ),
          );

          // Act
          programExecutionBloc.add(const ProgramExecutionStartRequested());

          // Allow event to be processed
          await Future<void>.delayed(const Duration(milliseconds: 10));

          // Assert
          expect(reported(), hasLength(1));
          verifyNever(() => mockProgramExecutionUseCase.startProgram());
        },
      );

      test('starts program successfully from idle state', () async {
        // Arrange
        final testFile = GCodeFile(filename: 'test.gcode', content: 'G0 X0 Y0');

        final progressController = StreamController<StreamingProgress>();

        final startResult = startedRun(
          programFile: testFile,
          totalCommands: 1,
          progressStream: progressController.stream,
        );

        when(
          () => mockProgramExecutionUseCase.startProgram(),
        ).thenAnswer((_) async => Result.success(startResult));

        programExecutionBloc.emit(const ProgramExecutionIdle());

        // Act
        programExecutionBloc.add(const ProgramExecutionStartRequested());

        // Allow event to be processed
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // Assert
        verify(() => mockProgramExecutionUseCase.startProgram()).called(1);
        expect(
          programExecutionBloc.state,
          isA<ProgramExecutionRunning>().having(
            (s) => s.totalCommands,
            'totalCommands',
            equals(1),
          ),
        );
        expect(reported(), isEmpty);

        await progressController.close();
      });

      test('reports problem when start program fails', () async {
        // Arrange
        const error = ProgramError(
          type: .machineNotReady,
          message: 'Machine is not ready',
        );

        when(
          () => mockProgramExecutionUseCase.startProgram(),
        ).thenAnswer((_) async => const Result.failure(error));

        programExecutionBloc.emit(const ProgramExecutionIdle());

        // Act
        programExecutionBloc.add(const ProgramExecutionStartRequested());

        // Allow event to be processed
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // Assert
        verify(() => mockProgramExecutionUseCase.startProgram()).called(1);
        expect(reported(), hasLength(1));
      });
    });

    group('ProgramExecutionPauseRequested', () {
      test(
        'reports problem when trying to pause from non-running state',
        () async {
          // Arrange - start with idle state
          programExecutionBloc.emit(const ProgramExecutionIdle());

          // Act
          programExecutionBloc.add(const ProgramExecutionPauseRequested());

          // Allow event to be processed
          await Future<void>.delayed(const Duration(milliseconds: 10));

          // Assert
          expect(reported(), hasLength(1));
          verifyNever(() => mockProgramExecutionUseCase.pauseProgram());
        },
      );

      test('pauses program successfully from running state', () async {
        // Arrange
        final testFile = GCodeFile(filename: 'test.gcode', content: 'G0 X0 Y0');

        programExecutionBloc.emit(
          ProgramExecutionRunning(
            programFile: testFile,
            totalCommands: 1,
            commandsSent: 0,
            commandsAcknowledged: 0,
            startTime: DateTime.now(),
            lastUpdate: DateTime.now(),
          ),
        );

        when(() => mockProgramExecutionUseCase.pauseProgram()).thenAnswer(
          (_) async =>
              const Result.success(ProgramControlResult(commandSent: '!')),
        );
        // The run's runner holds it once the controller accepts the pause.
        when(
          () => mockProgramExecutionUseCase.runStatus,
        ).thenReturn(const RunPaused());

        // Act
        programExecutionBloc.add(const ProgramExecutionPauseRequested());

        // Allow event to be processed
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // Assert
        verify(() => mockProgramExecutionUseCase.pauseProgram()).called(1);
        expect(
          programExecutionBloc.state,
          isA<ProgramExecutionPaused>().having(
            (s) => s.totalCommands,
            'totalCommands',
            equals(1),
          ),
        );
        expect(reported(), isEmpty);
      });
    });

    // @spec §spec:derived-state — a run's failures close with its record,
    // which ends once another program is on screen.
    group("the end of a run's record", () {
      blocTest<ProgramExecutionBloc, ProgramExecutionState>(
        "closes the run's failures",
        build: () => ProgramExecutionBloc(
          machineCoordinatesCubit: NoMachinePosition(),
          programExecutionUseCase: mockProgramExecutionUseCase,
          userTasksRepository: mockProblemsRepository,
          eventJournal: journal,
          machinePerformanceCubit: mockPerformanceCubit,
          systemLifecycleCubit: mockLifecycleCubit,
          alarmErrorMetadataCubit: mockMetadataCubit,
          machineConfigurationCubit: mockConfigCubit,
          jogActivity: noJogActivity(),
          selectionChanges: Stream.value(
            GCodeFile(filename: 'other.gcode', content: 'G0 X5'),
          ),
        ),
        seed: () => ProgramExecutionStopped(
          programFile: GCodeFile(filename: 'ran.gcode', content: 'G0 X1'),
          elapsedTime: const Duration(seconds: 10),
          lineReached: 1,
        ),
        setUp: publishRunFailure,
        expect: () => [isA<ProgramExecutionIdle>()],
        verify: (_) => expect(attentionTasks(journal.state.entries), isEmpty),
      );
    });

    group('connection loss', () {
      late StreamController<SystemLifecycleState> lifecycleController;

      setUp(() {
        lifecycleController =
            StreamController<SystemLifecycleState>.broadcast();
        when(
          () => mockLifecycleCubit.stream,
        ).thenAnswer((_) => lifecycleController.stream);
      });

      tearDown(() => lifecycleController.close());

      ProgramExecutionBloc buildBloc() => ProgramExecutionBloc(
        machineCoordinatesCubit: NoMachinePosition(),
        programExecutionUseCase: mockProgramExecutionUseCase,
        userTasksRepository: mockProblemsRepository,
        eventJournal: journal,
        machinePerformanceCubit: mockPerformanceCubit,
        systemLifecycleCubit: mockLifecycleCubit,
        alarmErrorMetadataCubit: mockMetadataCubit,
        machineConfigurationCubit: mockConfigCubit,
        jogActivity: noJogActivity(),
      );

      // Idle→Initial is not a valid program transition, so reaching Initial
      // here proves the teardown bypasses the FSM as designed.
      blocTest<ProgramExecutionBloc, ProgramExecutionState>(
        'resets to Initial when the link closes',
        build: buildBloc,
        seed: () => const ProgramExecutionIdle(),
        act: (_) {
          publishRunFailure();
          lifecycleController.add(
            SystemLifecycleState(SystemLifecycle.disconnected()),
          );
        },
        expect: () => [isA<ProgramExecutionInitial>()],
        verify: (_) {
          verify(() => mockProgramExecutionUseCase.reset()).called(1);
          expect(attentionTasks(journal.state.entries), isEmpty);
        },
      );

      blocTest<ProgramExecutionBloc, ProgramExecutionState>(
        'ignores operational frames (no false disconnect)',
        build: buildBloc,
        seed: () => const ProgramExecutionIdle(),
        act: (_) => lifecycleController.add(
          SystemLifecycleState(SystemLifecycle.operational()),
        ),
        expect: () => const <ProgramExecutionState>[],
        verify: (_) {
          verifyNever(() => mockProgramExecutionUseCase.reset());
        },
      );
    });
  });
}
