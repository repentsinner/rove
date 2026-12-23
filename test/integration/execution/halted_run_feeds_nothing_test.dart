import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

import '../../utils/real_run_stack.dart';

const _line = 'G1 X10.000 Y10.000 Z10.000 F1000';

/// Longer than the controller's receive buffer, so lines are still waiting
/// to be fed when the machine halts.
final _program = List.filled(12, _line).join('\n');

/// Two lines, which the controller answers before the machine has moved.
final _shortProgram = List.filled(2, _line).join('\n');

const _executing = ActivityExecuting(context: ExecutionContext.program);
const _idle = ActivityIdle();
const _holding = ActivityHolding(phase: HoldPhase.complete);
const _alarm = SafetyAlarm(code: 3);
const _eStop = SafetyEStop(recovery: EStopRecovery.reset);

/// How the last run ended, as the journal holds it for History.
OperatorEvent _outcome(ScriptedRun run) => run.stack.journal.state.entries
    .lastWhere((entry) => entry.event.subject == runOutcomeSubject)
    .event;

/// A sender-paced run a halt of the machine ended feeds nothing more,
/// whatever is asked of it afterwards (§spec:program-execution). The feed
/// is the real streaming service, so a line that went out would show among
/// the lines fed. A run that had already come to confirmed rest is
/// complete, and a halt behind it ends nothing. The execution bloc, the
/// lifecycle, the runners, the message plane, and the watchdog are the
/// real components (see [ScriptedRun]).
void main() {
  setUpAll(ScriptedRun.registerFallbacks);

  /// Runs [body] against a sender-paced run of [program] that the machine
  /// is executing.
  void testRun(
    String description,
    void Function(ScriptedRun run) body, {
    String? program,
  }) {
    test(description, () {
      ScriptedRun.run(
        backend: ControllerBackend.grblHal,
        program: program ?? _program,
        (run) {
          run
            ..connect()
            ..request(const ProgramExecutionStartRequested())
            ..report(_executing);
          expect(run.state, isA<ProgramExecutionRunning>());
          body(run);
        },
      );
    });
  }

  for (final (name, safety) in [('an alarm', _alarm), ('an e-stop', _eStop)]) {
    testRun('after $name, a resume, a flow hold and release, a tool-change '
        'confirmation, acknowledgments, and a stale transport that recovers '
        'feed nothing', (run) {
      final feed = run.stack.feed!;
      run.report(_idle, safety: safety);
      final fed = run.fedLines.length;

      // Straight at the feed the run had, as a caller that kept it would.
      feed
        ..resume()
        ..flowHold()
        ..flowRelease();
      run
        ..request(const ProgramExecutionResumeRequested())
        ..request(const ProgramExecutionToolChangeConfirmed())
        ..acknowledge()
        ..acknowledge()
        ..report(_holding)
        ..request(const ProgramExecutionResumeRequested())
        ..acknowledge()
        ..goStale()
        ..report(_idle)
        ..acknowledge();

      expect(run.fedLines, hasLength(fed));
      expect(run.ended, isA<ProgramExecutionError>());
    });
  }

  testRun('after a halt at a tool change, the confirmation and '
      'acknowledgments feed nothing', (run) {
    run.report(const ActivityToolChanging());
    expect(run.state, isA<ProgramExecutionToolChange>());
    run.report(const ActivityToolChanging(), safety: _alarm);
    final fed = run.fedLines.length;

    run
      ..request(const ProgramExecutionToolChangeConfirmed())
      ..acknowledge()
      ..acknowledge();

    expect(run.fedLines, hasLength(fed));
    expect(run.ended, isA<ProgramExecutionError>());
  });

  // The link's record confirms rest on the second idle report, so the run
  // is complete before the alarm behind it in the chunk is read.
  testRun(
    'a run at confirmed rest when an alarm arrives in the same chunk ended '
    'as completed',
    program: _shortProgram,
    (run) {
      run
        ..acknowledge()
        ..acknowledge();
      const idle = '<Idle|MPos:0,0,0|Bf:35,1023>';

      run.controllerSendsTogether([
        idle,
        idle,
        '<Alarm|MPos:0,0,0|Bf:35,1023>',
      ]);

      expect(run.ended, isA<ProgramExecutionCompleted>());
      expect(run.state, isA<ProgramExecutionIdle>());
      expect(_outcome(run).summary, 'Completed job.ngc');
      expect(_outcome(run).attention, isNull);
    },
  );
}
