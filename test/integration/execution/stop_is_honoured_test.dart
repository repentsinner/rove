import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

import '../../utils/real_run_stack.dart';

const _line = 'G1 X-0.1 F200';
final _program = List.filled(12, _line).join('\n');

const _executing = ActivityExecuting(context: ExecutionContext.program);
const _holding = ActivityHolding(phase: HoldPhase.complete);

/// Longer than the two seconds a stop stays in flight without a report of
/// rest (§spec:program-execution "Run Control Routing").
const _pastTheStopWindow = Duration(seconds: 3);

/// A Stop in flight is the operator's last word on the run
/// (§spec:program-execution). Until the controller shows the machine at
/// rest, a second Stop sends nothing more and a Resume does not release
/// the machine. A stop the controller never acts on lapses, so Stop is
/// never left dead. The
/// execution bloc, the lifecycle, the runners, and the message plane are
/// the real components (see [ScriptedRun]).
void main() {
  setUpAll(ScriptedRun.registerFallbacks);

  /// Runs [body] on a sender-paced run the machine is executing.
  void testRun(String description, void Function(ScriptedRun run) body) {
    test(description, () {
      ScriptedRun.run(backend: ControllerBackend.grblHal, program: _program, (
        run,
      ) {
        run
          ..connect()
          ..request(const ProgramRunStartRequested())
          ..report(_executing);
        expect(run.state, isA<ProgramRunning>());
        run.sent.clear();
        body(run);
      });
    });
  }

  testRun('a second Stop while the first is in flight sends nothing', (run) {
    // Both arrive before the first stop settles.
    run.stack.bloc
      ..add(const ProgramRunStopRequested())
      ..add(const ProgramRunStopRequested());
    run.elapse(Duration.zero);

    expect(run.sent.whereType<SoftResetCommand>(), hasLength(1));
    expect(run.state, isA<ProgramRunStopping>());
    expect(run.hasTask(UserTaskIds.programExecutionInvalidState), isFalse);

    run.report(const ActivityIdle());

    expect(run.ended, isA<ProgramRunStopped>());
  });

  testRun('a Resume while a stop is in flight sends no cycle start', (run) {
    run
      ..request(const ProgramRunPauseRequested())
      ..report(_holding);
    expect(run.state, isA<ProgramRunPaused>());
    run.sent.clear();

    run.stack.bloc
      ..add(const ProgramRunStopRequested())
      ..add(const ProgramRunResumeRequested());
    run.elapse(Duration.zero);

    expect(run.sent, isNot(contains(const CycleStartCommand())));
    expect(run.sent, contains(const SoftResetCommand()));
    expect(run.state, isA<ProgramRunStopping>());
  });

  testRun('the controller showing rest settles the stop', (run) {
    run
      ..request(const ProgramRunStopRequested())
      ..report(const ActivityIdle())
      ..report(_executing);
    run.sent.clear();

    run.request(const ProgramRunStopRequested());

    expect(run.sent, contains(const SoftResetCommand()));
  });

  testRun('a stop the controller never shows lapses, and Stop goes again', (
    run,
  ) {
    run.request(const ProgramRunStopRequested());
    run.sent.clear();

    run.elapse(_pastTheStopWindow);
    run.request(const ProgramRunStopRequested());

    expect(run.sent, contains(const SoftResetCommand()));
  });

  testRun('a lapsed stop refuses Resume and says it is not confirmed', (run) {
    run
      ..request(const ProgramRunPauseRequested())
      ..report(_holding)
      ..request(const ProgramRunStopRequested())
      ..elapse(_pastTheStopWindow);
    expect(
      run.ended,
      isA<ProgramRunStopped>().having((s) => s.confirmed, 'confirmed', isFalse),
    );
    expect(run.hasTask(UserTaskIds.programExecutionStopUnconfirmed), isTrue);
    run.sent.clear();

    // A completed hold now may be the stop the controller missed.
    run.request(const ProgramRunResumeRequested());
    expect(run.sent, isNot(contains(const CycleStartCommand())));

    run.report(const ActivityIdle());

    expect(
      run.ended,
      isA<ProgramRunStopped>().having((s) => s.confirmed, 'confirmed', isTrue),
    );
    expect(run.hasTask(UserTaskIds.programExecutionStopUnconfirmed), isFalse);
  });
}
