import 'dart:async';

import 'package:cnc_machine_domain/testing.dart';
import 'package:gcode_core/gcode_core.dart' show BoundingBox;
import 'package:mocktail/mocktail.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_domain/testing.dart';
import 'package:test/test.dart';

class _MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

class _MockCommandStreamingServiceFactory extends Mock
    implements CommandStreamingServiceFactory {}

class _MockCommandStreamingService extends Mock
    implements CommandStreamingService {}

class _MockProgramUploadClient extends Mock implements ProgramUploadClient {}

/// A comment, a rapid, a spindle start, and a feed move: two motion
/// commands on file lines 1 and 3.
const String _programContent = '(setup)\nG0 X1\nM3 S1000\nG1 X2';
const int _firstMotionLine = 1;
const int _secondMotionLine = 3;
const int _motionCommandCount = 2;

final GCodeFile _file = GCodeFile(
  filename: 'part.nc',
  content: _programContent,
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
  sizeBytes: _programContent.length,
  status: GCodeFileStatus.ready,
);

/// The operator's control requests, which every pacing answers.
final Map<String, Future<bool> Function(ProgramRunner)> _controlRequests = {
  'pause': (runner) => runner.pause(),
  'resume': (runner) => runner.resume(),
  'stop': (runner) => runner.stop(),
  'confirmToolChange': (runner) => runner.confirmToolChange(),
};

/// A runner under the contract, with the one step that differs by pacing.
typedef ContractRunner = ({
  ProgramRunner runner,

  /// Brings a started run to [RunRunning], by whatever its pacing takes:
  /// nothing for a run the sender feeds, the controller's own report for a
  /// run the controller paces.
  void Function() untilRunning,
});

/// What a caller above the seam may rely on from any [ProgramRunner],
/// whichever pacing it implements.
///
/// [create] builds the runner around [CommunicationRepository], the one
/// collaborator every pacing sends its controller requests through.
void programRunnerContract(
  String pacingName,
  ContractRunner Function(CommunicationRepository repository) create,
) {
  /// @spec §spec:seam-correctness-testing — one runner contract, run by
  /// the runner of every pacing.
  group('ProgramRunner contract: $pacingName', () {
    late _MockCommunicationRepository repository;
    late ProgramRunner runner;
    late void Function() untilRunning;

    void controllerAnswers({required bool accepted}) => when(
      () => repository.sendCommand(any()),
    ).thenAnswer((_) async => accepted);

    List<MachineCommand> sentCommands() => verify(
      () => repository.sendCommand(captureAny()),
    ).captured.cast<MachineCommand>();

    /// Starts the program and brings the run to [RunRunning].
    Future<void> running() async {
      await runner.start(_file);
      untilRunning();
    }

    setUp(() {
      repository = _MockCommunicationRepository();
      controllerAnswers(accepted: true);
      when(() => repository.controllerStartCount).thenReturn(0);
      (:runner, :untilRunning) = create(repository);
      addTearDown(runner.dispose);
    });

    test('start yields a plan over the program as the file holds it', () async {
      final plan = (await runner.start(_file)).value;

      expect(plan.programLines, _programContent.split('\n'));
      expect(plan.totalMotionCommands, _motionCommandCount);
      expect(plan.commandToMotionIndex[_firstMotionLine], 0);
      expect(plan.commandToMotionIndex[_secondMotionLine], 1);
      expect(plan.program, same(_file));
    });

    test('a plan counts no more commands than the file has lines', () async {
      final plan = (await runner.start(_file)).value;

      expect(plan.totalCommands, inInclusiveRange(1, plan.programLines.length));
    });

    for (final MapEntry(key: name, value: request)
        in _controlRequests.entries) {
      test('$name reports that the controller accepted', () async {
        await runner.start(_file);
        clearInteractions(repository);

        expect(await request(runner), isTrue);
        expect(sentCommands(), hasLength(1));
      });

      test('$name reports that the controller refused', () async {
        await runner.start(_file);
        controllerAnswers(accepted: false);

        expect(await request(runner), isFalse);
      });
    }

    // The close is read once the events queued by dispose have run, not
    // awaited: a stream left open would hold the test to its timeout.
    test('a disposed runner reports no more changes of status', () async {
      var closed = false;
      runner.statusChanges.listen(null, onDone: () => closed = true);

      runner.dispose();
      await pumpEventQueue();

      expect(closed, isTrue);
    });

    test('reset is safe before any run', () {
      runner.reset();

      verifyNever(() => repository.sendCommand(any()));
      expect(runner.status, const RunNotRunning());
    });

    test('a run started after reset has the same plan', () async {
      final first = (await runner.start(_file)).value;
      runner.reset();
      final second = (await runner.start(_file)).value;

      expect(second.totalCommands, first.totalCommands);
      expect(second.programLines, first.programLines);
    });

    /// @spec §spec:execution-pacing — each runner owns its run's status,
    /// and a caller reads one status whoever paces the run.
    group('run status', () {
      const idle = ActivityIdle();
      const executing = ActivityExecuting(context: ExecutionContext.program);

      test('no run stands before a start', () {
        expect(runner.status, const RunNotRunning());
        expect(runner.plan, isNull);
      });

      test('a report of activity with no run changes nothing', () {
        runner.observeActivity(idle);

        expect(runner.status, const RunNotRunning());
      });

      test('a start leaves a run in progress with the plan it '
          'returned', () async {
        final plan = (await runner.start(_file)).value;

        expect(runner.status.inProgress, isTrue);
        expect(runner.plan, same(plan));
      });

      test('a started run comes to running', () async {
        await running();

        expect(runner.status, isA<RunRunning>());
      });

      test('every change of status is emitted as it is made', () async {
        final seen = <RunStatus>[];
        final subscription = runner.statusChanges.listen(seen.add);
        addTearDown(subscription.cancel);

        await running();
        await runner.pause();

        expect(seen.last, const RunPaused());
        expect(seen, contains(isA<RunRunning>()));
        expect(runner.status, const RunPaused());
      });

      test('an accepted pause holds the run and a resume releases '
          'it', () async {
        await running();

        await runner.pause();
        expect(runner.status, const RunPaused());

        await runner.resume();
        expect(runner.status, isA<RunRunning>());
      });

      test('a refused pause leaves the run running', () async {
        await running();
        controllerAnswers(accepted: false);

        await runner.pause();

        expect(runner.status, isA<RunRunning>());
      });

      test('a refused resume leaves the run paused', () async {
        await running();
        await runner.pause();
        controllerAnswers(accepted: false);

        await runner.resume();

        expect(runner.status, const RunPaused());
      });

      test('a refused tool change confirmation leaves the run '
          'waiting', () async {
        await running();
        runner.observeActivity(const ActivityToolChanging());
        controllerAnswers(accepted: false);

        await runner.confirmToolChange();

        expect(runner.status, const RunToolChange());
      });

      test('a tool change holds the run until it is confirmed', () async {
        await running();

        runner.observeActivity(const ActivityToolChanging());
        expect(runner.status, const RunToolChange());

        await runner.confirmToolChange();
        expect(runner.status, isA<RunRunning>());
      });

      test('an accepted stop leaves no run', () async {
        await running();

        await runner.stop();

        expect(runner.status, const RunNotRunning());
      });

      test('a refused stop leaves the run in progress', () async {
        await running();
        controllerAnswers(accepted: false);

        await runner.stop();

        expect(runner.status, isA<RunRunning>());
      });

      test('idle under a paused run ends it as stopped from '
          'outside', () async {
        await running();
        await runner.pause();

        runner.observeActivity(idle);

        expect(runner.status, const RunStopped());
      });

      test('idle under a tool change ends the run as stopped from '
          'outside', () async {
        await running();
        runner.observeActivity(const ActivityToolChanging());

        runner.observeActivity(idle);

        expect(runner.status, const RunStopped());
      });

      test('an outcome stands until the caller answers it', () async {
        await running();
        await runner.pause();
        runner.observeActivity(idle);

        runner.observeActivity(idle);
        expect(runner.status, const RunStopped());

        runner.runEnded();
        expect(runner.status, const RunNotRunning());
      });

      test('a run the caller ended is no run', () async {
        await running();

        runner.runEnded();

        expect(runner.status, const RunNotRunning());
      });

      test('a run that ended has no plan', () async {
        await running();
        expect(runner.plan, isNotNull);

        runner.runEnded();

        expect(runner.plan, isNull);
      });

      test('a run the caller ended still takes a stop', () async {
        await running();
        runner.runEnded();
        clearInteractions(repository);

        expect(await runner.stop(), isTrue);
        expect(sentCommands(), hasLength(1));
      });

      test('a reset run is no run', () async {
        await running();

        runner.reset();

        expect(runner.status, const RunNotRunning());
      });

      test('a start after an ended run is in progress again', () async {
        await running();
        runner.runEnded();

        await running();

        expect(runner.status, isA<RunRunning>());
      });

      test('activity while the program executes keeps the run '
          'running', () async {
        await running();

        runner.observeActivity(executing);

        expect(runner.status, isA<RunRunning>());
      });
    });

    /// @spec §spec:jogging — the runner says whether its run excludes a
    /// jog, and with no run in progress none does.
    group('whether the run excludes a jog', () {
      test('no run excludes none', () {
        expect(runner.excludesJog, isFalse);
      });

      test('a run that ended excludes none', () async {
        await running();
        final excluded = runner.excludesJog;

        runner.runEnded();

        expect(runner.excludesJog, isFalse);
        // The answer is one fact of the run for as long as it lasts.
        await running();
        expect(runner.excludesJog, excluded);
        await runner.pause();
        expect(runner.excludesJog, excluded);
      });

      test('an outcome not yet answered excludes none', () async {
        await running();

        runner.linkClosed();

        expect(runner.excludesJog, isFalse);
      });
    });

    /// @spec §spec:derived-state — no run is in progress on a closed link,
    /// whoever paced it.
    group('a closed link', () {
      test('leaves no run in progress', () async {
        await running();

        runner.linkClosed();

        expect(runner.status.inProgress, isFalse);
        expect(runner.plan, isNull);
      });

      test('leaves no paused run in progress', () async {
        await running();
        await runner.pause();

        runner.linkClosed();

        expect(runner.status.inProgress, isFalse);
      });

      test('with no run changes nothing', () {
        runner.linkClosed();

        expect(runner.status, const RunNotRunning());
      });

      test('sends nothing to the controller', () async {
        await running();
        clearInteractions(repository);

        runner.linkClosed();

        verifyNever(() => repository.sendCommand(any()));
      });

      test('answered by the caller leaves no run, and a run can start '
          'again', () async {
        await running();
        runner
          ..linkClosed()
          ..runEnded();
        expect(runner.status, const RunNotRunning());

        await running();

        expect(runner.status, isA<RunRunning>());
      });
    });

    /// @spec §spec:program-execution — a halt of the machine ends the run
    /// in progress, whoever paces it.
    group('a halt of the machine', () {
      const idle = ActivityIdle();
      const alarm = SafetyAlarm(code: 9);
      const eStop = SafetyEStop(recovery: EStopRecovery.reset);

      /// The halt [status] says ended the run, or null when it names none.
      MachineHalt? haltOf(RunStatus status) => switch (status) {
        RunFailed(:final halt) => halt,
        RunAborted(:final haltedBy) => haltedBy,
        _ => null,
      };

      for (final safety in [alarm, eStop, const SafetySleep()]) {
        test('${safety.runtimeType} with no run changes nothing', () {
          runner.observeMachine(safety: safety, activity: idle);

          expect(runner.status, const RunNotRunning());
        });
      }

      test('an alarm ends a running run as failed, with its code', () async {
        await running();

        runner.observeMachine(safety: alarm, activity: idle);

        expect(runner.status, const RunFailed(MachineHalt.alarm, alarmCode: 9));
      });

      test('an e-stop ends a running run and names itself', () async {
        await running();

        runner.observeMachine(safety: eStop, activity: idle);

        expect(runner.status.inProgress, isFalse);
        expect(haltOf(runner.status), MachineHalt.eStop);
      });

      test('an e-stop ends a paused run and names itself', () async {
        await running();
        await runner.pause();

        runner.observeMachine(safety: eStop, activity: idle);

        expect(haltOf(runner.status), MachineHalt.eStop);
      });

      test('the outcome of a halt stands while the halt does, until the '
          'caller answers it', () async {
        await running();
        runner.observeMachine(safety: alarm, activity: idle);
        final outcome = runner.status;

        runner.observeMachine(safety: alarm, activity: idle);
        expect(runner.status, outcome);

        runner.runEnded();
        runner.observeMachine(safety: alarm, activity: idle);
        expect(runner.status, const RunNotRunning());
      });

      test('a run halted leaves no plan', () async {
        await running();

        runner.observeMachine(safety: eStop, activity: idle);

        expect(runner.plan, isNull);
      });

      test('a run can start again once the halt has been answered', () async {
        await running();
        runner
          ..observeMachine(safety: eStop, activity: idle)
          ..runEnded();

        await running();

        expect(runner.status, isA<RunRunning>());
      });
    });
  });
}

void main() {
  setUpAll(() => registerFallbackValue(const StatusRequestCommand()));

  programRunnerContract('sender-paced', (repository) {
    final streamingService = _MockCommandStreamingService();
    when(() => streamingService.isFlowHeld).thenReturn(false);
    when(
      () => streamingService.streamProgram(
        any(),
        lineIndices: any(named: 'lineIndices'),
      ),
    ).thenAnswer((_) => const Stream<StreamingProgress>.empty());
    final factory = _MockCommandStreamingServiceFactory();
    when(
      () => factory.create(
        bufferStatusStream: any(named: 'bufferStatusStream'),
        plannerBlockCapacity: any(named: 'plannerBlockCapacity'),
      ),
    ).thenReturn(streamingService);
    final runner = SenderPacedProgramRunner(
      communicationRepository: repository,
      streamingServiceFactory: factory,
      bufferStatus: const Stream.empty(),
      readLinkGeneration: () => null,
      linkMotion: FakeLinkMotionRecord(),
      controllerRestarts: const Stream.empty(),
      transportStaleChanges: const Stream.empty(),
      readTransportStale: () => false,
      schedule: (delay, callback) => () {},
    );
    // The sender feeds the first line as the start returns.
    return (runner: runner, untilRunning: () {});
  });

  programRunnerContract('controller-paced', (repository) {
    final uploadClient = _MockProgramUploadClient();
    when(() => uploadClient.upload(any(), any())).thenAnswer(
      (invocation) async => UploadedProgram(
        controllerPath: '/programs/${invocation.positionalArguments.first}',
        sha256: '',
        size: _programContent.length,
      ),
    );
    final link = FakeConnectionStateProvider.opened();
    final loadedProgram = StreamController<LoadedProgramUpdate>.broadcast(
      sync: true,
    );
    addTearDown(loadedProgram.close);
    final runner = ControllerPacedProgramRunner(
      communicationRepository: repository,
      uploadClient: uploadClient,
      readLinkGeneration: () => link.openLinkGeneration,
      loadedProgram: loadedProgram.stream,
      interpreterReadLine: const Stream.empty(),
      executingLine: const Stream.empty(),
      controllerErrors: const Stream.empty(),
      readSelectedProgram: () => null,
      // No start in the contract waits its window out.
      schedule: (delay, callback) => () {},
    );
    return (
      runner: runner,
      // The controller reports the program open and executing.
      untilRunning: () {
        const executing = ActivityExecuting(context: ExecutionContext.program);
        loadedProgram.add(
          LoadedProgramUpdate(
            path: '/programs/${_file.filename}',
            activity: executing,
          ),
        );
        runner.observeActivity(executing);
      },
    );
  });
}
