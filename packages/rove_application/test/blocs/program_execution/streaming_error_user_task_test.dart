import 'dart:async';

import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

import '../../support/scripted_run_status.dart';
import '../../support/start_results.dart';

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
  group('Streaming errors → UserTasks', () {
    late ProgramExecutionBloc bloc;
    late MockProgramExecutionUseCase mockUseCase;
    late ScriptedRunStatus run;
    late MockUserTasksRepository mockTasksRepo;
    late EventJournal journal;

    /// The tasks the bloc published for the operator to review, oldest first.
    List<UserTask> reported() => [
      for (final entry in journal.state.entries) ?entry.event.attention,
    ];

    /// How many of the published tasks [matcher] matches.
    int reportedMatching(Matcher matcher) =>
        reported().where((task) => matcher.matches(task, {})).length;

    late MockMachinePerformanceCubit mockPerfCubit;
    late MockSystemLifecycleCubit mockLifecycleCubit;
    late MockAlarmErrorMetadataCubit mockMetadataCubit;
    late MockMachineConfigurationCubit mockConfigCubit;

    setUpAll(() {
      registerFallbackValue(UserTaskSource.programExecution);
      registerFallbackValue(
        UserTask(
          id: 'fallback',
          type: UserTaskType.error,
          source: UserTaskSource.programExecution,
          title: 'fallback',
          description: 'fallback',
          defaultAction: dismissAction,
        ),
      );
    });

    setUp(() {
      mockUseCase = MockProgramExecutionUseCase();
      run = ScriptedRunStatus(mockUseCase);
      addTearDown(run.close);
      mockTasksRepo = MockUserTasksRepository();
      journal = EventJournal();
      addTearDown(journal.close);
      mockPerfCubit = MockMachinePerformanceCubit();
      mockLifecycleCubit = MockSystemLifecycleCubit();
      mockMetadataCubit = MockAlarmErrorMetadataCubit();
      mockConfigCubit = MockMachineConfigurationCubit();

      when(
        () => mockConfigCubit.state,
      ).thenReturn(const MachineConfigurationInitial());
      when(
        () => mockPerfCubit.state,
      ).thenReturn(const MachinePerformanceInitial());
      when(() => mockPerfCubit.stream).thenAnswer((_) => const Stream.empty());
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

      bloc = ProgramExecutionBloc(
        machineCoordinatesCubit: NoMachinePosition(),
        programExecutionUseCase: mockUseCase,
        userTasksRepository: mockTasksRepo,
        eventJournal: journal,
        machinePerformanceCubit: mockPerfCubit,
        systemLifecycleCubit: mockLifecycleCubit,
        alarmErrorMetadataCubit: mockMetadataCubit,
        machineConfigurationCubit: mockConfigCubit,
        jogActivity: noJogActivity(),
      );
    });

    tearDown(() => bloc.close());

    test('reports UserTask for each new streaming error', () async {
      final testFile = GCodeFile(
        filename: 'test.gcode',
        content: 'G28.1\nG0 X10',
      );

      final progressController = StreamController<StreamingProgress>();

      when(() => mockUseCase.startProgram()).thenAnswer(
        (_) async => Result.success(
          startedRun(
            programFile: testFile,
            totalCommands: 2,
            progressStream: progressController.stream,
          ),
        ),
      );

      bloc.emit(const ProgramExecutionIdle());
      bloc.add(const ProgramExecutionStartRequested());
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // Streaming reports an error on line 0 with code 20
      progressController.add(
        StreamingProgress(
          commandsSent: 1,
          commandsAcknowledged: 1,
          errors: [
            const StreamingError(
              lineIndex: 0,
              errorCode: 20,
              commandText: 'G28.1',
            ),
          ],
          bytesInFlight: 0,
          isComplete: false,
        ),
      );

      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(
        reportedMatching(
          isA<UserTask>()
              .having((t) => t.id, 'id', UserTaskIds.streamingError(0))
              .having((t) => t.type, 'type', UserTaskType.error)
              .having(
                (t) => t.source,
                'source',
                UserTaskSource.programExecution,
              ),
        ),
        1,
      );

      await progressController.close();
    });

    test('does not re-report already-reported streaming errors', () async {
      final testFile = GCodeFile(
        filename: 'test.gcode',
        content: 'G28.1\nG0 X10',
      );

      final progressController = StreamController<StreamingProgress>();

      when(() => mockUseCase.startProgram()).thenAnswer(
        (_) async => Result.success(
          startedRun(
            programFile: testFile,
            totalCommands: 2,
            progressStream: progressController.stream,
          ),
        ),
      );

      bloc.emit(const ProgramExecutionIdle());
      bloc.add(const ProgramExecutionStartRequested());
      await Future<void>.delayed(const Duration(milliseconds: 10));

      const error = StreamingError(
        lineIndex: 0,
        errorCode: 20,
        commandText: 'G28.1',
      );

      // First progress update with one error
      progressController.add(
        StreamingProgress(
          commandsSent: 1,
          commandsAcknowledged: 1,
          errors: [error],
          bytesInFlight: 0,
          isComplete: false,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // Second progress update with same error (cumulative list)
      progressController.add(
        StreamingProgress(
          commandsSent: 2,
          commandsAcknowledged: 2,
          errors: [error],
          bytesInFlight: 0,
          isComplete: false,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // Should only have reported the error once
      expect(
        reportedMatching(
          isA<UserTask>().having(
            (t) => t.id,
            'id',
            UserTaskIds.streamingError(0),
          ),
        ),
        1,
      );

      await progressController.close();
    });

    test(r'includes $EE description in streaming error UserTask', () async {
      when(() => mockMetadataCubit.state).thenReturn(
        AlarmErrorMetadataLoaded(
          errorMetadata: {
            20: MachineError(
              code: 20,
              description: 'Unsupported or invalid G-code command',
              detectedAt: DateTime(2024),
            ),
          },
          errorMetadataLoaded: true,
        ),
      );

      final testFile = GCodeFile(
        filename: 'test.gcode',
        content: 'G28.1\nG0 X10',
      );

      final progressController = StreamController<StreamingProgress>();

      when(() => mockUseCase.startProgram()).thenAnswer(
        (_) async => Result.success(
          startedRun(
            programFile: testFile,
            totalCommands: 2,
            progressStream: progressController.stream,
          ),
        ),
      );

      bloc.emit(const ProgramExecutionIdle());
      bloc.add(const ProgramExecutionStartRequested());
      await Future<void>.delayed(const Duration(milliseconds: 10));

      progressController.add(
        StreamingProgress(
          commandsSent: 1,
          commandsAcknowledged: 1,
          errors: [
            const StreamingError(
              lineIndex: 0,
              errorCode: 20,
              commandText: 'G28.1',
            ),
          ],
          bytesInFlight: 0,
          isComplete: false,
        ),
      );

      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(
        reportedMatching(
          isA<UserTask>().having(
            (t) => t.description,
            'description',
            contains('Unsupported or invalid G-code command'),
          ),
        ),
        1,
      );

      await progressController.close();
    });
  });

  group('M6 tool change → UserTask', () {
    late ProgramExecutionBloc bloc;
    late MockProgramExecutionUseCase mockUseCase;
    late ScriptedRunStatus run;
    late MockUserTasksRepository mockTasksRepo;
    late EventJournal journal;
    late MockMachinePerformanceCubit mockPerfCubit;
    late MockSystemLifecycleCubit mockLifecycleCubit;
    late MockAlarmErrorMetadataCubit mockMetadataCubit;
    late MockMachineConfigurationCubit mockConfigCubit;
    late StreamController<SystemLifecycleState> lifecycleStreamController;

    final testFile = GCodeFile(
      filename: 'test.gcode',
      content: 'G0 X0\nM6 T2\nG1 X10 F100\n',
      lineCount: 3,
    );

    /// The condition tasks the bloc last handed to the repository.
    List<UserTask> handedOver() => List.of(
      verify(
            () => mockTasksRepo.replaceConditionTasks(
              .programExecution,
              captureAny(),
            ),
          ).captured.last
          as Iterable<UserTask>,
    );

    setUpAll(() {
      registerFallbackValue(<UserTask>[]);
      registerFallbackValue(UserTaskSource.programExecution);
      registerFallbackValue(
        UserTask(
          id: 'fallback',
          type: UserTaskType.error,
          source: UserTaskSource.programExecution,
          title: 'fallback',
          description: 'fallback',
          defaultAction: dismissAction,
        ),
      );
    });

    setUp(() {
      mockUseCase = MockProgramExecutionUseCase();
      run = ScriptedRunStatus(mockUseCase);
      addTearDown(run.close);
      mockTasksRepo = MockUserTasksRepository();
      journal = EventJournal();
      addTearDown(journal.close);
      mockPerfCubit = MockMachinePerformanceCubit();
      mockLifecycleCubit = MockSystemLifecycleCubit();
      mockMetadataCubit = MockAlarmErrorMetadataCubit();
      mockConfigCubit = MockMachineConfigurationCubit();
      lifecycleStreamController =
          StreamController<SystemLifecycleState>.broadcast();

      when(
        () => mockConfigCubit.state,
      ).thenReturn(const MachineConfigurationInitial());
      when(
        () => mockPerfCubit.state,
      ).thenReturn(const MachinePerformanceInitial());
      when(() => mockPerfCubit.stream).thenAnswer((_) => const Stream.empty());
      when(() => mockLifecycleCubit.state).thenReturn(
        SystemLifecycleState(
          SystemLifecycle.operational(
            capabilities: const {MachineCapability.canRunProgram},
          ),
        ),
      );
      when(
        () => mockLifecycleCubit.stream,
      ).thenAnswer((_) => lifecycleStreamController.stream);
      when(
        () => mockMetadataCubit.state,
      ).thenReturn(const AlarmErrorMetadataInitial());

      bloc = ProgramExecutionBloc(
        machineCoordinatesCubit: NoMachinePosition(),
        programExecutionUseCase: mockUseCase,
        userTasksRepository: mockTasksRepo,
        eventJournal: journal,
        machinePerformanceCubit: mockPerfCubit,
        systemLifecycleCubit: mockLifecycleCubit,
        alarmErrorMetadataCubit: mockMetadataCubit,
        machineConfigurationCubit: mockConfigCubit,
        jogActivity: noJogActivity(),
      );
    });

    tearDown(() {
      bloc.close();
      lifecycleStreamController.close();
    });

    test('reports tool change UserTask when entering Tool state', () async {
      // The runner makes a tool change of the activity it is told of.
      when(
        () => mockUseCase.observeMachine(
          safety: const SafetyOk(),
          activity: const ActivityToolChanging(),
        ),
      ).thenAnswer((_) => run.stands(const RunToolChange()));

      bloc.emit(
        ProgramExecutionRunning(
          programFile: testFile,
          totalCommands: 3,
          commandsSent: 2,
          commandsAcknowledged: 1,
          startTime: DateTime(2026),
          lastUpdate: DateTime(2026),
        ),
      );

      lifecycleStreamController.add(
        SystemLifecycleState(
          SystemLifecycle.operational(
            activityState: const ActivityToolChanging(),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(
        handedOver().single,
        isA<UserTask>()
            .having((t) => t.id, 'id', UserTaskIds.programExecutionToolChange)
            .having((t) => t.type, 'type', UserTaskType.warning)
            .having((t) => t.actions.length, 'actions count', 1),
      );
    });

    test('clears tool change UserTask on confirmation', () async {
      when(
        () => mockUseCase.confirmToolChange(),
      ).thenAnswer((_) => run.accepts(const RunRunning()));

      bloc.emit(
        ProgramExecutionToolChange(
          programFile: testFile,
          totalCommands: 3,
          commandsSent: 2,
          commandsAcknowledged: 1,
          startTime: DateTime(2026),
        ),
      );

      bloc.add(const ProgramExecutionToolChangeConfirmed());
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(handedOver(), isEmpty);
    });
  });
}
