import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

import '../../utils/real_run_stack.dart';

const _program = 'G1 X10 F1000\nG1 X20\nG1 X30';
const _programLineCount = 3;

const _executing = ActivityExecuting(context: ExecutionContext.program);
const _alarm = SafetyAlarm(code: 1);

/// The tool-change and completion-timeout tasks are condition tasks
/// (§spec:derived-state): each is present exactly while its condition holds,
/// whichever way the run leaves that condition. The execution bloc, the
/// lifecycle, the runner, the streaming service, and the task repository are
/// the real components (see [ScriptedRun]).
void main() {
  setUpAll(ScriptedRun.registerFallbacks);

  /// Runs [body] against a sender-paced run in progress, after [arrange].
  void testRun(
    String description,
    void Function(ScriptedRun run) body, {
    required void Function(ScriptedRun run) arrange,
  }) {
    test(description, () {
      ScriptedRun.run(backend: ControllerBackend.grblHal, program: _program, (
        run,
      ) {
        run
          ..connect()
          ..request(const ProgramExecutionStartRequested())
          ..report(_executing);
        expect(run.state, isA<ProgramExecutionRunning>());
        arrange(run);
        body(run);
      });
    });
  }

  group('the tool-change task', () {
    bool hasTask(ScriptedRun run) =>
        run.hasTask(UserTaskIds.programExecutionToolChange);

    /// Brings the run to a tool change.
    void enterToolChange(ScriptedRun run) {
      run.report(const ActivityToolChanging());
      expect(run.state, isA<ProgramExecutionToolChange>());
    }

    void testToolChange(
      String description,
      void Function(ScriptedRun run) body,
    ) => testRun(description, body, arrange: enterToolChange);

    testToolChange('is present while the run waits on a tool change', (run) {
      expect(hasTask(run), isTrue);
    });

    testToolChange('survives a clear of its source', (run) {
      run.stack.tasks.clearUserTasksBySource(UserTaskSource.programExecution);

      expect(hasTask(run), isTrue);
    });

    testToolChange('cannot be dismissed while the run waits on it', (run) {
      run.stack.tasks.dismissUserTask(UserTaskIds.programExecutionToolChange);

      expect(hasTask(run), isTrue);
    });

    testToolChange('leaves when the operator confirms the change', (run) {
      run.request(const ProgramExecutionToolChangeConfirmed());

      expect(run.state, isA<ProgramExecutionRunning>());
      expect(hasTask(run), isFalse);
    });

    testToolChange('leaves when the operator stops the run', (run) {
      run.request(const ProgramExecutionStopRequested());
      // The stop is in flight until the controller shows rest, and the
      // run is no longer waiting on a tool.
      expect(run.state, isA<ProgramExecutionStopping>());
      expect(hasTask(run), isFalse);

      run.report(const ActivityIdle());

      expect(run.ended, isA<ProgramExecutionStopped>());
      expect(hasTask(run), isFalse);
    });

    testToolChange('leaves when the controller is reset from outside', (run) {
      run.report(const ActivityIdle());

      expect(run.ended, isA<ProgramExecutionStopped>());
      expect(hasTask(run), isFalse);
    });

    testToolChange('leaves when an alarm ends the run', (run) {
      run.report(const ActivityIdle(), safety: _alarm);

      expect(run.ended, isA<ProgramExecutionError>());
      expect(hasTask(run), isFalse);
    });

    testToolChange('leaves when the link closes', (run) {
      run.loseLink();

      expect(hasTask(run), isFalse);
    });
  });

  group('the completion-timeout task', () {
    bool hasTask(ScriptedRun run) =>
        run.hasTask(UserTaskIds.executionCompletionTimeout);

    /// Feeds the whole program, leaving the machine executing its buffer.
    void feedProgram(ScriptedRun run) {
      for (var line = 0; line < _programLineCount; line++) {
        run.acknowledge();
      }
      expect(
        run.state,
        isA<ProgramExecutionRunning>().having(
          (s) => s.streamingComplete,
          'streamingComplete',
          isTrue,
        ),
      );
    }

    /// Feeds the whole program and lets the completion window run out with
    /// the machine still executing.
    void overrunCompletion(ScriptedRun run) {
      feedProgram(run);
      run.elapse(RealRunStack.completionTimeout);
    }

    void testOverrun(String description, void Function(ScriptedRun run) body) =>
        testRun(description, body, arrange: overrunCompletion);

    testOverrun('is present while the machine is overdue to come to rest', (
      run,
    ) {
      expect(hasTask(run), isTrue);
    });

    testOverrun('leaves when the machine comes to rest and the run '
        'completes', (run) {
      run.comeToRest();

      expect(run.ended, isA<ProgramExecutionCompleted>());
      expect(hasTask(run), isFalse);
    });

    testOverrun('leaves when the operator stops the run', (run) {
      run
        ..request(const ProgramExecutionStopRequested())
        ..report(const ActivityIdle());

      expect(run.ended, isA<ProgramExecutionStopped>());
      expect(hasTask(run), isFalse);
    });

    testOverrun('leaves when an alarm ends the run', (run) {
      run.report(const ActivityIdle(), safety: _alarm);

      expect(run.ended, isA<ProgramExecutionError>());
      expect(hasTask(run), isFalse);
    });

    testRun(
      'is absent when the run completes inside the window',
      arrange: feedProgram,
      (run) {
        run.comeToRest();
        expect(run.ended, isA<ProgramExecutionCompleted>());

        run.elapse(RealRunStack.completionTimeout);

        expect(hasTask(run), isFalse);
      },
    );
  });
}
