import 'dart:async';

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
  group('ProgramExecutionBloc error enrichment', () {
    late ProgramExecutionBloc bloc;
    late MockProgramExecutionUseCase mockUseCase;
    late MockUserTasksRepository mockTasksRepo;
    late MockMachinePerformanceCubit mockPerfCubit;
    late MockSystemLifecycleCubit mockLifecycleCubit;
    late MockAlarmErrorMetadataCubit mockMetadataCubit;
    late MockMachineConfigurationCubit mockConfigCubit;
    setUpAll(() {});

    setUp(() {
      mockUseCase = MockProgramExecutionUseCase();
      when(() => mockUseCase.runStatus).thenReturn(const RunNotRunning());
      when(
        () => mockUseCase.runStatusChanges,
      ).thenAnswer((_) => const Stream.empty());
      mockTasksRepo = MockUserTasksRepository();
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

      bloc = ProgramExecutionBloc(
        machineCoordinatesCubit: NoMachinePosition(),
        programExecutionUseCase: mockUseCase,
        userTasksRepository: mockTasksRepo,
        eventJournal: EventJournal(),
        machinePerformanceCubit: mockPerfCubit,
        systemLifecycleCubit: mockLifecycleCubit,
        alarmErrorMetadataCubit: mockMetadataCubit,
        machineConfigurationCubit: mockConfigCubit,
        jogActivity: noJogActivity(),
      );
    });

    tearDown(() => bloc.close());

    test('enriches streaming errors with descriptions from metadata', () async {
      // Arrange: metadata cubit has error 20 loaded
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

      // Act: streaming reports an error on line 0 with code 20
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

      // Assert: the error stored in state has description populated
      final state = bloc.state;
      expect(state, isA<ProgramExecutionRunning>());
      final running = state as ProgramExecutionRunning;
      expect(running.streamingErrors, hasLength(1));
      expect(
        running.streamingErrors.first.description,
        'Unsupported or invalid G-code command',
      );

      await progressController.close();
    });

    test('leaves description null when metadata not available', () async {
      // Arrange: metadata cubit has no error metadata
      when(
        () => mockMetadataCubit.state,
      ).thenReturn(const AlarmErrorMetadataLoaded());

      final testFile = GCodeFile(filename: 'test.gcode', content: 'G28.1');

      final progressController = StreamController<StreamingProgress>();

      when(() => mockUseCase.startProgram()).thenAnswer(
        (_) async => Result.success(
          startedRun(
            programFile: testFile,
            totalCommands: 1,
            progressStream: progressController.stream,
          ),
        ),
      );

      bloc.emit(const ProgramExecutionIdle());
      bloc.add(const ProgramExecutionStartRequested());
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // Act
      progressController.add(
        StreamingProgress(
          commandsSent: 1,
          commandsAcknowledged: 1,
          errors: [
            const StreamingError(
              lineIndex: 0,
              errorCode: 99,
              commandText: 'G28.1',
            ),
          ],
          bytesInFlight: 0,
          isComplete: false,
        ),
      );

      await Future<void>.delayed(const Duration(milliseconds: 10));

      final state = bloc.state;
      expect(state, isA<ProgramExecutionRunning>());
      final running = state as ProgramExecutionRunning;
      expect(running.streamingErrors.first.description, isNull);

      await progressController.close();
    });
  });
}
