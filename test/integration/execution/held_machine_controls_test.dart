import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

import '../../utils/real_run_stack.dart';

const _line = 'G1 X-0.1 F200';
final _program = List.filled(12, _line).join('\n');

const _executing = ActivityExecuting(context: ExecutionContext.program);
const _holding = ActivityHolding(phase: HoldPhase.complete);

/// The controller owns its feed hold (§spec:derived-state). A hold outlives
/// the link, so the app can connect to a machine held under a run it no
/// longer owns. The run controls follow the machine's activity, so they
/// offer Resume and Stop there, and each shall reach the controller. The
/// execution bloc, the lifecycle, the runners, and the message plane are the
/// real components (see [ScriptedRun]).
void main() {
  setUpAll(ScriptedRun.registerFallbacks);

  /// Runs [body] on a connection made after a held run's link closed.
  void testHeld(String description, void Function(ScriptedRun run) body) {
    test(description, () {
      ScriptedRun.run(backend: ControllerBackend.grblHal, program: _program, (
        run,
      ) {
        run
          ..connect()
          ..request(const ProgramExecutionStartRequested())
          ..report(_executing)
          ..request(const ProgramExecutionPauseRequested())
          ..report(_holding)
          ..disconnect()
          ..connect()
          ..report(_holding);
        expect(run.state, isA<ProgramExecutionInitial>());
        run.sent.clear();
        body(run);
      });
    });
  }

  testHeld('Resume releases the hold', (run) {
    run.request(const ProgramExecutionResumeRequested());

    expect(run.sent, contains(const CycleStartCommand()));
    expect(run.hasTask(UserTaskIds.programExecutionInvalidState), isFalse);
  });

  testHeld('Resume waits while the hold decelerates', (run) {
    run
      ..report(const ActivityHolding(phase: HoldPhase.decelerating))
      ..request(const ProgramExecutionResumeRequested());

    expect(run.sent, isNot(contains(const CycleStartCommand())));
  });

  testHeld('Stop resets the controller', (run) {
    run.request(const ProgramExecutionStopRequested());

    expect(run.sent, contains(const SoftResetCommand()));
    expect(run.hasTask(UserTaskIds.programExecutionInvalidState), isFalse);
  });

  testHeld('neither control feeds a line of the run', (run) {
    run
      ..request(const ProgramExecutionResumeRequested())
      ..report(_executing)
      ..report(const ActivityIdle());

    expect(run.fedLines, isEmpty);
    expect(run.state, isA<ProgramExecutionInitial>());
  });

  test('Resume on an idle machine with no run is refused', () {
    ScriptedRun.run(backend: ControllerBackend.grblHal, program: _program, (
      run,
    ) {
      run
        ..connect()
        ..request(const ProgramExecutionResumeRequested());

      expect(run.sent, isNot(contains(const CycleStartCommand())));
      expect(run.hasTask(UserTaskIds.programExecutionInvalidState), isTrue);
    });
  });

  test('Stop on an idle machine with no run is refused', () {
    ScriptedRun.run(backend: ControllerBackend.grblHal, program: _program, (
      run,
    ) {
      run
        ..connect()
        ..request(const ProgramExecutionStopRequested());

      expect(run.sent, isNot(contains(const SoftResetCommand())));
      expect(run.hasTask(UserTaskIds.programExecutionInvalidState), isTrue);
    });
  });
}
