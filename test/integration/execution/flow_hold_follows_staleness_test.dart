import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

import '../../utils/real_run_stack.dart';

/// Each line fills the controller's receive buffer far enough that the next
/// one waits for an acknowledgment, so a fed line marks a feed that is free
/// to send.
const _line = 'G1 X10.000 Y10.000 Z10.000 F1000';
final _program = List.filled(12, _line).join('\n');

const _executing = ActivityExecuting(context: ExecutionContext.program);
const _holding = ActivityHolding(phase: HoldPhase.complete);

/// The sender's flow hold is a derived value (§spec:streaming-flow-hold,
/// §spec:derived-state): held exactly while a sender-paced run is in
/// progress and the transport is stale. The execution bloc, the lifecycle,
/// the watchdog, the runner, and the streaming service are the real
/// components (see [ScriptedRun]).
void main() {
  setUpAll(ScriptedRun.registerFallbacks);

  /// Runs [body] against a sender-paced run in progress.
  void testRun(String description, void Function(ScriptedRun run) body) {
    test(description, () {
      ScriptedRun.run(backend: ControllerBackend.grblHal, program: _program, (
        run,
      ) {
        run
          ..connect()
          ..request(const ProgramExecutionStartRequested());
        expect(run.state, isA<ProgramExecutionRunning>());
        body(run);
      });
    });
  }

  /// Whether an acknowledgment lets the sender feed another line.
  bool feedsOnAcknowledgment(ScriptedRun run) {
    final fedBefore = run.fedLines.length;
    run.acknowledge();
    return run.fedLines.length > fedBefore;
  }

  testRun('a fresh transport feeds on each acknowledgment', (run) {
    expect(feedsOnAcknowledgment(run), isTrue);
  });

  testRun('a stale transport holds the feed', (run) {
    run.goStale();

    expect(run.hasTask(UserTaskIds.transportStale), isTrue);
    expect(feedsOnAcknowledgment(run), isFalse);
  });

  testRun('the stale-transport task cannot be dismissed while stale', (run) {
    run.goStale();

    run.stack.tasks.dismissUserTask(UserTaskIds.transportStale);

    expect(run.hasTask(UserTaskIds.transportStale), isTrue);
  });

  testRun('a clear of connection tasks leaves the stale-transport task', (run) {
    run.goStale();

    // The connection bloc clears the link's event tasks this way.
    run.stack.tasks.clearUserTasksBySource(UserTaskSource.cncConnection);

    expect(run.hasTask(UserTaskIds.transportStale), isTrue);
  });

  testRun('the feed resumes when reports resume', (run) {
    run
      ..goStale()
      ..report(_executing);

    expect(run.hasTask(UserTaskIds.transportStale), isFalse);
    expect(feedsOnAcknowledgment(run), isTrue);
  });

  testRun('a run paused while stale feeds again after recovery and resume', (
    run,
  ) {
    run
      ..goStale()
      ..request(const ProgramExecutionPauseRequested());
    expect(run.state, isA<ProgramExecutionPaused>());

    run
      ..report(_holding)
      ..request(const ProgramExecutionResumeRequested());
    expect(run.state, isA<ProgramExecutionRunning>());

    expect(feedsOnAcknowledgment(run), isTrue);
  });

  testRun('a run that goes stale while paused resumes held', (run) {
    run
      ..request(const ProgramExecutionPauseRequested())
      ..goStale()
      ..request(const ProgramExecutionResumeRequested());
    expect(run.state, isA<ProgramExecutionRunning>());

    expect(feedsOnAcknowledgment(run), isFalse);

    run.report(_executing);
    expect(feedsOnAcknowledgment(run), isTrue);
  });
}
