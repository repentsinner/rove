import 'package:cnc_machine_domain/cnc_machine_domain.dart' show SystemPhase;
import 'package:fake_async/fake_async.dart';
import 'package:rove_application/src/services/status_report_watchdog.dart';
import 'package:test/test.dart';

/// One link, open for the whole test.
int? _openLink() => 1;

void main() {
  group('StatusReportWatchdog', () {
    test('is not stale initially after start', () {
      fakeAsync((async) {
        final watchdog = StatusReportWatchdog(
          readLinkGeneration: _openLink,
          clock: () => async.getClock(DateTime(2025)).now(),
        )..bindPhase(() => SystemPhase.operational);
        watchdog.start();
        expect(watchdog.isStale, isFalse);
        watchdog.dispose();
      });
    });

    test('emits WatchdogStale after staleness threshold', () {
      fakeAsync((async) {
        final watchdog = StatusReportWatchdog(
          readLinkGeneration: _openLink,
          clock: () => async.getClock(DateTime(2025)).now(),
        )..bindPhase(() => SystemPhase.operational);
        final signals = <WatchdogSignal>[];
        watchdog.signals.listen(signals.add);
        watchdog.start();

        async.elapse(const Duration(milliseconds: 250));

        expect(signals, hasLength(1));
        expect(signals.first, isA<WatchdogStale>());
        expect(watchdog.isStale, isTrue);
        watchdog.dispose();
      });
    });

    test('does not emit stale if report received within threshold', () {
      fakeAsync((async) {
        final watchdog = StatusReportWatchdog(
          readLinkGeneration: _openLink,
          clock: () => async.getClock(DateTime(2025)).now(),
        )..bindPhase(() => SystemPhase.operational);
        final signals = <WatchdogSignal>[];
        watchdog.signals.listen(signals.add);
        watchdog.start();

        async.elapse(const Duration(milliseconds: 200));
        watchdog.reportReceived();
        async.elapse(const Duration(milliseconds: 200));
        watchdog.reportReceived();
        async.elapse(const Duration(milliseconds: 200));

        expect(signals, isEmpty);
        expect(watchdog.isStale, isFalse);
        watchdog.dispose();
      });
    });

    test('emits WatchdogRecovered when reports resume after stale', () {
      fakeAsync((async) {
        final watchdog = StatusReportWatchdog(
          readLinkGeneration: _openLink,
          clock: () => async.getClock(DateTime(2025)).now(),
        )..bindPhase(() => SystemPhase.operational);
        final signals = <WatchdogSignal>[];
        watchdog.signals.listen(signals.add);
        watchdog.start();

        // Go stale
        async.elapse(const Duration(milliseconds: 300));
        expect(signals, hasLength(1));
        expect(signals.first, isA<WatchdogStale>());

        // Resume
        watchdog.reportReceived();

        expect(signals, hasLength(2));
        expect(signals[1], isA<WatchdogRecovered>());
        final recovered = signals[1] as WatchdogRecovered;
        expect(recovered.gapDuration.inMilliseconds, greaterThanOrEqualTo(300));
        expect(watchdog.isStale, isFalse);
        watchdog.dispose();
      });
    });

    test('recovery with gap below reconciliation threshold', () {
      fakeAsync((async) {
        final watchdog = StatusReportWatchdog(
          readLinkGeneration: _openLink,
          clock: () => async.getClock(DateTime(2025)).now(),
        )..bindPhase(() => SystemPhase.operational);
        final signals = <WatchdogSignal>[];
        watchdog.signals.listen(signals.add);
        watchdog.start();

        // Go stale at 250ms, resume at 500ms — gap < 1s
        async.elapse(const Duration(milliseconds: 500));
        watchdog.reportReceived();

        final recovered = signals.whereType<WatchdogRecovered>().single;
        expect(recovered.gapDuration.inMilliseconds, lessThan(1000));
        watchdog.dispose();
      });
    });

    test('recovery with gap exceeding reconciliation threshold', () {
      fakeAsync((async) {
        final watchdog = StatusReportWatchdog(
          readLinkGeneration: _openLink,
          clock: () => async.getClock(DateTime(2025)).now(),
        )..bindPhase(() => SystemPhase.operational);
        final signals = <WatchdogSignal>[];
        watchdog.signals.listen(signals.add);
        watchdog.start();

        // Go stale at 250ms, resume at 1500ms — gap > 1s
        async.elapse(const Duration(milliseconds: 1500));
        watchdog.reportReceived();

        final recovered = signals.whereType<WatchdogRecovered>().single;
        expect(
          recovered.gapDuration.inMilliseconds,
          greaterThanOrEqualTo(1000),
        );
        watchdog.dispose();
      });
    });

    test('stop clears stale state and prevents further signals', () {
      fakeAsync((async) {
        final watchdog = StatusReportWatchdog(
          readLinkGeneration: _openLink,
          clock: () => async.getClock(DateTime(2025)).now(),
        )..bindPhase(() => SystemPhase.operational);
        final signals = <WatchdogSignal>[];
        watchdog.signals.listen(signals.add);
        watchdog.start();

        watchdog.stop();
        async.elapse(const Duration(milliseconds: 500));

        expect(signals, isEmpty);
        expect(watchdog.isStale, isFalse);
        watchdog.dispose();
      });
    });

    test('reportReceived is no-op when not active', () {
      fakeAsync((async) {
        final watchdog = StatusReportWatchdog(
          readLinkGeneration: _openLink,
          clock: () => async.getClock(DateTime(2025)).now(),
        )..bindPhase(() => SystemPhase.operational);
        final signals = <WatchdogSignal>[];
        watchdog.signals.listen(signals.add);

        // Not started — reportReceived should be a no-op
        watchdog.reportReceived();
        async.elapse(const Duration(milliseconds: 500));

        expect(signals, isEmpty);
        watchdog.dispose();
      });
    });

    test('custom staleness threshold is respected', () {
      fakeAsync((async) {
        final watchdog = StatusReportWatchdog(
          readLinkGeneration: _openLink,
          stalenessThreshold: const Duration(milliseconds: 100),
          clock: () => async.getClock(DateTime(2025)).now(),
        )..bindPhase(() => SystemPhase.operational);
        final signals = <WatchdogSignal>[];
        watchdog.signals.listen(signals.add);
        watchdog.start();

        async.elapse(const Duration(milliseconds: 100));

        expect(signals, hasLength(1));
        expect(signals.first, isA<WatchdogStale>());
        watchdog.dispose();
      });
    });

    test('restart after stop resets state', () {
      fakeAsync((async) {
        final watchdog = StatusReportWatchdog(
          readLinkGeneration: _openLink,
          clock: () => async.getClock(DateTime(2025)).now(),
        )..bindPhase(() => SystemPhase.operational);
        final signals = <WatchdogSignal>[];
        watchdog.signals.listen(signals.add);

        watchdog.start();
        async.elapse(const Duration(milliseconds: 300));
        expect(watchdog.isStale, isTrue);

        watchdog.stop();
        watchdog.start();
        expect(watchdog.isStale, isFalse);

        // Should not go stale for another 250ms
        async.elapse(const Duration(milliseconds: 200));
        // Only the first stale signal from before stop
        expect(signals.whereType<WatchdogStale>().length, 1);
        watchdog.dispose();
      });
    });

    test('does not emit duplicate stale signals', () {
      fakeAsync((async) {
        final watchdog = StatusReportWatchdog(
          readLinkGeneration: _openLink,
          clock: () => async.getClock(DateTime(2025)).now(),
        )..bindPhase(() => SystemPhase.operational);
        final signals = <WatchdogSignal>[];
        watchdog.signals.listen(signals.add);
        watchdog.start();

        // Timer fires once at 250ms
        async.elapse(const Duration(milliseconds: 500));

        // Only one stale signal even after extended time
        expect(signals.whereType<WatchdogStale>().length, 1);
        watchdog.dispose();
      });
    });

    test('a second start while stale leaves the recovery to be reported', () {
      fakeAsync((async) {
        final watchdog = StatusReportWatchdog(
          readLinkGeneration: _openLink,
          clock: () => async.getClock(DateTime(2025)).now(),
        )..bindPhase(() => SystemPhase.operational);
        final signals = <WatchdogSignal>[];
        watchdog.signals.listen(signals.add);
        watchdog.start();
        async.elapse(const Duration(milliseconds: 300));
        expect(signals.single, isA<WatchdogStale>());

        // Still operational, still no report: nothing has recovered.
        watchdog.start();
        expect(watchdog.isStale, isTrue);

        watchdog.reportReceived();

        expect(signals.last, isA<WatchdogRecovered>());
        expect(watchdog.isStale, isFalse);
        watchdog.dispose();
      });
    });

    group('outside the operational phase', () {
      for (final phase in SystemPhase.values) {
        if (phase == SystemPhase.operational) continue;

        test('reports nothing while $phase', () {
          fakeAsync((async) {
            final watchdog = StatusReportWatchdog(
              readLinkGeneration: _openLink,
              clock: () => async.getClock(DateTime(2025)).now(),
            )..bindPhase(() => phase);
            final signals = <WatchdogSignal>[];
            watchdog.signals.listen(signals.add);
            watchdog.start();

            async.elapse(const Duration(milliseconds: 500));

            expect(signals, isEmpty);
            expect(watchdog.isStale, isFalse);
            watchdog.dispose();
          });
        });

        test('is not stale once the phase becomes $phase', () {
          fakeAsync((async) {
            var current = SystemPhase.operational;
            final watchdog = StatusReportWatchdog(
              readLinkGeneration: _openLink,
              clock: () => async.getClock(DateTime(2025)).now(),
            )..bindPhase(() => current);
            watchdog.start();
            async.elapse(const Duration(milliseconds: 300));
            expect(watchdog.isStale, isTrue);

            current = phase;

            expect(watchdog.isStale, isFalse);
            watchdog.dispose();
          });
        });
      }

      test('turns stale when the phase becomes operational on a silent '
          'link', () {
        fakeAsync((async) {
          var current = SystemPhase.initializing;
          final watchdog = StatusReportWatchdog(
            readLinkGeneration: _openLink,
            clock: () => async.getClock(DateTime(2025)).now(),
          )..bindPhase(() => current);
          final signals = <WatchdogSignal>[];
          watchdog.signals.listen(signals.add);
          watchdog.start();
          async.elapse(const Duration(milliseconds: 300));
          expect(watchdog.isStale, isFalse);

          // No timer has fired since: staleness is read, not stored.
          current = SystemPhase.operational;
          expect(watchdog.isStale, isTrue);

          async.elapse(const Duration(milliseconds: 250));
          expect(signals.single, isA<WatchdogStale>());
          watchdog.dispose();
        });
      });
    });

    group('start and stop', () {
      test('do not decide staleness: a silent link is stale unstarted', () {
        fakeAsync((async) {
          final watchdog = StatusReportWatchdog(
            readLinkGeneration: _openLink,
            clock: () => async.getClock(DateTime(2025)).now(),
          )..bindPhase(() => SystemPhase.operational);
          watchdog.reportReceived();
          expect(watchdog.isStale, isFalse);

          async.elapse(const Duration(milliseconds: 300));

          expect(watchdog.isStale, isTrue);
          watchdog.dispose();
        });
      });

      test('measure the real gap, not the threshold', () {
        fakeAsync((async) {
          final watchdog = StatusReportWatchdog(
            readLinkGeneration: _openLink,
            clock: () => async.getClock(DateTime(2025)).now(),
          )..bindPhase(() => SystemPhase.operational);
          watchdog.start();

          async.elapse(const Duration(milliseconds: 249));
          expect(watchdog.isStale, isFalse);
          async.elapse(const Duration(milliseconds: 1));
          expect(watchdog.isStale, isTrue);
          watchdog.dispose();
        });
      });

      test('start fails loudly when no phase is bound', () {
        final watchdog = StatusReportWatchdog(readLinkGeneration: _openLink);
        expect(watchdog.start, throwsStateError);
        expect(() => watchdog.isStale, throwsStateError);
        watchdog.dispose();
      });
    });

    /// @spec §spec:status-report-watchdog — the time of the last report
    /// is a fact of the link it arrived on.
    group('keyed by the link', () {
      test('a report on a closed link is not held', () {
        fakeAsync((async) {
          int? generation = 1;
          final watchdog = StatusReportWatchdog(
            readLinkGeneration: () => generation,
            clock: () => async.getClock(DateTime(2025)).now(),
          )..bindPhase(() => SystemPhase.operational);
          watchdog
            ..start()
            ..reportReceived();

          generation = null;
          watchdog
            ..stop()
            // A report the closed link delivers late.
            ..reportReceived();
          async.elapse(const Duration(seconds: 5));

          generation = 2;
          expect(watchdog.isStale, isFalse);
          watchdog.dispose();
        });
      });

      test('a report time is not read on the next link, and that link is '
          'measured from its own start', () {
        fakeAsync((async) {
          int? generation = 1;
          final watchdog = StatusReportWatchdog(
            readLinkGeneration: () => generation,
            clock: () => async.getClock(DateTime(2025)).now(),
          )..bindPhase(() => SystemPhase.operational);
          final signals = <WatchdogSignal>[];
          watchdog.signals.listen(signals.add);
          watchdog
            ..start()
            ..reportReceived();

          // The next link opens with no stop between the two.
          generation = 2;
          async.elapse(const Duration(seconds: 5));
          expect(watchdog.isStale, isFalse);
          expect(signals, isEmpty);

          watchdog.start();
          async.elapse(const Duration(milliseconds: 249));
          expect(watchdog.isStale, isFalse);
          async.elapse(const Duration(milliseconds: 251));
          expect(signals.single, isA<WatchdogStale>());
          watchdog.dispose();
        });
      });
    });

    group('published staleness', () {
      test('changes with each signal, and is what the signals said', () {
        fakeAsync((async) {
          final watchdog = StatusReportWatchdog(
            readLinkGeneration: _openLink,
            clock: () => async.getClock(DateTime(2025)).now(),
          )..bindPhase(() => SystemPhase.operational);
          final published = <bool>[];
          watchdog.staleSignalledChanges.listen(published.add);
          watchdog.start();
          expect(watchdog.staleSignalled, isFalse);

          async.elapse(const Duration(milliseconds: 250));
          expect(watchdog.staleSignalled, isTrue);

          watchdog.reportReceived();
          expect(watchdog.staleSignalled, isFalse);

          expect(published, [true, false]);
          watchdog.dispose();
        });
      });

      test('lags the reading until the watchdog has signalled it', () {
        fakeAsync((async) {
          var phase = SystemPhase.initializing;
          final watchdog = StatusReportWatchdog(
            readLinkGeneration: _openLink,
            clock: () => async.getClock(DateTime(2025)).now(),
          )..bindPhase(() => phase);
          final signals = <WatchdogSignal>[];
          watchdog.signals.listen(signals.add);
          watchdog.start();
          async.elapse(const Duration(milliseconds: 300));

          phase = SystemPhase.operational;

          expect(watchdog.isStale, isTrue);
          expect(signals, isEmpty);
          expect(watchdog.staleSignalled, isFalse);

          async.elapse(const Duration(milliseconds: 250));
          expect(signals.single, isA<WatchdogStale>());
          expect(watchdog.staleSignalled, isTrue);
          watchdog.dispose();
        });
      });

      test('a stop while stale publishes the change and sends no signal', () {
        fakeAsync((async) {
          final watchdog = StatusReportWatchdog(
            readLinkGeneration: _openLink,
            clock: () => async.getClock(DateTime(2025)).now(),
          )..bindPhase(() => SystemPhase.operational);
          final signals = <WatchdogSignal>[];
          final published = <bool>[];
          watchdog.signals.listen(signals.add);
          watchdog.staleSignalledChanges.listen(published.add);
          watchdog.start();
          async.elapse(const Duration(milliseconds: 250));

          watchdog.stop();

          expect(watchdog.staleSignalled, isFalse);
          expect(published, [true, false]);
          expect(signals.single, isA<WatchdogStale>());
          watchdog.dispose();
        });
      });

      test('a stop while fresh publishes nothing', () {
        fakeAsync((async) {
          final watchdog = StatusReportWatchdog(
            readLinkGeneration: _openLink,
            clock: () => async.getClock(DateTime(2025)).now(),
          )..bindPhase(() => SystemPhase.operational);
          final published = <bool>[];
          watchdog.staleSignalledChanges.listen(published.add);
          watchdog
            ..start()
            ..stop();

          expect(published, isEmpty);
          watchdog.dispose();
        });
      });
    });
  });
}
