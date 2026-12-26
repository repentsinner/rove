import 'dart:async';

import 'package:gcode_core/gcode_core.dart' show BoundingBox;
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/src/use_cases/program_execution_use_case.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

class MockFileRepository extends Mock implements FileRepository {}

/// Records the calls it receives and reports [accepts] for each control.
/// Its run's status is whatever the test reports.
class _FakeRunner implements ProgramRunner {
  _FakeRunner(this._pacing);

  final ProgramPacing _pacing;
  bool accepts = true;
  final List<String> calls = [];
  final StreamController<RunStatus> _statusChanges =
      StreamController<RunStatus>.broadcast(sync: true);

  @override
  RunStatus status = const RunNotRunning();

  @override
  ProgramRunPlan? plan;

  @override
  Stream<RunStatus> get statusChanges => _statusChanges.stream;

  /// The runner's run moves to [next], as on a report from its controller.
  void reports(RunStatus next) {
    status = next;
    _statusChanges.add(next);
  }

  @override
  Future<Result<ProgramRunPlan, ProgramError>> start(GCodeFile file) async {
    calls.add('start');
    final started = ProgramRunPlan(
      program: file,
      totalCommands: 2,
      progress: const Stream<StreamingProgress>.empty(),
      programLines: const ['G0 X1', 'G1 X2'],
      commandToMotionIndex: const {0: 0, 1: 1},
      totalMotionCommands: 2,
      reportedLines: ReportedLines.numbered(const {1: 0, 2: 1}),
    );
    plan = started;
    // A sender's run is running as the start returns, and a controller's
    // waits on the controller.
    status = _pacing == ProgramPacing.sender
        ? const RunRunning()
        : const RunStarting();
    return Result.success(started);
  }

  @override
  void observeMachine({
    required SafetyState safety,
    required ActivityState activity,
  }) => calls.add('observeMachine $safety $activity');

  @override
  bool excludesJog = false;

  @override
  void linkClosed() => calls.add('linkClosed');

  @override
  void runEnded() {
    calls.add('runEnded');
    status = const RunNotRunning();
  }

  Future<bool> _record(String call) async {
    calls.add(call);
    return accepts;
  }

  @override
  Future<bool> pause() => _record('pause');

  @override
  Future<bool> resume() => _record('resume');

  @override
  Future<bool> stop() => _record('stop');

  @override
  Future<bool> confirmToolChange() => _record('confirmToolChange');

  @override
  void reset() => calls.add('reset');

  @override
  void dispose() => calls.add('dispose');
}

/// @spec §spec:backend-seam — the use case selects a runner by the
/// connected backend's program pacing and delegates to it. It holds no
/// mechanism of its own and names no backend.
void main() {
  late MockCommunicationRepository communicationRepository;
  late MockFileRepository fileRepository;
  late _FakeRunner senderRunner;
  late _FakeRunner controllerRunner;
  late ProgramExecutionUseCase useCase;

  final file = GCodeFile(
    filename: 'part.nc',
    content: 'G0 X1\nG1 X2',
    lineCount: 2,
    estimatedTime: Duration.zero,
    boundingBox: BoundingBox.fromCoordinates(
      minX: 0,
      maxX: 2,
      minY: 0,
      maxY: 0,
      minZ: 0,
      maxZ: 0,
    ),
    sizeBytes: 11,
    status: GCodeFileStatus.ready,
  );

  ProgramExecutionUseCase build() => ProgramExecutionUseCase(
    communicationRepository: communicationRepository,
    fileRepository: fileRepository,
    runners: {
      ProgramPacing.sender: senderRunner,
      ProgramPacing.controller: controllerRunner,
    },
  );

  void connectedTo(ControllerBackend? backend) => when(
    communicationRepository.getConnectionBackend,
  ).thenAnswer((_) async => backend);

  setUp(() {
    communicationRepository = MockCommunicationRepository();
    fileRepository = MockFileRepository();
    senderRunner = _FakeRunner(ProgramPacing.sender);
    controllerRunner = _FakeRunner(ProgramPacing.controller);
    when(() => fileRepository.getSelectedFile()).thenAnswer((_) async => file);
    useCase = build();
  });

  group('startProgram', () {
    test('a sender-paced backend starts on the sender runner', () async {
      connectedTo(ControllerBackend.grblHal);

      final result = await useCase.startProgram();

      expect(result.isSuccess, isTrue);
      expect(senderRunner.calls, ['start']);
      expect(controllerRunner.calls, isEmpty);
    });

    test(
      'a controller-paced backend starts on the controller runner',
      () async {
        connectedTo(ControllerBackend.linuxCnc);

        final result = await useCase.startProgram();

        expect(result.isSuccess, isTrue);
        expect(controllerRunner.calls, ['start']);
        expect(senderRunner.calls, isEmpty);
      },
    );

    test('exposes the plan the runner returned', () async {
      connectedTo(ControllerBackend.grblHal);

      final result = await useCase.startProgram();

      expect(result.value.plan.totalCommands, 2);
      expect(result.value.plan.program, file);
      expect(result.value.plan.reportedLines.fileLineIndex(2), 1);
      expect(result.value.plan.commandToMotionIndex, {0: 0, 1: 1});
      expect(senderRunner.calls, ['start']);
      expect(controllerRunner.calls, isEmpty);
    });

    test("carries the run's status as the start left it", () async {
      connectedTo(ControllerBackend.grblHal);
      expect((await useCase.startProgram()).value.status, const RunRunning());

      useCase.reset();
      connectedTo(ControllerBackend.linuxCnc);
      final awaited = (await useCase.startProgram()).value;

      expect(awaited.status, const RunStarting());
      expect(controllerRunner.calls, ['start']);
    });

    test('with no controller connected, nothing starts', () async {
      connectedTo(null);

      final result = await useCase.startProgram();

      expect(result.isFailure, isTrue);
      expect(result.error.type, ProgramErrorType.machineNotReady);
      expect(senderRunner.calls, isEmpty);
      expect(controllerRunner.calls, isEmpty);
    });
  });

  group('controls', () {
    test('route to the runner that started the run, even if the reported '
        'backend changes', () async {
      connectedTo(ControllerBackend.grblHal);
      await useCase.startProgram();
      connectedTo(ControllerBackend.linuxCnc);

      await useCase.pauseProgram();
      await useCase.resumeProgram();
      await useCase.confirmToolChange();
      await useCase.stopProgram();

      expect(senderRunner.calls, [
        'start',
        'pause',
        'resume',
        'confirmToolChange',
        'stop',
      ]);
      expect(controllerRunner.calls, isEmpty);
    });

    test(
      'with no active run, route to the connected backend\'s runner',
      () async {
        connectedTo(ControllerBackend.linuxCnc);

        final result = await useCase.stopProgram();

        expect(result.isSuccess, isTrue);
        expect(controllerRunner.calls, ['stop']);
        expect(senderRunner.calls, isEmpty);
      },
    );

    test('a refused control is a communication failure', () async {
      connectedTo(ControllerBackend.grblHal);
      senderRunner.accepts = false;

      final result = await useCase.pauseProgram();

      expect(result.isFailure, isTrue);
      expect(result.error.type, ProgramErrorType.communicationFailed);
    });

    test('with no run and no connection, a control fails', () async {
      connectedTo(null);

      final result = await useCase.stopProgram();

      expect(result.isFailure, isTrue);
      expect(result.error.type, ProgramErrorType.communicationFailed);
    });
  });

  /// @spec §spec:execution-pacing — each runner owns its run's status, and
  /// the use case reports the status of the one run there is.
  group('run status', () {
    const executing = ActivityExecuting(context: ExecutionContext.program);

    test('is no run before any runner has one', () {
      expect(useCase.runStatus, const RunNotRunning());
      expect(useCase.runPlan, isNull);
    });

    test('is the status of the runner that started the run', () async {
      connectedTo(ControllerBackend.linuxCnc);
      await useCase.startProgram();

      expect(useCase.runStatus, const RunStarting());
      expect(useCase.runPlan, same(controllerRunner.plan));

      controllerRunner.reports(const RunRunning());

      expect(useCase.runStatus, const RunRunning());
    });

    test('excludes a jog exactly when the runner of the run in progress '
        'says so', () async {
      expect(useCase.runExcludesJog, isFalse);

      connectedTo(ControllerBackend.grblHal);
      await useCase.startProgram();
      expect(useCase.runExcludesJog, isFalse);

      senderRunner.excludesJog = true;
      expect(useCase.runExcludesJog, isTrue);

      // The other runner has no run, and its answer is not asked for.
      senderRunner.excludesJog = false;
      controllerRunner.excludesJog = true;
      expect(useCase.runExcludesJog, isFalse);
    });

    test('disposes every runner when it is disposed', () {
      useCase.dispose();

      expect(senderRunner.calls, ['dispose']);
      expect(controllerRunner.calls, ['dispose']);
    });

    test('reports a closed link to every runner', () {
      useCase.linkClosed();

      expect(senderRunner.calls, ['linkClosed']);
      expect(controllerRunner.calls, ['linkClosed']);
    });

    test('is interrupted when the run its runner started ends so', () async {
      connectedTo(ControllerBackend.grblHal);
      await useCase.startProgram();

      senderRunner.reports(const RunInterrupted());

      expect(useCase.runStatus, const RunInterrupted());
    });

    test('reports the machine to every runner, its safety and its '
        'activity', () {
      const eStop = SafetyEStop(recovery: EStopRecovery.reset);

      useCase.observeMachine(safety: eStop, activity: executing);

      expect(senderRunner.calls, ['observeMachine $eStop $executing']);
      expect(controllerRunner.calls, ['observeMachine $eStop $executing']);
    });

    test('is the status of a runner that took up a run by itself', () {
      controllerRunner.reports(const RunPaused());

      expect(useCase.runStatus, const RunPaused());
    });

    test('routes later controls to the runner that took up the run', () async {
      connectedTo(ControllerBackend.grblHal);
      controllerRunner.reports(const RunRunning());
      expect(useCase.runStatus, const RunRunning());

      await useCase.pauseProgram();

      expect(controllerRunner.calls, ['pause']);
      expect(senderRunner.calls, isEmpty);
    });

    test('follows a run another runner takes up after the last one '
        'ended', () async {
      connectedTo(ControllerBackend.grblHal);
      await useCase.startProgram();
      senderRunner.reports(const RunCompleted());
      expect(useCase.runStatus, const RunCompleted());

      controllerRunner.reports(const RunRunning());

      expect(useCase.runStatus, const RunRunning());
    });

    test('announces each change with the status as it then stands', () async {
      final seen = <RunStatus>[];
      final subscription = useCase.runStatusChanges.listen(
        (_) => seen.add(useCase.runStatus),
      );
      addTearDown(subscription.cancel);

      controllerRunner
        ..reports(const RunRunning())
        ..reports(const RunPaused());

      expect(seen, const [RunRunning(), RunPaused()]);
    });

    test('tells the runner of the run that the caller ended it', () async {
      connectedTo(ControllerBackend.grblHal);
      await useCase.startProgram();

      useCase.runEnded();

      expect(senderRunner.calls, ['start', 'runEnded']);
      expect(controllerRunner.calls, isEmpty);
      expect(useCase.runStatus, const RunNotRunning());
    });

    test('an ended run leaves its runner the one controls route '
        'to', () async {
      connectedTo(ControllerBackend.grblHal);
      await useCase.startProgram();
      useCase.runEnded();
      connectedTo(ControllerBackend.linuxCnc);

      await useCase.stopProgram();

      expect(senderRunner.calls, ['start', 'runEnded', 'stop']);
    });
  });

  test('reset forgets the run and resets its runner', () async {
    connectedTo(ControllerBackend.grblHal);
    await useCase.startProgram();

    useCase.reset();

    expect(senderRunner.calls, ['start', 'reset']);
  });

  test('a control after reset routes by the connected backend', () async {
    connectedTo(ControllerBackend.grblHal);
    await useCase.startProgram();
    useCase.reset();

    connectedTo(ControllerBackend.linuxCnc);
    await useCase.pauseProgram();

    expect(senderRunner.calls, ['start', 'reset']);
    expect(controllerRunner.calls, ['pause']);
  });
}
