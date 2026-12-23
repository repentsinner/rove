import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

import '../../utils/real_run_stack.dart';

const _line = 'G1 X10.000 Y10.000 Z10.000 F1000';

/// Longer than the controller's receive buffer, so the feed waits for room
/// after the first burst.
final _program = List.filled(12, _line).join('\n');

const _executing = ActivityExecuting(context: ExecutionContext.program);

/// A line of a run that the link does not send, or that the controller
/// refuses, ends the run as an error the operator sees
/// (§spec:program-execution). The lines after it would run without it, so
/// nothing more is fed. The lifecycle, the execution
/// bloc, the runners, the streaming service, and the message plane are the
/// real components (see [ScriptedRun]).
void main() {
  setUpAll(ScriptedRun.registerFallbacks);

  test('a program line the link refuses mid-run ends the run in Error at '
      'that line, with its task, and feeds nothing further', () {
    ScriptedRun.run(backend: ControllerBackend.grblHal, program: _program, (
      run,
    ) {
      run
        ..connect()
        ..request(const ProgramExecutionStartRequested())
        ..report(_executing);
      final firstBurst = run.fedLines.length;
      expect(run.state, isA<ProgramExecutionRunning>());

      // The reply frees room for the next line, and the link refuses it.
      run
        ..linkRefusesProgramLines = true
        ..acknowledge();

      expect(
        run.ended,
        isA<ProgramExecutionError>().having(
          (error) => error.lineReached,
          'lineReached',
          firstBurst,
        ),
      );
      expect(run.hasTask(UserTaskIds.programExecutionAborted), isTrue);

      // The link works again and the controller answers what it holds.
      run.linkRefusesProgramLines = false;
      for (var i = 1; i < firstBurst; i++) {
        run.acknowledge();
      }

      expect(run.fedLines, hasLength(firstBurst));

      // The machine finishes what it holds. The run stays an error: an
      // idle machine does not turn it into an ordinary stop.
      run.report(const ActivityIdle());

      expect(run.ended, isA<ProgramExecutionError>());
      expect(run.hasTask(UserTaskIds.programExecutionAborted), isTrue);
    });
  });

  test('a program line the controller refuses ends the run in Error at '
      'that line, feeds nothing further, and resets the controller', () {
    ScriptedRun.run(backend: ControllerBackend.grblHal, program: _program, (
      run,
    ) {
      run
        ..connect()
        ..request(const ProgramExecutionStartRequested())
        ..report(_executing);
      final firstBurst = run.fedLines.length;
      expect(firstBurst, greaterThan(1));
      expect(run.sent, isNot(contains(const SoftResetCommand())));

      // The reply to the first line refuses it, and frees its room.
      run.refuse(_unsupportedCommand);

      expect(run.fedLines, hasLength(firstBurst));
      expect(run.sent.whereType<SoftResetCommand>(), hasLength(1));
      expect(
        run.ended,
        isA<ProgramExecutionError>()
            .having((error) => error.lineReached, 'lineReached', 0)
            .having((error) => error.errorCount, 'errorCount', 1),
      );
      expect(run.hasTask(UserTaskIds.streamingError(0)), isTrue);
      expect(run.hasTask(UserTaskIds.programExecutionAborted), isTrue);

      // The controller refuses what it still holds with the held error.
      for (var i = 1; i < firstBurst; i++) {
        run.refuse(_unsupportedCommand);
      }
      run.report(const ActivityIdle());

      expect(run.fedLines, hasLength(firstBurst));
      expect(run.sent.whereType<SoftResetCommand>(), hasLength(1));
      expect(run.ended, isA<ProgramExecutionError>());
    });
  });
}

/// grblHAL's code for an unsupported command.
const _unsupportedCommand = 20;
