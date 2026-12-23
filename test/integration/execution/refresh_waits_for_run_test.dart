import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

import '../../utils/real_run_stack.dart';

/// Sets a work offset, then dwells: grblHAL reports Idle through a dwell,
/// with the run's next line still to come.
const _program = 'G10 L20 P1 X0\nG4 P5\nG1 X1 F100';

const _executing = ActivityExecuting(context: ExecutionContext.program);

/// A refresh query sent during a run takes turns with the run's lines, and
/// grblHAL reports Idle during a dwell and when the planner drains between
/// lines. So a refresh is sent only when the controller is at rest and no
/// run holds the link (§spec:derived-state). The lifecycle and its fact
/// refresh, the execution bloc, the runners, the streaming service, the
/// message plane, and the grblHAL backend parser are the real components
/// (see [ScriptedRun]).
void main() {
  setUpAll(ScriptedRun.registerFallbacks);

  int offsetQueries(ScriptedRun run) =>
      run.sent.whereType<FixtureOffsetsRequestCommand>().length;

  test('an offset set by a program, followed by a dwell, is not asked for '
      'until the run ends', () {
    ScriptedRun.run(backend: ControllerBackend.grblHal, program: _program, (
      run,
    ) {
      run.connect();
      final atConnect = offsetQueries(run);

      run
        ..request(const ProgramExecutionStartRequested())
        ..report(_executing)
        // The controller accepts the G10, then dwells and reports Idle.
        ..acknowledge()
        ..report(const ActivityIdle());

      expect(run.state.holdsLink, isTrue);
      expect(offsetQueries(run), atConnect);

      run
        ..report(_executing)
        ..acknowledge()
        ..acknowledge()
        ..comeToRest();

      expect(run.ended, isA<ProgramExecutionCompleted>());
      expect(offsetQueries(run), atConnect + 1);
    });
  });

  test('a check-mode stream is not at rest', () {
    final checking = SystemLifecycleOperational(
      activityState: const ActivityChecking(),
    );
    final alarmedAtRest = SystemLifecycleOperational(
      safetyState: const SafetyAlarm(),
    );

    expect(checking.isAtRest, isFalse);
    expect(alarmedAtRest.isAtRest, isTrue);
  });
}
