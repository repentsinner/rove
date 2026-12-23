import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/testing.dart';

import '../../utils/real_run_stack.dart';

const _idleReport = '<Idle|MPos:0.000,0.000,0.000|FS:0,0>';

/// How often the controller answers the status poll.
const _pollInterval = Duration(milliseconds: 50);

/// Reports that suffer the fault in a row: a stretch longer than the
/// watchdog's threshold, so losing all of them leaves the link silent past
/// it.
const _faultedReports = 10;

/// Clean reports after the stretch.
const _cleanReports = 5;

/// The status report watchdog and the lifecycle under transport faults on
/// the status reports (§spec:seam-correctness-testing,
/// §spec:status-report-watchdog). The watchdog, the machine-state cubit,
/// the lifecycle cubit, the message plane, the backend parser, and the task
/// list are the real components (see [ScriptedRun]); the reports reach
/// them through a [FaultyInbound].
void main() {
  setUpAll(ScriptedRun.registerFallbacks);

  bool stale(ScriptedRun run) => run.hasTask(UserTaskIds.transportStale);

  /// Reports at the poll rate through [controller] [count] times, and
  /// returns whether the stack showed the transport stale at any point.
  bool reportFor(ScriptedRun run, FaultyInbound controller, int count) {
    var seenStale = false;
    for (var i = 0; i < count; i++) {
      run.elapse(_pollInterval);
      controller.send(_idleReport);
      run.elapse(Duration.zero);
      seenStale = seenStale || stale(run);
    }

    return seenStale;
  }

  for (final fault in MessageFault.values) {
    // A report that is dropped or cut short tells the watchdog nothing.
    final silences =
        fault == MessageFault.drop || fault == MessageFault.truncate;

    final outcome = silences
        ? 'shows the transport stale until reports resume'
        : 'never shows the transport stale';
    test('a stretch of reports that suffer ${fault.name} $outcome, and a '
        'closed link then leaves no stale task', () {
      ScriptedRun.run(backend: ControllerBackend.grblHal, program: 'G0 X0', (
        run,
      ) {
        run.connect();
        final controller = FaultyInbound(
          run.controllerSends,
          faults: {for (var i = 0; i < _faultedReports; i++) i: fault},
        );

        expect(reportFor(run, controller, _faultedReports), silences);

        reportFor(run, controller, _cleanReports);
        expect(stale(run), isFalse);
        expect(run.stack.lifecycle.state.lifecycle.isOperational, isTrue);

        run.loseLink();
        expect(
          run.stack.lifecycle.state.lifecycle,
          isA<SystemLifecycleDisconnected>(),
        );
        expect(stale(run), isFalse);
      });
    });
  }
}
