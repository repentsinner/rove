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
  /// @spec §spec:program-execution — ProgramRunBloc manages run/pause/stop workflows
  group('ProgramRunBloc', () {
    late ProgramRunBloc programRunBloc;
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
        subject: ProgramRunBloc.runSubject,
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

      programRunBloc = ProgramRunBloc(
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
      programRunBloc.close();
    });

    test('initial state is ProgramRunInitial', () {
      expect(programRunBloc.state, isA<ProgramRunInitial>());
    });

    group('ProgramRunStartRequested', () {
      test(
        'reports problem when trying to start from non-idle state',
        () async {
          // Arrange
          programRunBloc.emit(
            ProgramRunning(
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
          programRunBloc.add(const ProgramRunStartRequested());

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

        programRunBloc.emit(const ProgramRunIdle());

        // Act
        programRunBloc.add(const ProgramRunStartRequested());

        // Allow event to be processed
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // Assert
        verify(() => mockProgramExecutionUseCase.startProgram()).called(1);
        expect(
          programRunBloc.state,
          isA<ProgramRunning>().having(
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

        programRunBloc.emit(const ProgramRunIdle());

        // Act
        programRunBloc.add(const ProgramRunStartRequested());

        // Allow event to be processed
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // Assert
        verify(() => mockProgramExecutionUseCase.startProgram()).called(1);
        expect(reported(), hasLength(1));
      });
    });

    group('ProgramRunPauseRequested', () {
      test(
        'reports problem when trying to pause from non-running state',
        () async {
          // Arrange - start with idle state
          programRunBloc.emit(const ProgramRunIdle());

          // Act
          programRunBloc.add(const ProgramRunPauseRequested());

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

        programRunBloc.emit(
          ProgramRunning(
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
        programRunBloc.add(const ProgramRunPauseRequested());

        // Allow event to be processed
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // Assert
        verify(() => mockProgramExecutionUseCase.pauseProgram()).called(1);
        expect(
          programRunBloc.state,
          isA<ProgramRunPaused>().having(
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
      blocTest<ProgramRunBloc, ProgramRunState>(
        "closes the run's failures",
        build: () => ProgramRunBloc(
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
        seed: () => ProgramRunStopped(
          programFile: GCodeFile(filename: 'ran.gcode', content: 'G0 X1'),
          elapsedTime: const Duration(seconds: 10),
          lineReached: 1,
        ),
        setUp: publishRunFailure,
        expect: () => [isA<ProgramRunIdle>()],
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

      ProgramRunBloc buildBloc() => ProgramRunBloc(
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
      blocTest<ProgramRunBloc, ProgramRunState>(
        'resets to Initial when the link closes',
        build: buildBloc,
        seed: () => const ProgramRunIdle(),
        act: (_) {
          publishRunFailure();
          lifecycleController.add(
            SystemLifecycleState(SystemLifecycle.disconnected()),
          );
        },
        expect: () => [isA<ProgramRunInitial>()],
        verify: (_) {
          verify(() => mockProgramExecutionUseCase.reset()).called(1);
          expect(attentionTasks(journal.state.entries), isEmpty);
        },
      );

      blocTest<ProgramRunBloc, ProgramRunState>(
        'ignores operational frames (no false disconnect)',
        build: buildBloc,
        seed: () => const ProgramRunIdle(),
        act: (_) => lifecycleController.add(
          SystemLifecycleState(SystemLifecycle.operational()),
        ),
        expect: () => const <ProgramRunState>[],
        verify: (_) {
          verifyNever(() => mockProgramExecutionUseCase.reset());
        },
      );
    });
  });
}
