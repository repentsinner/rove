import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    show LinkFact, SystemLifecyclePolicy, SystemPhase;
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import 'report_freshness.dart';

final _log = Logger('StatusReportWatchdog');

/// Signal emitted by [StatusReportWatchdog] when the status report stream
/// goes stale or recovers.
///
/// The watchdog tracks elapsed time since the last received status report.
/// When no report arrives within [stalenessThreshold], it emits [stale].
/// When reports resume after a stale period, it emits [recovered] with the
/// duration of the gap.
sealed class WatchdogSignal {
  const WatchdogSignal();
}

/// Status reports have not arrived within the staleness threshold.
final class WatchdogStale extends WatchdogSignal {
  const WatchdogStale();
}

/// Status reports resumed after a stale period.
///
/// [gapDuration] is the elapsed time between the last report before the
/// gap and the first report after.
final class WatchdogRecovered extends WatchdogSignal {
  final Duration gapDuration;

  const WatchdogRecovered({required this.gapDuration});
}

/// Tracks the time of the last status report and emits [WatchdogSignal]s
/// when the stream goes stale or recovers.
///
/// Design rationale (§spec:status-report-watchdog): At 125Hz polling, a single missed report is
/// routine. The default 250ms threshold (~31 consecutive misses) is
/// statistically negligible under normal conditions but fast enough to
/// detect a dead transport before the operator notices frozen coordinates.
///
/// Staleness is a derived value (§spec:derived-state). The watchdog owns
/// one fact, the time of the last report, keyed by the generation of the
/// link it arrived on. A report on a closed link is not held, and a time
/// held for one link reads as absent on the next. [isStale] is
/// [SystemLifecyclePolicy.isTransportStale] over that time, the clock,
/// and the phase read from its owner, so it holds no copy of the phase
/// and cannot read stale on a link that expects no reports. [start] and
/// [stop] run the wake-up timer that turns a change of [isStale] into a
/// signal; they do not decide it.
///
/// The watchdog publishes staleness once, as [signals] and as the value
/// they add up to, [staleSignalled]. Every consumer follows the published
/// value, so none acts on staleness before the others have heard of it.
class StatusReportWatchdog implements ReportFreshness {
  /// Silence after which the values last reported no longer read as
  /// current: ten reports missed at the 8 ms poll interval. Random loss
  /// on a weak link seldom reaches it, and a stalled link does.
  final Duration overdueThreshold;

  /// Duration after which the watchdog considers reports stale.
  final Duration stalenessThreshold;

  /// Duration after which recovery triggers a re-sync.
  final Duration reconciliationThreshold;

  final StreamController<WatchdogSignal> _signalController =
      StreamController<WatchdogSignal>.broadcast(sync: true);

  /// Wakes to look at [isStale]. One timer serves the whole watch: it
  /// reschedules itself, so a report costs no timer.
  Timer? _wakeUp;

  final StreamController<bool> _staleSignalledController =
      StreamController<bool>.broadcast(sync: true);

  final StreamController<bool> _reportsOverdueController =
      StreamController<bool>.broadcast(sync: true);

  bool _reportsOverdue = false;

  /// Whether a [WatchdogStale] signal is out with no [WatchdogRecovered]
  /// after it.
  bool _staleSignalled = false;

  /// Time of the last status report, held as a fact of the link it
  /// arrived on. Until one arrives, the time the watch began.
  final LinkFact<DateTime> _lastReport = LinkFact<DateTime>();

  /// Reads the system phase from its owner.
  SystemPhase Function()? _readPhase;

  /// Reads the open link's generation from the link's owner, null while
  /// the link is closed.
  final int? Function() _readLinkGeneration;

  /// Clock function for testability. Defaults to [DateTime.now].
  @visibleForTesting
  final DateTime Function() clock;

  /// [readLinkGeneration] is called each time the last report time is
  /// written or read. It is required, so a watchdog cannot be built that
  /// holds one link's report time for the next.
  StatusReportWatchdog({
    required int? Function() readLinkGeneration,
    this.overdueThreshold = const Duration(milliseconds: 80),
    this.stalenessThreshold = const Duration(milliseconds: 250),
    this.reconciliationThreshold = const Duration(seconds: 1),
    DateTime Function()? clock,
  }) : _readLinkGeneration = readLinkGeneration,
       clock = clock ?? DateTime.now;

  /// Stream of watchdog signals.
  Stream<WatchdogSignal> get signals => _signalController.stream;

  /// Whether the watchdog has told its listeners the transport is stale:
  /// a [WatchdogStale] signal is out, no [WatchdogRecovered] has followed
  /// it, and the watch has not stopped.
  ///
  /// This is the staleness consumers act on. [isStale] can read true
  /// before the next wake-up signals it.
  bool get staleSignalled => _staleSignalled;

  /// Emits [staleSignalled] each time it changes, after the signal that
  /// changed it. A [stop] while stale emits here and sends no signal.
  Stream<bool> get staleSignalledChanges => _staleSignalledController.stream;

  void _setStaleSignalled(bool value) {
    if (_staleSignalled == value) return;
    _staleSignalled = value;
    _staleSignalledController.add(value);
  }

  /// Whether no report has arrived for [overdueThreshold] on a link that
  /// expects them. It turns true ahead of [staleSignalled], which starts
  /// the heavier reactions to a dead transport.
  @override
  bool get reportsOverdue => _reportsOverdue;

  @override
  Stream<bool> get reportsOverdueChanges => _reportsOverdueController.stream;

  void _setReportsOverdue(bool value) {
    if (_reportsOverdue == value) return;
    _reportsOverdue = value;
    _reportsOverdueController.add(value);
  }

  /// Names the owner of the system phase. [readPhase] is called each time
  /// staleness is decided.
  ///
  /// The owner is constructed after the watchdog, so it binds itself
  /// here. Deciding staleness before that throws.
  void bindPhase(SystemPhase Function() readPhase) {
    _readPhase = readPhase;
  }

  SystemPhase get _phase {
    final readPhase = _readPhase;
    if (readPhase == null) {
      throw StateError(
        'StatusReportWatchdog has no phase to read: call bindPhase first',
      );
    }
    return readPhase();
  }

  /// Whether status reports are stale at this moment.
  ///
  /// False while no report time is held: none has arrived on this link
  /// and no watch has begun.
  bool get isStale => _silentFor(stalenessThreshold);

  /// Whether a link that expects reports has carried none for [threshold].
  bool _silentFor(Duration threshold) {
    final phase = _phase;
    final lastReportTime = _lastReport.read(_readLinkGeneration());
    if (lastReportTime == null) return false;
    return SystemLifecyclePolicy.isTransportStale(
      phase: phase,
      sinceLastReport: clock().difference(lastReportTime),
      threshold: threshold,
    );
  }

  /// Starts the wake-up timer. Call when the connection becomes
  /// operational.
  ///
  /// A link with no report yet is measured from here. A second start on
  /// one link changes nothing: it is not a report, so it cannot end a
  /// stale period.
  void start() {
    // Read the phase so an unwired watchdog fails here, not at the first
    // wake-up.
    _phase;
    final generation = _readLinkGeneration();
    if (generation != null && _lastReport.read(generation) == null) {
      _lastReport.hold(clock(), generation);
    }
    if (_wakeUp != null) return;
    _scheduleWakeUp(Duration.zero);
    _log.fine('Watchdog started');
  }

  /// Stops the wake-up timer and forgets the last report time. Call when
  /// the link stops expecting reports.
  ///
  /// A watch that starts again on the same link is measured from its
  /// start.
  void stop() {
    _wakeUp?.cancel();
    _wakeUp = null;
    _lastReport.forget();
    _setReportsOverdue(false);
    _setStaleSignalled(false);
    _log.fine('Watchdog stopped');
  }

  /// Records that a status report was received on the open link. A
  /// report that arrives while the link is closed is not recorded.
  ///
  /// If a stale signal is out, emits [WatchdogRecovered] with the gap
  /// since the report before this one.
  void reportReceived() {
    final generation = _readLinkGeneration();
    if (generation == null) return;
    final now = clock();
    final lastReportTime = _lastReport.read(generation);
    _lastReport.hold(now, generation);

    if (_reportsOverdue) {
      _setReportsOverdue(false);
      // The pending wake-up was set for the silence that just ended, and
      // could fall after the next one turns overdue.
      if (_wakeUp != null) _scheduleWakeUp(Duration.zero);
    }

    if (!_staleSignalled) return;
    final gapDuration = lastReportTime == null
        ? Duration.zero
        : now.difference(lastReportTime);
    _log.info(
      'Status reports resumed after ${gapDuration.inMilliseconds}ms gap',
    );
    _staleSignalled = false;
    _signalController.add(WatchdogRecovered(gapDuration: gapDuration));
    _staleSignalledController.add(false);
  }

  void _onWakeUp() {
    final lastReportTime = _lastReport.read(_readLinkGeneration());
    final sinceLastReport = lastReportTime == null
        ? Duration.zero
        : clock().difference(lastReportTime);

    if (_silentFor(overdueThreshold)) _setReportsOverdue(true);

    if (!_staleSignalled && isStale) {
      _log.warning(
        'Status reports stale — no report for '
        '${sinceLastReport.inMilliseconds}ms',
      );
      _staleSignalled = true;
      _signalController.add(const WatchdogStale());
      _staleSignalledController.add(true);
    }

    _scheduleWakeUp(sinceLastReport);
  }

  /// Wakes next when the report in hand, [sinceLastReport] old, would
  /// cross the nearer threshold it has not crossed. Once it has crossed
  /// both, or when it never will in this phase, looks again a threshold
  /// on.
  void _scheduleWakeUp(Duration sinceLastReport) {
    final waits = [
      overdueThreshold - sinceLastReport,
      stalenessThreshold - sinceLastReport,
    ].where((wait) => wait > Duration.zero);
    _wakeUp?.cancel();
    _wakeUp = Timer(
      waits.isEmpty
          ? stalenessThreshold
          : waits.reduce((a, b) => a < b ? a : b),
      _onWakeUp,
    );
  }

  /// Disposes the watchdog. Closes the signal stream.
  void dispose() {
    stop();
    _signalController.close();
    _staleSignalledController.close();
    _reportsOverdueController.close();
  }
}

/// Disposes [watchdog] when its composition root lets it go.
void disposeStatusReportWatchdog(StatusReportWatchdog watchdog) =>
    watchdog.dispose();
