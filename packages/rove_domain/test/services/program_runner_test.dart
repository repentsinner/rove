import 'dart:convert';

import 'package:cnc_machine_domain/testing.dart';
import 'package:gcode_core/gcode_core.dart'
    show BoundingBox, GCodeParser, GCodePath;
import 'package:mocktail/mocktail.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

class MockCommandStreamingServiceFactory extends Mock
    implements CommandStreamingServiceFactory {}

class MockProgramUploadClient extends Mock implements ProgramUploadClient {}

/// @spec §spec:backend-seam — program pacing is a property of the backend,
/// and each pacing has one runner.
void main() {
  final file = GCodeFile(
    filename: 'part.nc',
    content: '(setup)\nG0 X1\nM3 S1000\nG1 X2\n',
    lineCount: 4,
    estimatedTime: Duration.zero,
    boundingBox: BoundingBox.fromCoordinates(
      minX: 0,
      maxX: 2,
      minY: 0,
      maxY: 0,
      minZ: 0,
      maxZ: 0,
    ),
    sizeBytes: 30,
    status: GCodeFileStatus.ready,
  );

  group('ProgramPacing', () {
    test('grblHAL is sender-paced: it has no file of its own', () {
      expect(ControllerBackend.grblHal.programPacing, ProgramPacing.sender);
    });

    test('LinuxCNC is controller-paced: it runs its own file', () {
      expect(
        ControllerBackend.linuxCnc.programPacing,
        ProgramPacing.controller,
      );
    });
  });

  /// @spec §spec:execution-pacing — one status type for a run, whoever
  /// paces it.
  group('RunStatus', () {
    test('statuses of one kind with the same facts are equal', () {
      expect(const RunRunning(), const RunRunning());
      expect(
        const RunAborting(faultLineIndex: 3, controllerMessage: 'no tool'),
        const RunAborting(faultLineIndex: 3, controllerMessage: 'no tool'),
      );
      expect(
        const RunAborted(faultLineIndex: 3, controllerMessage: 'no tool'),
        const RunAborted(faultLineIndex: 3, controllerMessage: 'no tool'),
      );
    });

    test('a fault at another line, or with another message, is another '
        'status', () {
      const aborting = RunAborting(
        faultLineIndex: 3,
        controllerMessage: 'no tool',
      );
      expect(
        aborting,
        isNot(
          const RunAborting(faultLineIndex: 4, controllerMessage: 'no tool'),
        ),
      );
      expect(
        aborting,
        isNot(const RunAborting(faultLineIndex: 3, controllerMessage: 'limit')),
      );

      const aborted = RunAborted(
        faultLineIndex: 3,
        controllerMessage: 'no tool',
      );
      expect(
        aborted,
        isNot(
          const RunAborted(faultLineIndex: 4, controllerMessage: 'no tool'),
        ),
      );
      expect(
        aborted,
        isNot(const RunAborted(faultLineIndex: 3, controllerMessage: 'limit')),
      );
    });

    test('a halt of another kind, or an alarm with another code, is '
        'another status', () {
      expect(
        const RunFailed(MachineHalt.alarm, alarmCode: 3),
        const RunFailed(MachineHalt.alarm, alarmCode: 3),
      );
      expect(
        const RunFailed(MachineHalt.alarm, alarmCode: 3),
        isNot(const RunFailed(MachineHalt.alarm, alarmCode: 9)),
      );
      expect(
        const RunFailed(MachineHalt.eStop),
        isNot(const RunFailed(MachineHalt.machineOff)),
      );
      expect(
        const RunAborted(haltedBy: MachineHalt.eStop),
        isNot(const RunAborted(haltedBy: MachineHalt.machineOff)),
      );
      expect(
        const RunAborted(haltedBy: MachineHalt.eStop),
        isNot(const RunAborted()),
      );
    });

    test('an e-stop and a machine off stop all motion, and an alarm is '
        'not said to', () {
      expect(MachineHalt.eStop.stopsAllMotion, isTrue);
      expect(MachineHalt.machineOff.stopsAllMotion, isTrue);
      expect(MachineHalt.alarm.stopsAllMotion, isFalse);
    });

    test('a run finishing on the machine is not the run still being '
        'fed', () {
      expect(const RunRunning(finishing: true), isNot(const RunRunning()));
    });

    test('a refusal is known by its reason', () {
      expect(
        const RunStartRefused('not homed'),
        isNot(const RunStartRefused('no tool')),
      );
    });

    test('a run is in progress from its start until an outcome', () {
      const inProgress = <RunStatus>[
        RunStarting(),
        RunRunning(),
        RunPaused(),
        RunToolChange(),
        RunAborting(),
      ];
      const notInProgress = <RunStatus>[
        RunNotRunning(),
        RunCompleted(),
        RunStopped(),
        RunAborted(),
        RunFailed(MachineHalt.eStop),
        RunInterrupted(),
        RunStartRefused('not homed'),
      ];

      expect(inProgress.every((status) => status.inProgress), isTrue);
      expect(notInProgress.any((status) => status.inProgress), isFalse);
    });

    test('each status in progress reads as its own run phase', () {
      expect(const RunStarting().phase, RunPhase.starting);
      expect(const RunRunning().phase, RunPhase.running);
      expect(const RunPaused().phase, RunPhase.paused);
      expect(const RunToolChange().phase, RunPhase.toolChange);
      expect(const RunAborting().phase, RunPhase.aborting);
      expect(const RunCompleted().phase, RunPhase.notRunning);
    });
  });

  /// @spec §spec:linuxcnc-program-execution — the open and the run go to
  /// the controller the upload went to.
  group('a controller-paced start', () {
    const uploadedPath = '/programs/part.nc';

    // What the refusal says of a link that changed before the open, and
    // of one that changed after it.
    const nothingSent = 'was not opened or started';
    const mayHaveStarted = 'may have been opened or started';

    late MockCommunicationRepository repository;
    late MockProgramUploadClient uploadClient;
    late FakeConnectionStateProvider link;
    late ControllerPacedProgramRunner runner;

    /// Drops the link and opens one to another controller.
    void reconnect() => link
      ..emit(const CncDisconnected())
      ..emit(
        const CncConnected(
          url: 'ws://other.test',
          machineStatus: MachineStatus.idle,
          backend: ControllerBackend.grblHal,
        ),
      );

    List<MachineCommand> sent() => verify(
      () => repository.sendCommand(captureAny()),
    ).captured.cast<MachineCommand>();

    setUpAll(() => registerFallbackValue(const ProgramRunCommand()));

    setUp(() {
      repository = MockCommunicationRepository();
      uploadClient = MockProgramUploadClient();
      link = FakeConnectionStateProvider.opened();
      when(() => repository.sendCommand(any())).thenAnswer((_) async => true);
      when(() => uploadClient.upload(any(), any())).thenAnswer(
        (_) async => UploadedProgram(
          controllerPath: uploadedPath,
          sha256: '',
          size: file.content.length,
        ),
      );
      runner = ControllerPacedProgramRunner(
        communicationRepository: repository,
        uploadClient: uploadClient,
        readLinkGeneration: () => link.openLinkGeneration,
        loadedProgram: const Stream.empty(),
        interpreterReadLine: const Stream.empty(),
        executingLine: const Stream.empty(),
        controllerErrors: const Stream.empty(),
        readSelectedProgram: () => null,
        schedule: (delay, callback) => () {},
      );
      addTearDown(runner.dispose);
    });

    test('uploads, opens and runs on one link', () async {
      final result = await runner.start(file);

      expect(result.isSuccess, isTrue);
      expect(result.value.controllerPath, uploadedPath);
      expect(sent(), const [
        ProgramOpenCommand(uploadedPath),
        ProgramRunCommand(),
      ]);
    });

    test('uploads the program as UTF-8', () async {
      final accented = GCodeFile(
        filename: 'part.nc',
        content: '(roughing — 2 passes, 3 °)\nG1 X1 F100\n',
      );

      await runner.start(accented);

      final body =
          verify(
                () => uploadClient.upload('part.nc', captureAny()),
              ).captured.single
              as List<int>;
      expect(body, utf8.encode(accented.content));
    });

    test('uploads nothing with no link open', () async {
      link.emit(const CncDisconnected());

      final result = await runner.start(file);

      expect(result.isFailure, isTrue);
      expect(result.error.type, ProgramErrorType.machineNotReady);
      verifyNever(() => uploadClient.upload(any(), any()));
      verifyNever(() => repository.sendCommand(any()));
    });

    test('opens nothing when the link changed during the upload', () async {
      when(() => uploadClient.upload(any(), any())).thenAnswer((_) async {
        reconnect();
        return UploadedProgram(
          controllerPath: uploadedPath,
          sha256: '',
          size: file.content.length,
        );
      });

      final result = await runner.start(file);

      expect(result.isFailure, isTrue);
      expect(result.error.type, ProgramErrorType.communicationFailed);
      expect(result.error.message, contains(nothingSent));
      verifyNever(() => repository.sendCommand(any()));
    });

    test('runs nothing when the link changed during the open', () async {
      when(
        () => repository.sendCommand(const ProgramOpenCommand(uploadedPath)),
      ).thenAnswer((_) async {
        reconnect();
        return true;
      });

      final result = await runner.start(file);

      // The open went out, so the operator is told where it may have landed.
      expect(result.isFailure, isTrue);
      expect(result.error.message, contains(mayHaveStarted));
      expect(result.error.message, isNot(contains(nothingSent)));
      expect(sent(), const [ProgramOpenCommand(uploadedPath)]);
    });

    test('reports no start on a link that changed during the run '
        'request', () async {
      when(() => repository.sendCommand(const ProgramRunCommand())).thenAnswer((
        _,
      ) async {
        reconnect();
        return true;
      });

      final result = await runner.start(file);

      expect(result.isFailure, isTrue);
      expect(result.error.message, contains(mayHaveStarted));
    });

    test('reports no upload failure for a link that changed', () async {
      when(() => uploadClient.upload(any(), any())).thenAnswer((_) async {
        reconnect();
        throw const ProgramUploadException('upload transport failed');
      });

      final result = await runner.start(file);

      expect(result.error.message, contains(nothingSent));
    });
  });

  /// @spec §spec:work-envelope-protection — the cursor indexes the moves the
  /// parse makes, which the scene draws.
  group('motion index', () {
    GCodePath parse(String content) => GCodeParser().parseString(content);

    test('by file line maps every line, -1 before the first motion', () {
      final index = motionIndexByFileLine(
        parse('(setup)\nG0 X1\nM3 S1000\nG01 X2'),
        4,
      );

      expect(index.byFileLine, {0: -1, 1: 0, 2: 0, 3: 1});
      expect(index.totalMotionCommands, 2);
    });

    test('by command maps only the executable lines', () {
      // Commands at file lines 1, 2 and 3; line 0 is a comment.
      final index = motionIndexByCommand(
        parse('(setup)\nG0 X1\nM3 S1000\nG1 X2'),
        [1, 2, 3],
      );

      expect(index.byFileLine, {1: 0, 2: 0, 3: 1});
      expect(index.totalMotionCommands, 2);
    });

    // CAM output: bare axis lines move, and a motion word alone does not.
    const camProgram = 'G1 X0 Y0 F500\nX60\nY60\nG1 F200\nG0\nZ5';

    test('a modal run indexes each bare axis line as a move', () {
      final index = motionIndexByFileLine(parse(camProgram), 6);

      expect(index.byFileLine, {0: 0, 1: 1, 2: 2, 3: 2, 4: 2, 5: 3});
      expect(index.totalMotionCommands, 4);
    });

    test('a sender-paced run indexes the modal run the same way', () {
      final index = motionIndexByCommand(parse(camProgram), [0, 1, 2, 3, 4, 5]);

      expect(index.byFileLine, {0: 0, 1: 1, 2: 2, 3: 2, 4: 2, 5: 3});
      expect(index.totalMotionCommands, 4);
    });

    test('reported line count drops the trailing-newline phantom line', () {
      expect(reportedLineCount(['G0 X1', 'G1 X2', '']), 2);
      expect(reportedLineCount(['G0 X1', 'G1 X2']), 2);
      expect(reportedLineCount(const []), 0);
    });
  });
}
