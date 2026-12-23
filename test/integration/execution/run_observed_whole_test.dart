import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

import '../../utils/real_run_stack.dart';

const _program = 'G1 X10 F600\nG1 X20\nG1 X30';

/// A run's duration is a value the app measures only while one link carries
/// it from its own start, reporting throughout (§spec:derived-state,
/// evidence an event states). The execution bloc, the lifecycle, the
/// watchdog, the runners and the message plane are the real components (see
/// [ScriptedRun]).
void main() {
  setUpAll(ScriptedRun.registerFallbacks);

  test('a run this app started on this link is observed whole', () {
    ScriptedRun.run(backend: ControllerBackend.grblHal, program: _program, (
      run,
    ) {
      run
        ..connect()
        ..request(const ProgramExecutionStartRequested())
        ..report(const ActivityExecuting(context: ExecutionContext.program));

      expect(run.state, isA<ProgramExecutionRunning>());
      expect(run.stack.bloc.runObservedWhole, isTrue);
    });
  });

  test('a run whose transport went stale is no longer observed whole, even '
      'once reports resume', () {
    ScriptedRun.run(backend: ControllerBackend.grblHal, program: _program, (
      run,
    ) {
      run
        ..connect()
        ..request(const ProgramExecutionStartRequested())
        ..report(const ActivityExecuting(context: ExecutionContext.program))
        ..goStale()
        ..report(const ActivityExecuting(context: ExecutionContext.program));

      expect(run.state, isNot(isA<ProgramExecutionIdle>()));
      expect(run.stack.bloc.runObservedWhole, isFalse);
    });
  });

  test('no run is observed whole when none is in progress', () {
    ScriptedRun.run(backend: ControllerBackend.grblHal, program: _program, (
      run,
    ) {
      run.connect();

      expect(run.stack.bloc.runObservedWhole, isFalse);
    });
  });
}
