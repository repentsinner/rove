import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

import '../../utils/real_run_stack.dart';

const _program = 'G1 X10 F1000\nG1 X20\nG1 X30';
const _executing = ActivityExecuting(context: ExecutionContext.program);
const _eStop = SafetyEStop(recovery: EStopRecovery.reset);

/// An e-stop stops all motion, so it ends any run in progress in error
/// (§spec:program-execution). The outcome stays until the operator resets
/// it. A controller-paced run ends as an abort, which reports the lines
/// the controller reached. The execution bloc, the lifecycle, the runners,
/// the streaming service, and the task repository are the real components
/// (see [ScriptedRun]).
void main() {
  setUpAll(ScriptedRun.registerFallbacks);

  final isEStopped = isA<ProgramExecutionError>()
      .having((s) => s.eStopped, 'eStopped', isTrue)
      .having((s) => s.alarmCode, 'alarmCode', isNull);

  /// Runs [body] against a run on [backend] that the machine is executing.
  void testRun(
    String description,
    ControllerBackend backend,
    void Function(ScriptedRun run) body,
  ) {
    test('on ${backend.name}, $description', () {
      ScriptedRun.run(backend: backend, program: _program, (run) {
        run.connect();
        if (backend == ControllerBackend.grblHal) {
          run.request(const ProgramExecutionStartRequested());
        } else {
          run.reportLoadedProgram();
        }
        run.report(_executing);
        expect(run.state, isA<ProgramExecutionRunning>());
        body(run);
      });
    });
  }

  for (final backend in ControllerBackend.values) {
    testRun('an e-stop ends a running program in error', backend, (run) {
      run.report(const ActivityIdle(), safety: _eStop);

      expect(run.ended, isEStopped);
    });

    // @spec §spec:derived-state — the e-stop outcome is an attention event:
    // the run returns to idle, and the task stays after the e-stop clears.
    testRun(
      'the e-stop outcome stays a task when the e-stop clears, with the run '
      'idle',
      backend,
      (run) {
        run
          ..report(const ActivityIdle(), safety: _eStop)
          ..report(const ActivityIdle());

        expect(run.ended, isEStopped);
        expect(run.state, isA<ProgramExecutionIdle>());
        // A controller-paced run reports the stop through its abort task;
        // a sender-paced one through the outcome's own.
        expect(
          run.hasTask(
            backend == ControllerBackend.linuxCnc
                ? UserTaskIds.programExecutionAborted
                : runOutcomeTaskId,
          ),
          isTrue,
        );
      },
    );

    testRun('an e-stop ends a paused program in error', backend, (run) {
      if (backend == ControllerBackend.grblHal) {
        run.request(const ProgramExecutionPauseRequested());
      } else {
        run.report(const ActivityHolding(phase: HoldPhase.complete));
      }
      expect(run.state, isA<ProgramExecutionPaused>());

      run.report(const ActivityIdle(), safety: _eStop);

      expect(run.ended, isEStopped);
    });
  }

  testRun(
    'an e-stop ends a controller-paced run through the abort task, '
    'with the line it stopped at',
    ControllerBackend.linuxCnc,
    (run) {
      run.report(const ActivityIdle(), safety: _eStop);

      final task = attentionTasks(
        run.stack.journal.state.entries,
      ).singleWhere((task) => task.id == UserTaskIds.programExecutionAborted);
      expect(task.description, contains('emergency stop'));
    },
  );

  // The next snapshot's program report reaches the runner before the
  // lifecycle carries that snapshot's activity, and the e-stop's own
  // snapshot still showed the program executing.
  testRun(
    'a run an e-stop ended is not taken up again from the next snapshot, '
    'which shows the machine at rest',
    ControllerBackend.linuxCnc,
    (run) {
      run.report(_executing, safety: _eStop);
      expect(run.ended, isEStopped);

      run.reportLoadedProgram();

      expect(run.state, isNot(isA<ProgramExecutionRunning>()));
    },
  );

  testRun(
    'an e-stop finalizes an abort that is draining',
    ControllerBackend.linuxCnc,
    (run) {
      run.reportControllerError('Requested tool 2 not found');
      expect(run.state, isA<ProgramExecutionAborting>());

      run.report(const ActivityIdle(), safety: _eStop);

      expect(run.ended, isA<ProgramExecutionError>());
    },
  );
}
