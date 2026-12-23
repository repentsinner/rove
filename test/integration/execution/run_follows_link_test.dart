import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

import '../../utils/real_run_stack.dart';

const _line = 'G1 X10.000 Y10.000 Z10.000 F1000';
final _program = List.filled(12, _line).join('\n');

const _executing = ActivityExecuting(context: ExecutionContext.program);
const _holding = ActivityHolding(phase: HoldPhase.complete);

/// A run follows its link (§spec:derived-state, "Observable behavior at the
/// link boundary"). A sender-paced run ends as interrupted when the link
/// closes, a controller-paced run clears and is derived again on connect,
/// and no run shows as running while disconnected. The execution bloc, the
/// lifecycle, the runners, and the streaming service are the real
/// components (see [ScriptedRun]).
void main() {
  setUpAll(ScriptedRun.registerFallbacks);

  group('a sender-paced run', () {
    /// Runs [body] against a sender-paced run in progress.
    void testRun(String description, void Function(ScriptedRun run) body) {
      test(description, () {
        ScriptedRun.run(backend: ControllerBackend.grblHal, program: _program, (
          run,
        ) {
          run
            ..connect()
            ..request(const ProgramExecutionStartRequested())
            ..report(_executing);
          expect(run.state, isA<ProgramExecutionRunning>());
          body(run);
        });
      });
    }

    testRun('ends as interrupted when the link drops', (run) {
      run.loseLink();

      expect(
        run.stack.lifecycle.state.lifecycle.phase,
        SystemPhase.disconnected,
      );
      expect(
        run.ended,
        isA<ProgramExecutionInterrupted>().having(
          (s) => s.programFile,
          'programFile',
          run.stack.file,
        ),
      );
    });

    testRun('ends as interrupted on a requested disconnect', (run) {
      run.disconnect();

      expect(run.ended, isA<ProgramExecutionInterrupted>());
    });

    testRun('ends as interrupted from a pause', (run) {
      run
        ..request(const ProgramExecutionPauseRequested())
        ..report(_holding);
      expect(run.state, isA<ProgramExecutionPaused>());

      run.loseLink();

      expect(run.ended, isA<ProgramExecutionInterrupted>());
    });

    testRun('ends as interrupted from a tool change', (run) {
      run.report(const ActivityToolChanging());
      expect(run.state, isA<ProgramExecutionToolChange>());

      run.loseLink();

      expect(run.ended, isA<ProgramExecutionInterrupted>());
    });

    testRun('feeds nothing once interrupted', (run) {
      run.loseLink();
      final fed = run.fedLines.length;

      run.acknowledge();

      expect(run.fedLines, hasLength(fed));
    });

    testRun('holds no stale-transport task once interrupted while stale', (
      run,
    ) {
      run.goStale();
      expect(run.hasTask(UserTaskIds.transportStale), isTrue);

      run.loseLink();

      expect(run.ended, isA<ProgramExecutionInterrupted>());
      expect(run.hasTask(UserTaskIds.transportStale), isFalse);
    });

    testRun('stays interrupted while the next connection comes up', (run) {
      run
        ..loseLink()
        ..beginConnecting();

      expect(run.ended, isA<ProgramExecutionInterrupted>());
    });

    testRun('a later connection shows what a first connection shows', (run) {
      run
        ..loseLink()
        ..connect();

      expect(run.state, isA<ProgramExecutionInitial>());
    });

    testRun('a later connection can start a run', (run) {
      run
        ..loseLink()
        ..connect()
        ..request(const ProgramExecutionStartRequested());

      expect(run.state, isA<ProgramExecutionRunning>());
    });

    // @spec §spec:derived-state — the interrupted outcome is an event the
    // journal holds; the run's state returns where a first connection
    // finds it, with no reset.
    testRun('the interrupted outcome goes to the journal, not the run', (run) {
      run.loseLink();

      expect(run.state, isA<ProgramExecutionInitial>());
      expect(run.hasTask(runOutcomeTaskId), isTrue);
    });

    testRun('a stopped run clears when the link closes', (run) {
      run
        ..request(const ProgramExecutionStopRequested())
        ..report(const ActivityIdle());
      expect(run.ended, isA<ProgramExecutionStopped>());

      run.loseLink();

      expect(run.state, isA<ProgramExecutionInitial>());
    });
  });

  group('a controller-paced run', () {
    /// Runs [body] against a controller-paced run in progress.
    void testRun(String description, void Function(ScriptedRun run) body) {
      test(description, () {
        ScriptedRun.run(
          backend: ControllerBackend.linuxCnc,
          program: _program,
          (run) {
            run
              ..connect()
              ..reportLoadedProgram()
              ..report(_executing);
            expect(run.state, isA<ProgramExecutionRunning>());
            body(run);
          },
        );
      });
    }

    testRun('clears when the link drops', (run) {
      run.loseLink();

      expect(run.state, isA<ProgramExecutionInitial>());
    });

    testRun('is derived again from the controller on connect', (run) {
      run
        ..loseLink()
        ..connect();
      expect(run.state, isA<ProgramExecutionInitial>());

      run
        ..reportLoadedProgram()
        ..report(_holding);
      expect(run.state, isA<ProgramExecutionPaused>());
    });
  });
}
