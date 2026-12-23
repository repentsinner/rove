import 'dart:async';

import 'package:logging/logging.dart';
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

/// @spec §spec:execution-pacing — a sender-paced run's status is the
/// sender's own account, because the sender is the executor.
/// @spec §spec:program-execution — the run completes when the feed has
/// finished and the machine comes to rest.
/// @spec §spec:derived-state — completion is judged when the feed
/// finishes and when the link confirms rest.
void main() {
  const idle = ActivityIdle();
  const executing = ActivityExecuting(context: ExecutionContext.program);
  const alarm = SafetyAlarm(code: 9);
  const eStop = SafetyEStop(recovery: EStopRecovery.reset);
  const off = SafetySleep();

  final file = GCodeFile(filename: 'part.nc', content: 'G0 X1\nG1 X2');

  late _MockCommunicationRepository repository;
  late _MockCommandStreamingService feed;
  late StreamController<StreamingProgress> progress;
  late int controllerStartCount;
  late FakeLinkMotionRecord link;

  /// The waits the runner opened and has not closed.
  late List<void Function()> waits;

  /// The controller's start-up banners, as the runner is told of them.
  late StreamController<void> banners;

  /// Whether the transport is stale, and the announcements of its changes.
  late bool transportStale;
  late StreamController<bool> staleChanges;

  /// The transport goes stale, or its reports resume, and says so.
  void transportGoes({required bool stale}) {
    transportStale = stale;
    staleChanges.add(stale);
  }

  late SenderPacedProgramRunner runner;

  /// Starts [file] and listens to its progress, as the caller above the
  /// seam does for the length of the run.
  Future<void> running() async {
    final plan = (await runner.start(file)).value;
    final subscription = plan.progress.listen((_) {});
    addTearDown(subscription.cancel);
  }

  /// The feed sends its last line.
  Future<void> feedFinishes() async {
    await progress.close();
    await pumpEventQueue();
  }

  setUpAll(() => registerFallbackValue(const StatusRequestCommand()));

  setUp(() {
    repository = _MockCommunicationRepository();
    controllerStartCount = 0;
    link = FakeLinkMotionRecord();
    waits = [];
    banners = StreamController<void>.broadcast(sync: true);
    addTearDown(banners.close);
    transportStale = false;
    staleChanges = StreamController<bool>.broadcast(sync: true);
    addTearDown(staleChanges.close);
    when(() => repository.sendCommand(any())).thenAnswer((_) async => true);
    when(
      () => repository.controllerStartCount,
    ).thenAnswer((_) => controllerStartCount);
    progress = StreamController<StreamingProgress>();
    final factory = _MockCommandStreamingServiceFactory();
    // Each run is fed by a service of its own.
    when(
      () => factory.create(
        bufferStatusStream: any(named: 'bufferStatusStream'),
        plannerBlockCapacity: any(named: 'plannerBlockCapacity'),
      ),
    ).thenAnswer((_) {
      final created = _MockCommandStreamingService();
      // The feed owns whether it is held, as the real one does.
      var held = false;
      when(() => created.isFlowHeld).thenAnswer((_) => held);
      when(created.flowHold).thenAnswer((_) => held = true);
      when(created.flowRelease).thenAnswer((_) => held = false);
      when(
        () => created.streamProgram(
          any(),
          lineIndices: any(named: 'lineIndices'),
        ),
      ).thenAnswer((_) => progress.stream);
      return feed = created;
    });
    runner = SenderPacedProgramRunner(
      communicationRepository: repository,
      streamingServiceFactory: factory,
      bufferStatus: const Stream.empty(),
      readLinkGeneration: () => null,
      linkMotion: link,
      controllerRestarts: banners.stream,
      transportStaleChanges: staleChanges.stream,
      readTransportStale: () => transportStale,
      schedule: (delay, callback) {
        waits.add(callback);
        return () => waits.remove(callback);
      },
    );
    addTearDown(runner.dispose);
  });

  test('a start is running as it returns', () async {
    await running();

    expect(runner.status, const RunRunning());
  });

  test('a start the file refuses leaves no run', () async {
    final result = await runner.start(
      GCodeFile(filename: 'empty.nc', content: '(nothing)\n'),
    );

    expect(result.isFailure, isTrue);
    expect(runner.status, const RunNotRunning());
  });

  test('idle while the feed still has lines changes nothing', () async {
    await running();

    runner.observeActivity(idle);

    expect(runner.status, const RunRunning());
  });

  test('a finished feed leaves the run finishing on the machine', () async {
    await running();

    await feedFinishes();

    expect(runner.status, const RunRunning(finishing: true));
  });

  test('a finished feed and a machine still moving is not complete', () async {
    await running();
    await feedFinishes();

    runner.observeActivity(executing);

    expect(runner.status, const RunRunning(finishing: true));
  });

  // One idle report does not show the motion done: the controller can
  // write it with motion planned and not begun.
  test('a finished feed and an idle report the link has not confirmed as '
      'rest is not complete', () async {
    await running();
    await feedFinishes();

    runner.observeActivity(idle);

    expect(runner.status, const RunRunning(finishing: true));
  });

  // The controller answers a program's last line when it has executed
  // it, if the line is one it executes in step, as M2 is. The machine is
  // at rest by then, and stays there, so no change of activity follows.
  test('a feed that finishes on a machine the link has confirmed at rest '
      'completes the run, with no report of activity', () async {
    await running();
    link.restConfirmed = true;

    await feedFinishes();

    expect(runner.status, const RunCompleted());
  });

  test('a feed that finishes at rest reports the run finishing, then '
      'complete', () async {
    await running();
    link.restConfirmed = true;
    final statuses = <RunStatus>[];
    final subscription = runner.statusChanges.listen(statuses.add);
    addTearDown(subscription.cancel);

    await feedFinishes();

    expect(statuses, const [RunRunning(finishing: true), RunCompleted()]);
  });

  test('rest the link confirms after the feed finished completes the run, '
      'with no report of activity', () async {
    await running();
    await feedFinishes();

    link.restConfirmed = true;

    expect(runner.status, const RunCompleted());
  });

  // The controller answers a motion line when it has planned it, so a
  // short program is answered whole before the machine moves. The rest
  // last reported to the runner is then the rest from before the run.
  test('a feed that finishes with idle last reported, and no rest '
      'confirmed by the link, does not complete the run', () async {
    await running();
    runner.observeActivity(idle);

    await feedFinishes();

    expect(runner.status, const RunRunning(finishing: true));
  });

  // A controller that reports a dwell, or the gap between two lines, as
  // rest reads as it does after the last line. The feed is what tells
  // them apart.
  test('rest the link confirms while the feed still has lines does not '
      'complete the run', () async {
    await running();
    progress.add(
      StreamingProgress(
        commandsSent: 2,
        commandsAcknowledged: 1,
        errors: const [],
        bytesInFlight: 6,
        isComplete: false,
      ),
    );
    await pumpEventQueue();

    link.restConfirmed = true;

    expect(runner.status, const RunRunning());
  });

  test('rest confirmed after the feed finished on a controller that '
      'restarted ends the run as stopped', () async {
    await running();
    await feedFinishes();
    controllerStartCount = 1;

    link.restConfirmed = true;

    expect(runner.status, const RunStopped());
  });

  test('rest confirmed after the caller ended the run leaves no '
      'run', () async {
    await running();
    await feedFinishes();
    runner.runEnded();

    link.restConfirmed = true;

    expect(runner.status, const RunNotRunning());
  });

  test('the next run is not judged by the feed the last one '
      'finished', () async {
    await running();
    await feedFinishes();
    link.restConfirmed = true;
    link.restConfirmed = false;
    progress = StreamController<StreamingProgress>();
    await running();

    link.restConfirmed = true;

    expect(runner.status, const RunRunning());
  });

  test('a disposed runner stops following the link record', () async {
    expect(link.restConfirmationsFollowed, isTrue);

    runner.dispose();

    expect(link.restConfirmationsFollowed, isFalse);
  });

  // Idle under a held run reads as a reset from outside, so the run is
  // judged as at rest only on both facts.
  test('a feed that finishes on a paused run the link has not confirmed '
      'at rest leaves it paused', () async {
    await running();
    await runner.pause();

    await feedFinishes();

    expect(runner.status, const RunPaused());
  });

  test('rest the link confirms under a paused run whose feed still has '
      'lines leaves it paused', () async {
    await running();
    await runner.pause();

    link.restConfirmed = true;

    expect(runner.status, const RunPaused());
  });

  test('a run resumed after its feed finished is still finishing', () async {
    await running();
    await feedFinishes();
    await runner.pause();

    await runner.resume();

    expect(runner.status, const RunRunning(finishing: true));
  });

  test("an earlier run's feed finishing does not finish the next "
      'run', () async {
    await running();
    final first = progress;
    await runner.stop();
    progress = StreamController<StreamingProgress>();
    await running();

    await first.close();
    await pumpEventQueue();

    expect(runner.status, const RunRunning());
  });

  test('a tool change stops the feed', () async {
    await running();

    runner.observeActivity(const ActivityToolChanging());

    expect(runner.status, const RunToolChange());
    verify(() => feed.pause()).called(1);
  });

  test('a confirmed tool change resumes the feed', () async {
    await running();
    runner.observeActivity(const ActivityToolChanging());

    await runner.confirmToolChange();

    expect(runner.status, const RunRunning());
    verify(() => feed.resume()).called(1);
  });

  test('a report from a controller that restarted ends the run as '
      'stopped', () async {
    await running();
    controllerStartCount = 1;

    runner.observeActivity(executing);

    expect(runner.status, const RunStopped());
  });

  test('a restart before the start is no restart of the run', () async {
    controllerStartCount = 3;
    await running();

    runner.observeActivity(executing);

    expect(runner.status, const RunRunning());
  });

  test('a run the caller ended keeps its feed for a stop', () async {
    await running();
    runner.runEnded();

    await runner.stop();

    verify(() => feed.stop()).called(1);
  });

  // The close is read once the events queued by dispose have run, not
  // awaited: a stream left open would hold the test to its timeout.
  test('a disposed runner closes its status stream', () async {
    var closed = false;
    runner.statusChanges.listen(null, onDone: () => closed = true);

    runner.dispose();
    await pumpEventQueue();

    expect(closed, isTrue);
  });

  /// @spec §spec:jogging — a jog line sent under a sender-paced run would
  /// queue among the run's lines, so the run excludes one until it ends.
  group('whether the run excludes a jog', () {
    test('a run excludes one from its start, in every phase', () async {
      await running();
      expect(runner.excludesJog, isTrue);

      await runner.pause();
      expect(runner.excludesJog, isTrue);

      await runner.resume();
      runner.observeActivity(const ActivityToolChanging());
      expect(runner.excludesJog, isTrue);
    });

    test('a run that ended excludes none', () async {
      await running();

      runner.observeMachine(safety: eStop, activity: idle);

      expect(runner.excludesJog, isFalse);
    });
  });

  /// @spec §spec:derived-state — a sender-paced run ends as interrupted
  /// when its link closes, because the sender that owned it has no
  /// controller to feed.
  group('a closed link', () {
    test('ends a running run as interrupted', () async {
      await running();

      runner.linkClosed();

      expect(runner.status, const RunInterrupted());
      expect(runner.status.inProgress, isFalse);
      expect(runner.plan, isNull);
    });

    test('stops the feed', () async {
      await running();

      runner.linkClosed();

      verify(() => feed.stop()).called(1);
    });

    test('ends a paused run as interrupted', () async {
      await running();
      await runner.pause();

      runner.linkClosed();

      expect(runner.status, const RunInterrupted());
    });

    test('ends a run at a tool change as interrupted', () async {
      await running();
      runner.observeActivity(const ActivityToolChanging());

      runner.linkClosed();

      expect(runner.status, const RunInterrupted());
    });

    test('ends a run whose feed has finished as interrupted', () async {
      await running();
      await feedFinishes();

      runner.linkClosed();

      expect(runner.status, const RunInterrupted());
    });

    // A closed link reports more than once, and the outcome stands until
    // the caller answers it.
    test('reported again leaves the run interrupted', () async {
      await running();
      final seen = <RunStatus>[];
      runner.statusChanges.listen(seen.add);

      runner
        ..linkClosed()
        ..linkClosed();

      expect(runner.status, const RunInterrupted());
      expect(seen, [const RunInterrupted()]);
    });

    test('with no run changes nothing', () {
      final seen = <RunStatus>[];
      runner.statusChanges.listen(seen.add);

      runner.linkClosed();

      expect(runner.status, const RunNotRunning());
      expect(seen, isEmpty);
    });

    // An outcome of an earlier run was read from a controller the app no
    // longer hears, so it clears with the link.
    test('clears the outcome of a run that had ended', () async {
      await running();
      await runner.pause();
      runner.observeActivity(idle);
      expect(runner.status, const RunStopped());

      runner.linkClosed();

      expect(runner.status, const RunNotRunning());
    });

    test('after the caller ended the run changes nothing', () async {
      await running();
      runner.runEnded();

      runner.linkClosed();

      expect(runner.status, const RunNotRunning());
    });

    test('lets go of the feed, so a stop afterwards stops none', () async {
      await running();
      runner.runEnded();
      runner.linkClosed();
      clearInteractions(feed);

      await runner.stop();

      verifyNever(() => feed.stop());
    });

    test('an interrupted run answered by the caller is no run', () async {
      await running();
      runner.linkClosed();

      runner.runEnded();

      expect(runner.status, const RunNotRunning());
    });
  });

  /// @spec §spec:streaming-flow-hold — on a stale transport the sender
  /// withholds lines, and the controller goes on executing what it holds.
  /// @spec §spec:derived-state — the hold is derived from the run and the
  /// staleness, and applied when the derived value changes.
  group('the flow hold', () {
    test('a fresh transport applies no hold and no release', () async {
      await running();
      transportGoes(stale: false);
      await runner.pause();
      await runner.resume();

      verifyNever(() => feed.flowHold());
      verifyNever(() => feed.flowRelease());
    });

    test('a stale transport holds the feed of a running run', () async {
      await running();

      transportGoes(stale: true);

      verify(() => feed.flowHold()).called(1);
      verifyNever(() => feed.flowRelease());
    });

    test('reports resuming release the feed', () async {
      await running();
      transportGoes(stale: true);

      transportGoes(stale: false);

      verify(() => feed.flowHold()).called(1);
      verify(() => feed.flowRelease()).called(1);
    });

    test('a hold that has not changed is not applied again', () async {
      await running();
      transportGoes(stale: true);

      transportGoes(stale: true);
      await runner.pause();
      await runner.resume();
      runner.observeActivity(const ActivityToolChanging());
      await runner.confirmToolChange();

      verify(() => feed.flowHold()).called(1);
      verifyNever(() => feed.flowRelease());
    });

    test('a run that goes stale while paused is held, and stays held when '
        'it resumes', () async {
      await running();
      await runner.pause();

      transportGoes(stale: true);
      await runner.resume();

      verify(() => feed.flowHold()).called(1);
      verifyNever(() => feed.flowRelease());
    });

    test('a run that goes stale at a tool change is held', () async {
      await running();
      runner.observeActivity(const ActivityToolChanging());

      transportGoes(stale: true);

      verify(() => feed.flowHold()).called(1);
    });

    test('the hold follows the staleness announced, not the staleness '
        'read', () async {
      await running();

      // Stale, and not yet said so: nothing prompts the question.
      transportStale = true;
      verifyNever(() => feed.flowHold());

      staleChanges.add(true);
      verify(() => feed.flowHold()).called(1);
    });

    test('a run started on a stale transport is held from its '
        'start', () async {
      transportGoes(stale: true);

      await running();

      verify(() => feed.flowHold()).called(1);
    });

    test('staleness with no run holds nothing', () {
      transportGoes(stale: true);
      transportGoes(stale: false);

      expect(runner.status, const RunNotRunning());
    });

    test('a run the caller ended while held leaves its feed released, and '
        'the next run on the stale transport is held again', () async {
      await running();
      transportGoes(stale: true);
      final first = feed;

      runner.runEnded();
      verify(() => first.flowRelease()).called(1);

      progress = StreamController<StreamingProgress>();
      await running();

      expect(feed, isNot(same(first)));
      verify(() => feed.flowHold()).called(1);
    });

    test('a run a halt ended while held has no feed left to '
        'release', () async {
      await running();
      transportGoes(stale: true);

      runner.observeMachine(safety: eStop, activity: idle);
      transportGoes(stale: false);

      verify(() => feed.stop()).called(1);
      verifyNever(() => feed.flowRelease());
    });

    test('reports resuming after the run ended release nothing '
        'more', () async {
      await running();
      transportGoes(stale: true);
      runner.runEnded();
      clearInteractions(feed);

      transportGoes(stale: false);

      verifyNever(() => feed.flowRelease());
      verifyNever(() => feed.flowHold());
    });

    // An operator reading the log follows a held feed by these lines.
    test('each change of the hold is logged, and nothing else is', () async {
      final previous = Logger.root.level;
      Logger.root.level = Level.ALL;
      addTearDown(() => Logger.root.level = previous);
      final logged = <String>[];
      final records = Logger.root.onRecord.listen(
        (record) => logged.add('${record.level.name} ${record.message}'),
      );
      addTearDown(records.cancel);
      await running();

      transportGoes(stale: true);
      transportGoes(stale: true);
      await runner.pause();
      transportGoes(stale: false);

      expect(logged, [
        'INFO Transport stale during a sender-paced run — flow held',
        'INFO Flow hold released',
      ]);
    });

    // The feed owns the hold, so the runner asks it and keeps no copy: a
    // hold the feed lost is applied again, and one it took is released.
    test('follows the hold the feed reports, not one remembered', () async {
      await running();
      transportGoes(stale: true);
      verify(() => feed.flowHold()).called(1);

      // The feed let the hold go by itself.
      feed.flowRelease();
      clearInteractions(feed);
      await runner.pause();

      verify(() => feed.flowHold()).called(1);
    });

    test('is not followed once the runner is disposed', () {
      expect(staleChanges.hasListener, isTrue);

      runner.dispose();

      expect(staleChanges.hasListener, isFalse);
    });
  });

  /// @spec §spec:program-execution — "External State Reconciliation": a
  /// controller that restarted discarded what the sender fed it, so its
  /// banner ends the run as stopped, whatever is reported next.
  group('the banner of a controller', () {
    /// The controller restarts and prints its banner. The seam counts the
    /// start before the banner reaches its listeners.
    void controllerRestarts() {
      controllerStartCount++;
      banners.add(null);
    }

    test('that restarted under a running run ends it as stopped', () async {
      await running();

      controllerRestarts();

      expect(runner.status, const RunStopped());
      expect(runner.plan, isNull);
    });

    test('that restarted stops the feed', () async {
      await running();

      controllerRestarts();

      verify(() => feed.stop()).called(1);
    });

    test('that restarted under a paused run ends it as stopped', () async {
      await running();
      await runner.pause();

      controllerRestarts();

      expect(runner.status, const RunStopped());
    });

    test('that restarted under a tool change ends the run as '
        'stopped', () async {
      await running();
      runner.observeActivity(const ActivityToolChanging());

      controllerRestarts();

      expect(runner.status, const RunStopped());
    });

    test('that restarted under a run whose feed finished ends it as stopped, '
        'and the rest that follows does not complete it', () async {
      await running();
      await feedFinishes();

      controllerRestarts();
      link.restConfirmed = true;

      expect(runner.status, const RunStopped());
    });

    // The banner event travels apart from the count: one still on its way
    // when the run starts is of a start the run already counted.
    test('that started before the run ends nothing', () async {
      controllerStartCount = 2;
      await running();

      banners.add(null);

      expect(runner.status, const RunRunning());
      verifyNever(() => feed.stop());
    });

    test('with no run changes nothing', () {
      final seen = <RunStatus>[];
      runner.statusChanges.listen(seen.add);

      controllerRestarts();

      expect(runner.status, const RunNotRunning());
      expect(seen, isEmpty);
    });

    test('that restarted after the caller ended the run changes '
        'nothing', () async {
      await running();
      runner.runEnded();

      controllerRestarts();

      expect(runner.status, const RunNotRunning());
    });

    test('is not followed once the runner is disposed', () {
      expect(banners.hasListener, isTrue);

      runner.dispose();

      expect(banners.hasListener, isFalse);
    });
  });

  test('a report from a controller that restarted stops the feed', () async {
    await running();
    controllerStartCount = 1;

    runner.observeActivity(executing);

    expect(runner.status, const RunStopped());
    verify(() => feed.stop()).called(1);
  });

  /// @spec §spec:program-execution — a halt of the machine ends the run,
  /// and the sender feeds nothing more.
  group('a halt of the machine', () {
    test('an alarm ends a running run as failed, with its code', () async {
      await running();

      runner.observeMachine(safety: alarm, activity: idle);

      expect(runner.status, const RunFailed(MachineHalt.alarm, alarmCode: 9));
      expect(runner.plan, isNull);
    });

    test('an e-stop ends a running run as failed', () async {
      await running();

      runner.observeMachine(safety: eStop, activity: idle);

      expect(runner.status, const RunFailed(MachineHalt.eStop));
    });

    test('a halt stops the feed', () async {
      await running();

      runner.observeMachine(safety: alarm, activity: idle);

      verify(() => feed.stop()).called(1);
    });

    // The stopped feed closes its progress, which is not the feed
    // finishing: the next run starts with its own feed still to go.
    test('the feed a halt stopped does not finish the next run', () async {
      await running();
      final stopped = progress;
      runner
        ..observeMachine(safety: alarm, activity: idle)
        ..runEnded();
      progress = StreamController<StreamingProgress>();
      await running();
      link.restConfirmed = true;

      await stopped.close();
      await pumpEventQueue();

      expect(runner.status, const RunRunning());
    });

    test('a halted run takes a stop with no feed left to stop', () async {
      await running();
      runner
        ..observeMachine(safety: eStop, activity: idle)
        ..runEnded();
      clearInteractions(feed);

      expect(await runner.stop(), isTrue);

      verifyNever(() => feed.stop());
    });

    test('an alarm ends a paused run as failed', () async {
      await running();
      await runner.pause();

      runner.observeMachine(safety: alarm, activity: idle);

      expect(runner.status, const RunFailed(MachineHalt.alarm, alarmCode: 9));
    });

    test('an alarm ends a run at a tool change as failed', () async {
      await running();
      runner.observeActivity(const ActivityToolChanging());

      runner.observeMachine(safety: alarm, activity: idle);

      expect(runner.status, const RunFailed(MachineHalt.alarm, alarmCode: 9));
    });

    test('an e-stop ends a run whose feed has finished as failed', () async {
      await running();
      await feedFinishes();

      runner.observeMachine(safety: eStop, activity: idle);

      expect(runner.status, const RunFailed(MachineHalt.eStop));
    });

    test('the tool change of a halted machine is not entered', () async {
      await running();

      runner.observeMachine(
        safety: alarm,
        activity: const ActivityToolChanging(),
      );

      expect(runner.status, isA<RunFailed>());
      verifyNever(() => feed.pause());
    });

    test('an alarm on a controller that restarted ends the run as '
        'stopped', () async {
      await running();
      controllerStartCount = 1;

      runner.observeMachine(safety: alarm, activity: idle);

      expect(runner.status, const RunStopped());
      verify(() => feed.stop()).called(1);
    });

    test('an e-stop on a controller that restarted ends the run as '
        'stopped', () async {
      await running();
      controllerStartCount = 1;

      runner.observeMachine(safety: eStop, activity: idle);

      expect(runner.status, const RunStopped());
    });

    test('an alarm on a controller that restarted before the start fails '
        'the run', () async {
      controllerStartCount = 3;
      await running();

      runner.observeMachine(safety: alarm, activity: idle);

      expect(runner.status, const RunFailed(MachineHalt.alarm, alarmCode: 9));
    });

    test('a halt with no run changes nothing', () {
      final seen = <RunStatus>[];
      runner.statusChanges.listen(seen.add);

      runner
        ..observeMachine(safety: alarm, activity: idle)
        ..observeMachine(safety: eStop, activity: idle)
        ..observeMachine(safety: off, activity: idle);

      expect(runner.status, const RunNotRunning());
      expect(seen, isEmpty);
      expect(waits, isEmpty);
    });

    test('a halt after the caller ended the run changes nothing', () async {
      await running();
      runner.runEnded();

      runner.observeMachine(safety: alarm, activity: idle);

      expect(runner.status, const RunNotRunning());
      verifyNever(() => feed.stop());
    });

    group('the machine turning off', () {
      test('leaves the run in progress while an e-stop may follow', () async {
        await running();

        runner.observeMachine(safety: off, activity: idle);

        expect(runner.status, const RunRunning());
        expect(waits, hasLength(1));
      });

      // The idle a machine off reports is not the run's to judge.
      test('does not end a paused run as stopped from outside', () async {
        await running();
        await runner.pause();

        runner.observeMachine(safety: off, activity: idle);

        expect(runner.status, const RunPaused());
      });

      test('ends the run as failed once the wait is over', () async {
        await running();
        runner.observeMachine(safety: off, activity: idle);

        waits.single();

        expect(runner.status, const RunFailed(MachineHalt.machineOff));
        verify(() => feed.stop()).called(1);
      });

      test('ends the run on the e-stop that follows it', () async {
        await running();
        runner.observeMachine(safety: off, activity: idle);

        runner.observeMachine(safety: eStop, activity: idle);

        expect(runner.status, const RunFailed(MachineHalt.eStop));
        expect(waits, isEmpty);
      });

      test('ends nothing when the machine comes back on in time', () async {
        await running();
        runner.observeMachine(safety: off, activity: idle);

        runner.observeActivity(executing);

        expect(waits, isEmpty);
        expect(runner.status, const RunRunning());
      });

      test('a disposed runner closes the wait', () async {
        await running();
        runner.observeMachine(safety: off, activity: idle);

        runner.dispose();

        expect(waits, isEmpty);
      });

      // The wait belongs to the run it was opened under.
      test('its wait does not outlast a closed link', () async {
        await running();
        runner.observeMachine(safety: off, activity: idle);

        runner.linkClosed();

        expect(waits, isEmpty);
        expect(runner.status, const RunInterrupted());
      });

      test('its wait does not outlast a run the caller ended, nor reach the '
          'next run', () async {
        await running();
        runner.observeMachine(safety: off, activity: idle);
        final opened = waits.single;

        runner.runEnded();
        expect(waits, isEmpty);

        progress = StreamController<StreamingProgress>();
        await running();
        // The wait is closed, so its callback is not due. Were it to fire,
        // the watch has let it go.
        expect(waits, isNot(contains(opened)));
        expect(runner.status, const RunRunning());
      });

      test('its wait does not outlast a reset or an accepted stop', () async {
        await running();
        runner.observeMachine(safety: off, activity: idle);
        runner.reset();
        expect(waits, isEmpty);

        progress = StreamController<StreamingProgress>();
        await running();
        runner.observeMachine(safety: off, activity: idle);
        await runner.stop();
        expect(waits, isEmpty);
      });
    });
  });
}
