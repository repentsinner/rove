import 'dart:async';

import 'package:cnc_machine_domain/testing.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/src/testing/link_at_rest.dart';
import 'package:rove_application/src/use_cases/program_execution_use_case.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

class MockFileRepository extends Mock implements FileRepository {}

class MockCommandStreamingServiceFactory extends Mock
    implements CommandStreamingServiceFactory {}

class MockCommandStreamingService extends Mock
    implements CommandStreamingService {}

class MockProgramUploadClient extends Mock implements ProgramUploadClient {}

void main() {
  /// @spec §spec:program-execution — ProgramExecutionUseCase queues commands through buffer management
  group('ProgramExecutionUseCase', () {
    late ProgramExecutionUseCase useCase;
    late MockCommunicationRepository mockCommunicationRepository;
    late MockFileRepository mockFileRepository;
    late MockCommandStreamingServiceFactory mockStreamingFactory;
    late MockCommandStreamingService mockStreamingService;
    setUpAll(() {
      registerFallbackValue(const StatusRequestCommand());
      registerFallbackValue(<GCodeCommand>[]);
    });

    setUp(() {
      mockCommunicationRepository = MockCommunicationRepository();
      when(
        () => mockCommunicationRepository.controllerStartCount,
      ).thenReturn(0);
      mockFileRepository = MockFileRepository();
      mockStreamingFactory = MockCommandStreamingServiceFactory();
      mockStreamingService = MockCommandStreamingService();
      when(() => mockStreamingService.isFlowHeld).thenReturn(false);

      when(
        () => mockStreamingFactory.create(
          bufferStatusStream: any(named: 'bufferStatusStream'),
          plannerBlockCapacity: any(named: 'plannerBlockCapacity'),
        ),
      ).thenReturn(mockStreamingService);

      when(
        () => mockStreamingService.streamProgram(
          any(),
          lineIndices: any(named: 'lineIndices'),
        ),
      ).thenAnswer((_) => const Stream<StreamingProgress>.empty());

      // Default to grbl — the streaming path. LinuxCNC tests override this.
      when(
        mockCommunicationRepository.getConnectionBackend,
      ).thenAnswer((_) async => ControllerBackend.grblHal);

      final link = FakeConnectionStateProvider.opened();
      useCase = ProgramExecutionUseCase(
        communicationRepository: mockCommunicationRepository,
        fileRepository: mockFileRepository,
        runners: {
          ProgramPacing.sender: SenderPacedProgramRunner(
            communicationRepository: mockCommunicationRepository,
            streamingServiceFactory: mockStreamingFactory,
            bufferStatus: const Stream.empty(),
            readLinkGeneration: () => link.openLinkGeneration,
            linkMotion: FakeLinkMotionRecord(),
            controllerRestarts: const Stream.empty(),
            transportStaleChanges: const Stream.empty(),
            readTransportStale: () => false,
            schedule: (delay, callback) => () {},
          ),
        },
      );
    });

    group('startProgram', () {
      /// @spec §spec:program-execution — one program start at a time
      test('a second start while the first is in flight is refused, and '
          'the program streams once', () async {
        final selected = Completer<GCodeFile?>();
        when(
          () => mockFileRepository.getSelectedFile(),
        ).thenAnswer((_) => selected.future);

        final first = useCase.startProgram();
        final second = await useCase.startProgram();
        selected.complete(
          GCodeFile(filename: 'job.gcode', content: 'G0 X0\nG1 X10'),
        );
        await first;

        expect(second.isFailure, isTrue);
        verify(
          () => mockStreamingService.streamProgram(
            any(),
            lineIndices: any(named: 'lineIndices'),
          ),
        ).called(1);
      });

      test('should successfully start program execution', () async {
        // Arrange
        final file = GCodeFile(
          filename: 'test.gcode',
          content: 'G0 X0 Y0\nG1 X10 Y10',
          lineCount: 2,
          estimatedTime: const Duration(minutes: 5),
          boundingBox: BoundingBox.fromCoordinates(
            minX: 0,
            maxX: 10,
            minY: 0,
            maxY: 10,
            minZ: 0,
            maxZ: 0,
          ),
          sizeBytes: 1024,
          status: GCodeFileStatus.ready,
        );

        when(
          () => mockFileRepository.getSelectedFile(),
        ).thenAnswer((_) async => file);

        // Act
        final result = await useCase.startProgram();

        // Assert
        expect(result.isSuccess, isTrue);
        verify(() => mockFileRepository.getSelectedFile()).called(1);
        verify(
          () => mockStreamingFactory.create(
            bufferStatusStream: any(named: 'bufferStatusStream'),
            plannerBlockCapacity: any(named: 'plannerBlockCapacity'),
          ),
        ).called(1);
        verify(
          () => mockStreamingService.streamProgram(
            any(),
            lineIndices: any(named: 'lineIndices'),
          ),
        ).called(1);
      });

      test('should return failure when no file is selected', () async {
        // Arrange
        when(
          () => mockFileRepository.getSelectedFile(),
        ).thenAnswer((_) async => null);

        // Act
        final result = await useCase.startProgram();

        // Assert
        expect(result.isFailure, isTrue);
        expect(result.error.type, equals(ProgramErrorType.noFileSelected));
      });

      test('should return failure when file has no content', () async {
        // Arrange
        final file = GCodeFile(
          filename: 'test.gcode',
          content: '', // Empty content
          lineCount: 0,
          estimatedTime: Duration.zero,
          boundingBox: BoundingBox.fromCoordinates(
            minX: 0,
            maxX: 0,
            minY: 0,
            maxY: 0,
            minZ: 0,
            maxZ: 0,
          ),
          sizeBytes: 0,
          status: GCodeFileStatus.ready,
        );

        when(
          () => mockFileRepository.getSelectedFile(),
        ).thenAnswer((_) async => file);

        // Act
        final result = await useCase.startProgram();

        // Assert
        expect(result.isFailure, isTrue);
        expect(result.error.type, equals(ProgramErrorType.invalidFile));
      });

      test('should return progress stream on success', () async {
        // Arrange
        final file = GCodeFile(
          filename: 'test.gcode',
          content: 'G0 X0 Y0',
          lineCount: 1,
          estimatedTime: const Duration(minutes: 1),
          boundingBox: BoundingBox.fromCoordinates(
            minX: 0,
            maxX: 0,
            minY: 0,
            maxY: 0,
            minZ: 0,
            maxZ: 0,
          ),
          sizeBytes: 512,
          status: GCodeFileStatus.ready,
        );

        final progressController =
            StreamController<StreamingProgress>.broadcast();

        when(
          () => mockFileRepository.getSelectedFile(),
        ).thenAnswer((_) async => file);
        when(
          () => mockStreamingService.streamProgram(
            any(),
            lineIndices: any(named: 'lineIndices'),
          ),
        ).thenAnswer((_) => progressController.stream);

        // Act
        final result = await useCase.startProgram();

        // Assert
        expect(result.isSuccess, isTrue);
        expect(result.value.plan.totalCommands, 1);
        expect(result.value.plan.progress, isNotNull);

        await progressController.close();
      });
    });

    group('stopProgram', () {
      test('should successfully stop program execution', () async {
        // Arrange
        when(
          () => mockCommunicationRepository.sendCommand(any()),
        ).thenAnswer((_) async => true);

        // Act
        final result = await useCase.stopProgram();

        // Assert
        expect(result.isSuccess, isTrue);
        verify(
          () => mockCommunicationRepository.sendCommand(any()),
        ).called(1); // Reset command
      });

      test('should return failure when stop command fails', () async {
        // Arrange
        when(
          () => mockCommunicationRepository.sendCommand(any()),
        ).thenAnswer((_) async => false);

        // Act
        final result = await useCase.stopProgram();

        // Assert
        expect(result.isFailure, isTrue);
        expect(result.error.type, equals(ProgramErrorType.communicationFailed));
      });
    });

    group('pauseProgram', () {
      test('should successfully pause program execution', () async {
        // Arrange
        when(
          () => mockCommunicationRepository.sendCommand(any()),
        ).thenAnswer((_) async => true);

        // Act
        final result = await useCase.pauseProgram();

        // Assert
        expect(result.isSuccess, isTrue);
        verify(
          () => mockCommunicationRepository.sendCommand(any()),
        ).called(1); // Hold command
      });
    });

    group('resumeProgram', () {
      test('should successfully resume program execution', () async {
        // Arrange
        when(
          () => mockCommunicationRepository.sendCommand(any()),
        ).thenAnswer((_) async => true);

        // Act
        final result = await useCase.resumeProgram();

        // Assert
        expect(result.isSuccess, isTrue);
        verify(
          () => mockCommunicationRepository.sendCommand(any()),
        ).called(1); // Resume command
      });
    });

    group('confirmToolChange (grbl)', () {
      test(
        'sends the tool-changed ack and resumes the paused stream',
        () async {
          // grbl's M6 pauses the streaming sender; confirming the change
          // must both send the tool-changed/cycle-start and resume the
          // stream so execution continues (§spec:linuxcnc-display-supplant).
          final file = GCodeFile(
            filename: 'test.gcode',
            content: 'G0 X0\nM6 T1\nG1 X10 F500',
            lineCount: 3,
          );
          when(
            () => mockFileRepository.getSelectedFile(),
          ).thenAnswer((_) async => file);
          when(
            () => mockCommunicationRepository.sendCommand(any()),
          ).thenAnswer((_) async => true);

          await useCase.startProgram();
          final result = await useCase.confirmToolChange();

          expect(result.isSuccess, isTrue);
          verify(
            () => mockCommunicationRepository.sendCommand(
              const ToolChangedCommand(),
            ),
          ).called(1);
          // grbl resumes the streaming sender its M6 paused.
          verify(() => mockStreamingService.resume()).called(1);
        },
      );
    });

    group('commandToMotionIndex mapping', () {
      GCodeFile makeFile(String content) => GCodeFile(
        filename: 'test.gcode',
        content: content,
        lineCount: content.split('\n').length,
      );

      test('maps motion and non-motion commands correctly', () async {
        // Mixed G-code: G0, M3, G1, G1, M5, G0 (all on consecutive lines)
        // File line indices (0-based): 0, 1, 2, 3, 4, 5
        // Motion indices:              0, 0, 1, 2, 2, 3
        final file = makeFile(
          'G0 X10\nM3 S12000\nG1 X20 F500\nG1 Y10\nM5\nG0 Z5',
        );
        when(
          () => mockFileRepository.getSelectedFile(),
        ).thenAnswer((_) async => file);

        final result = await useCase.startProgram();

        expect(result.isSuccess, isTrue);
        expect(result.value.plan.totalMotionCommands, 4);
        expect(result.value.plan.commandToMotionIndex, {
          0: 0,
          1: 0,
          2: 1,
          3: 2,
          4: 2,
          5: 3,
        });
      });

      test(
        'a CAM-style modal run maps each bare axis line to its move',
        () async {
          // Lines 1 and 2 move in the modal G1; line 3 sets a feed only.
          final file = makeFile('G1 X0 Y0 F500\nX60\nY60\nG1 F200\nZ5');
          when(
            () => mockFileRepository.getSelectedFile(),
          ).thenAnswer((_) async => file);

          final result = await useCase.startProgram();

          expect(result.value.plan.totalMotionCommands, 4);
          expect(result.value.plan.commandToMotionIndex, {
            0: 0,
            1: 1,
            2: 2,
            3: 2,
            4: 3,
          });
        },
      );

      test('all motion commands produce sequential indices', () async {
        final file = makeFile('G0 X10\nG1 X20\nG1 Y10\nG0 Z5');
        when(
          () => mockFileRepository.getSelectedFile(),
        ).thenAnswer((_) async => file);

        final result = await useCase.startProgram();

        expect(result.isSuccess, isTrue);
        expect(result.value.plan.totalMotionCommands, 4);
        expect(result.value.plan.commandToMotionIndex, {
          0: 0,
          1: 1,
          2: 2,
          3: 3,
        });
      });

      test('non-motion preamble maps to -1 before first motion', () async {
        // G21 and M3 appear before any motion command
        final file = makeFile('G21\nM3 S12000\nG0 X10\nG1 X20');
        when(
          () => mockFileRepository.getSelectedFile(),
        ).thenAnswer((_) async => file);

        final result = await useCase.startProgram();

        expect(result.isSuccess, isTrue);
        expect(result.value.plan.totalMotionCommands, 2);
        expect(result.value.plan.commandToMotionIndex, {
          0: -1,
          1: -1,
          2: 0,
          3: 1,
        });
      });

      test('no motion commands produces all -1', () async {
        final file = makeFile('M3 S12000\nM5\nG21');
        when(
          () => mockFileRepository.getSelectedFile(),
        ).thenAnswer((_) async => file);

        final result = await useCase.startProgram();

        expect(result.isSuccess, isTrue);
        expect(result.value.plan.totalMotionCommands, 0);
        expect(result.value.plan.commandToMotionIndex, {0: -1, 1: -1, 2: -1});
      });

      test('recognizes G00/G01/G02/G03 variants', () async {
        final file = makeFile('G00 X10\nG01 X20\nG02 X30 I5 J0\nG03 X40 I5 J0');
        when(
          () => mockFileRepository.getSelectedFile(),
        ).thenAnswer((_) async => file);

        final result = await useCase.startProgram();

        expect(result.isSuccess, isTrue);
        expect(result.value.plan.totalMotionCommands, 4);
        expect(result.value.plan.commandToMotionIndex, {
          0: 0,
          1: 1,
          2: 2,
          3: 3,
        });
      });

      test('progress matches vertex UV1.x encoding', () async {
        // Given: 6 commands (all executable), 4 are motion
        // Vertex UV1.x for motion[i] = (i+1) / 4
        final file = makeFile(
          'G0 X10\nM3 S12000\nG1 X20 F500\nG1 Y10\nM5\nG0 Z5',
        );
        when(
          () => mockFileRepository.getSelectedFile(),
        ).thenAnswer((_) async => file);

        final result = await useCase.startProgram();
        final mapping = result.value.plan.commandToMotionIndex;
        final totalMotion = result.value.plan.totalMotionCommands;

        // File line 0 (G0 X10): motion index 0 → (0+1)/4 = 0.25
        expect((mapping[0]! + 1) / totalMotion, closeTo(0.25, 1e-10));
        // File line 1 (M3): motion index 0 → holds at 0.25
        expect((mapping[1]! + 1) / totalMotion, closeTo(0.25, 1e-10));
        // File line 2 (G1 X20): motion index 1 → (1+1)/4 = 0.5
        expect((mapping[2]! + 1) / totalMotion, closeTo(0.5, 1e-10));
        // File line 3 (G1 Y10): motion index 2 → (2+1)/4 = 0.75
        expect((mapping[3]! + 1) / totalMotion, closeTo(0.75, 1e-10));
        // File line 4 (M5): motion index 2 → holds at 0.75
        expect((mapping[4]! + 1) / totalMotion, closeTo(0.75, 1e-10));
        // File line 5 (G0 Z5): motion index 3 → (3+1)/4 = 1.0
        expect((mapping[5]! + 1) / totalMotion, closeTo(1.0, 1e-10));
      });

      test('comments and blanks excluded from mapping', () async {
        // File: line 0=G0, line 1=comment, line 2=G1, line 3=blank, line 4=G1
        final file = makeFile('G0 X10\n; comment\nG1 X20\n\nG1 Y10');
        when(
          () => mockFileRepository.getSelectedFile(),
        ).thenAnswer((_) async => file);

        final result = await useCase.startProgram();

        expect(result.isSuccess, isTrue);
        expect(result.value.plan.totalMotionCommands, 3);
        // Only executable file line indices have entries
        expect(result.value.plan.commandToMotionIndex, {0: 0, 2: 1, 4: 2});
      });
    });

    group('reset', () {
      test('second program after reset reads its own line numbers', () async {
        // Arrange — two distinct programs with different line counts
        final program1 = GCodeFile(
          filename: 'program1.gcode',
          content: 'G0 X0 Y0\nG1 X10 Y10\nG1 X20 Y20',
          lineCount: 3,
        );
        final program2 = GCodeFile(
          filename: 'program2.gcode',
          content: 'G0 Z5\nG1 Z-1 F50',
          lineCount: 2,
        );

        // Run program 1
        when(
          () => mockFileRepository.getSelectedFile(),
        ).thenAnswer((_) async => program1);
        final first = await useCase.startProgram();

        expect(first.value.plan.reportedLines.fileLineIndex(3), 2);

        // Reset between runs
        useCase.reset();

        // Run program 2
        when(
          () => mockFileRepository.getSelectedFile(),
        ).thenAnswer((_) async => program2);
        final result = await useCase.startProgram();

        // Assert — the numbers of program 2, which sent no third line
        expect(result.isSuccess, isTrue);
        final reportedLines = result.value.plan.reportedLines;
        // Sparse N-words: N1 maps to file line 0, N2 maps to file line 1
        expect(reportedLines.fileLineIndex(1), 0);
        expect(reportedLines.fileLineIndex(2), 1);
        expect(reportedLines.fileLineIndex(3), isNull);
      });
    });
  });

  /// @spec §spec:linuxcnc-program-execution — LinuxCNC owns and paces the program. The use case
  /// uploads the file, opens that controller path, and runs it, then routes
  /// pause/resume/stop to the typed program commands. No streaming.
  group(
    'ProgramExecutionUseCase LinuxCNC (§spec:linuxcnc-program-execution)',
    () {
      late ProgramExecutionUseCase useCase;
      late MockCommunicationRepository comms;
      late MockFileRepository files;
      late MockCommandStreamingServiceFactory streamingFactory;
      late MockProgramUploadClient uploadClient;

      final file = GCodeFile(
        filename: 'panel.ngc',
        content: 'G0 X0 Y0\nG1 X10 Y10\nM2',
        lineCount: 3,
        estimatedTime: const Duration(minutes: 2),
        boundingBox: BoundingBox.fromCoordinates(
          minX: 0,
          maxX: 10,
          minY: 0,
          maxY: 10,
          minZ: 0,
          maxZ: 0,
        ),
        sizeBytes: 24,
        status: GCodeFileStatus.ready,
      );

      setUpAll(() {
        registerFallbackValue(const StatusRequestCommand());
      });

      setUp(() {
        comms = MockCommunicationRepository();
        when(() => comms.controllerStartCount).thenReturn(0);
        files = MockFileRepository();
        streamingFactory = MockCommandStreamingServiceFactory();
        uploadClient = MockProgramUploadClient();

        when(
          comms.getConnectionBackend,
        ).thenAnswer((_) async => ControllerBackend.linuxCnc);
        when(() => comms.sendCommand(any())).thenAnswer((_) async => true);
        when(() => files.getSelectedFile()).thenAnswer((_) async => file);
        when(() => uploadClient.upload(any(), any())).thenAnswer(
          (_) async => const UploadedProgram(
            controllerPath: '/var/lib/linuxcnc/rove/panel.ngc',
            sha256: 'abc',
            size: 24,
          ),
        );

        final link = FakeConnectionStateProvider.opened();
        useCase = ProgramExecutionUseCase(
          communicationRepository: comms,
          fileRepository: files,
          runners: {
            ProgramPacing.sender: SenderPacedProgramRunner(
              communicationRepository: comms,
              streamingServiceFactory: streamingFactory,
              bufferStatus: const Stream.empty(),
              readLinkGeneration: () => link.openLinkGeneration,
              linkMotion: FakeLinkMotionRecord(),
              controllerRestarts: const Stream.empty(),
              transportStaleChanges: const Stream.empty(),
              readTransportStale: () => false,
              schedule: (delay, callback) => () {},
            ),
            ProgramPacing.controller: ControllerPacedProgramRunner(
              communicationRepository: comms,
              uploadClient: uploadClient,
              readLinkGeneration: () => link.openLinkGeneration,
              loadedProgram: const Stream.empty(),
              interpreterReadLine: const Stream.empty(),
              executingLine: const Stream.empty(),
              controllerErrors: const Stream.empty(),
              readSelectedProgram: () => files.selectedFile,
              schedule: (delay, callback) => () {},
            ),
          },
        );
      });

      test('start uploads, opens the controller path, then runs', () async {
        final result = await useCase.startProgram();

        expect(result.isSuccess, isTrue);
        // The file is uploaded once under its own name.
        verify(
          () => uploadClient.upload('panel.ngc', file.content.codeUnits),
        ).called(1);
        // Open targets the controller path the upload returned.
        verify(
          () => comms.sendCommand(
            const ProgramOpenCommand('/var/lib/linuxcnc/rove/panel.ngc'),
          ),
        ).called(1);
        // Then run from the top.
        verify(() => comms.sendCommand(const ProgramRunCommand())).called(1);
        // No streaming service is created on the LinuxCNC path.
        verifyNever(
          () => streamingFactory.create(
            bufferStatusStream: any(named: 'bufferStatusStream'),
            plannerBlockCapacity: any(named: 'plannerBlockCapacity'),
          ),
        );
      });

      test(
        'start carries the program lines for rendering, no progress',
        () async {
          final result = await useCase.startProgram();

          final value = result.value;
          expect(value.plan.programLines, ['G0 X0 Y0', 'G1 X10 Y10', 'M2']);
          // The controller reports the 1-based line of its own file.
          expect(value.plan.reportedLines.fileLineIndex(3), 2);
          // The controller has yet to confirm the run.
          expect(value.status, const RunStarting());
          await expectLater(value.plan.progress, emitsDone);
        },
      );

      test('start reports the file line count as totalCommands', () async {
        final result = await useCase.startProgram();

        // The controller reports the executing *file* line, so the Current Job
        // pane's denominator is the file's total line count — not 0.
        expect(result.value.plan.totalCommands, 3);
      });

      test('totalCommands excludes the trailing-newline phantom line', () async {
        when(() => files.getSelectedFile()).thenAnswer(
          (_) async => GCodeFile(
            filename: 'panel.ngc',
            // Trailing newline (the universal G-code convention) — split('\n')
            // appends an empty element the controller never reports.
            content: 'G0 X0 Y0\nG1 X10 Y10\nM2\n',
            lineCount: 3,
          ),
        );

        final result = await useCase.startProgram();

        // 3 real lines, not 4 — otherwise progress caps at 3/4 and never
        // reaches completion.
        expect(result.value.plan.totalCommands, 3);
      });

      test(
        'start builds a file-line-keyed motion mapping for the cursor',
        () async {
          final result = await useCase.startProgram();

          final value = result.value;
          // Two motion lines (G0, G1); M2 is non-motion. File line 0 → motion 0,
          // line 1 → motion 1, line 2 (M2) inherits motion 1.
          expect(value.plan.totalMotionCommands, 2);
          expect(value.plan.commandToMotionIndex, {0: 0, 1: 1, 2: 1});
        },
      );

      test('an upload failure is an execution error', () async {
        when(
          () => uploadClient.upload(any(), any()),
        ).thenThrow(const ProgramUploadException('checksum mismatch'));

        final result = await useCase.startProgram();

        expect(result.isFailure, isTrue);
        expect(result.error.type, ProgramErrorType.executionFailed);
        verifyNever(() => comms.sendCommand(any()));
      });

      test('pause/resume/stop route to the typed program commands', () async {
        await useCase.startProgram();

        await useCase.pauseProgram();
        verify(() => comms.sendCommand(const ProgramPauseCommand())).called(1);

        await useCase.resumeProgram();
        verify(() => comms.sendCommand(const ProgramResumeCommand())).called(1);

        await useCase.stopProgram();
        verify(() => comms.sendCommand(const ProgramStopCommand())).called(1);
        // No grbl realtime commands on the LinuxCNC path.
        verifyNever(() => comms.sendCommand(const FeedHoldCommand()));
        verifyNever(() => comms.sendCommand(const SoftResetCommand()));
      });

      test(
        'confirmToolChange acks the handshake, not a program resume',
        () async {
          await useCase.startProgram();

          await useCase.confirmToolChange();
          // The interpreter owns M6; confirming drives the io handshake, so
          // it is a tool_changed ack — never a cycle-start or program resume
          // (§spec:linuxcnc-display-supplant).
          verify(() => comms.sendCommand(const ToolChangedCommand())).called(1);
          verifyNever(() => comms.sendCommand(const CycleStartCommand()));
          verifyNever(() => comms.sendCommand(const ProgramResumeCommand()));
        },
      );
    },
  );
}
