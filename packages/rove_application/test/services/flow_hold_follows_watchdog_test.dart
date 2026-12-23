import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/src/services/status_report_watchdog.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_domain/testing.dart';
import 'package:test/test.dart';

class _MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

/// A feed that counts the holds and releases applied to it.
class _CountingFeed implements CommandStreamingService {
  int holdCalls = 0;
  int releaseCalls = 0;

  @override
  Stream<StreamingProgress> streamProgram(
    List<String> commands, {
    required List<int> lineIndices,
  })
  // The feed has lines left for the length of the test.
  => Stream.multi((_) {});

  @override
  void flowHold() => holdCalls++;

  @override
  void flowRelease() => releaseCalls++;

  @override
  bool get isFlowHeld => holdCalls > releaseCalls;

  @override
  void pause() {}

  @override
  void resume() {}

  @override
  void stop() {}
}

class _CountingFeedFactory implements CommandStreamingServiceFactory {
  final feed = _CountingFeed();

  @override
  CommandStreamingService create({
    Stream<({int plannerBlocksAvailable, int rxBytesAvailable})>?
    bufferStatusStream,
    int? plannerBlockCapacity,
  }) => feed;
}

const _threshold = Duration(milliseconds: 250);

/// One link, open for the whole test.
int? _openLink() => 1;

/// The sender-paced runner holds its feed by the staleness the watchdog
/// has published, and applies the hold when it changes
/// (§spec:streaming-flow-hold, §spec:derived-state). The runner and the
/// watchdog are the real components, wired as the composition root wires
/// them.
void main() {
  late _CountingFeed feed;
  late SystemPhase phase;

  setUpAll(() => registerFallbackValue(const FeedHoldCommand()));

  /// Runs [body] under fake time with a sender-paced run in progress.
  void withRun(
    void Function(
      FakeAsync async,
      SenderPacedProgramRunner runner,
      StatusReportWatchdog watchdog,
    )
    body, {
    SystemPhase startPhase = SystemPhase.operational,
  }) {
    fakeAsync((async) {
      phase = startPhase;
      final feeds = _CountingFeedFactory();
      feed = feeds.feed;

      final communication = _MockCommunicationRepository();
      when(() => communication.controllerStartCount).thenReturn(0);
      when(
        () => communication.sendCommand(any()),
      ).thenAnswer((_) async => true);

      final watchdog = StatusReportWatchdog(
        readLinkGeneration: _openLink,
        clock: () => async.getClock(DateTime(2026)).now(),
      )..bindPhase(() => phase);
      expect(watchdog.stalenessThreshold, _threshold);
      watchdog.start();

      final runner = SenderPacedProgramRunner(
        communicationRepository: communication,
        streamingServiceFactory: feeds,
        bufferStatus: const Stream.empty(),
        readLinkGeneration: _openLink,
        linkMotion: FakeLinkMotionRecord(),
        controllerRestarts: const Stream.empty(),
        transportStaleChanges: watchdog.staleSignalledChanges,
        readTransportStale: () => watchdog.staleSignalled,
        schedule: (delay, callback) => Timer(delay, callback).cancel,
      );
      unawaited(runner.start(GCodeFile(filename: 'job.nc', content: 'G1 X1')));
      async.flushMicrotasks();
      expect(runner.status, const RunRunning());

      body(async, runner, watchdog);

      runner.dispose();
      watchdog.dispose();
      async.flushMicrotasks();
    });
  }

  /// Keeps reports arriving so the transport stays fresh for [duration].
  void stayFresh(
    FakeAsync async,
    StatusReportWatchdog watchdog,
    Duration duration,
  ) {
    const step = Duration(milliseconds: 100);
    for (var elapsed = Duration.zero; elapsed < duration; elapsed += step) {
      watchdog.reportReceived();
      async.elapse(step);
    }
  }

  test('a fresh transport applies no hold and no release', () {
    withRun((async, runner, watchdog) {
      stayFresh(async, watchdog, _threshold * 2);

      expect(feed.holdCalls, 0);
      expect(feed.releaseCalls, 0);
    });
  });

  test('a stale transport applies one hold, and recovery one release', () {
    withRun((async, runner, watchdog) {
      async.elapse(_threshold * 3);
      expect(feed.holdCalls, 1);
      expect(feed.releaseCalls, 0);

      watchdog.reportReceived();
      async.flushMicrotasks();

      expect(feed.holdCalls, 1);
      expect(feed.releaseCalls, 1);
    });
  });

  test('the hold waits for the staleness the watchdog has published', () {
    // A silent link that turns operational reads stale at once, and the
    // watchdog says so at its next wake-up. The hold follows what was
    // said, so the feed is not held before the stale task appears.
    withRun(startPhase: SystemPhase.initializing, (async, runner, watchdog) {
      final signals = <WatchdogSignal>[];
      watchdog.signals.listen(signals.add);
      async.elapse(_threshold + const Duration(milliseconds: 50));
      phase = SystemPhase.operational;
      expect(watchdog.isStale, isTrue);

      // A change of the run's status asks the question again.
      unawaited(runner.pause());
      async.flushMicrotasks();
      expect(signals, isEmpty);
      expect(feed.holdCalls, 0);

      async.elapse(_threshold);
      expect(signals.single, isA<WatchdogStale>());
      expect(feed.holdCalls, 1);
    });
  });

  test('a watchdog that stops while stale releases the hold', () {
    withRun((async, runner, watchdog) {
      async.elapse(_threshold);
      expect(feed.holdCalls, 1);

      watchdog.stop();
      async.flushMicrotasks();

      expect(feed.releaseCalls, 1);
    });
  });
}
