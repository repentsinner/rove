import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

import '../../utils/real_run_stack.dart';

const _line = 'G1 X10.000 Y10.000 Z10.000 F1000';
const _shortProgramLineCount = 3;

/// Longer than the controller's receive buffer, so the feed is still in
/// progress after the first burst.
final _longProgram = List.filled(12, _line).join('\n');
final _shortProgram = List.filled(_shortProgramLineCount, _line).join('\n');

const _executing = ActivityExecuting(context: ExecutionContext.program);

/// A controller that restarts has discarded what the sender fed it
/// (§spec:program-execution "External State Reconciliation",
/// §spec:derived-state). The banner it prints on restart ends a sender-paced
/// run as stopped: the run is neither still running nor complete. The
/// execution bloc, the lifecycle, the runners, and the streaming service are
/// the real components (see [ScriptedRun]).
void main() {
  setUpAll(ScriptedRun.registerFallbacks);

  /// Runs [body] against a run in progress on [backend].
  void testRun(
    String description,
    void Function(ScriptedRun run) body, {
    ControllerBackend backend = ControllerBackend.grblHal,
    String? program,
  }) {
    test(description, () {
      ScriptedRun.run(backend: backend, program: program ?? _longProgram, (
        run,
      ) {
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

  testRun('a restart mid-feed ends the run as stopped', (run) {
    run.reportWelcomeBanner();

    expect(run.ended, isA<ProgramExecutionStopped>());
  });

  testRun('a run ended by a restart stays ended when the machine idles', (run) {
    run
      ..reportWelcomeBanner()
      ..report(const ActivityIdle());

    expect(run.ended, isA<ProgramExecutionStopped>());
  });

  testRun('a run ended by a restart feeds nothing more', (run) {
    run.reportWelcomeBanner();
    final fed = run.fedLines.length;

    run.acknowledge();

    expect(run.fedLines, hasLength(fed));
  });

  testRun(
    'a restart with the feed finished ends the run as stopped, not complete',
    program: _shortProgram,
    (run) {
      for (var line = 0; line < _shortProgramLineCount; line++) {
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

      // The reset discards the buffered motion and leaves the machine
      // idle, which without the banner reads as the program finishing.
      run
        ..reportWelcomeBanner()
        ..report(const ActivityIdle());

      expect(run.ended, isA<ProgramExecutionStopped>());
    },
  );

  /// The banner and the reports reach the bloc by different paths, so
  /// either may be handled first. Each handler asks the seam whether the
  /// controller restarted before it reads anything else, which makes the
  /// outcome the same in both orders.
  group('with the feed finished, a restart ends the run as stopped', () {
    void finishFeed(ScriptedRun run) {
      for (var line = 0; line < _shortProgramLineCount; line++) {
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

    testRun(
      'when the banner is handled before the idle report',
      program: _shortProgram,
      (run) {
        finishFeed(run);

        run
          ..restartController()
          ..deliverWelcomeBanner()
          ..report(const ActivityIdle());

        expect(run.ended, isA<ProgramExecutionStopped>());
      },
    );

    testRun(
      'when the idle report is handled before the banner',
      program: _shortProgram,
      (run) {
        finishFeed(run);

        run
          ..restartController()
          ..report(const ActivityIdle());
        expect(run.ended, isA<ProgramExecutionStopped>());

        run.deliverWelcomeBanner();
        expect(run.ended, isA<ProgramExecutionStopped>());
      },
    );

    testRun(
      'and an idle report with no restart completes it',
      program: _shortProgram,
      (run) {
        finishFeed(run);

        run.comeToRest();

        expect(run.ended, isA<ProgramExecutionCompleted>());
      },
    );
  });

  testRun('a restart mid-feed ends the run as stopped when a report is '
      'handled before the banner', (run) {
    // Mid-feed, an idle report alone changes nothing: the buffer may have
    // run dry. From a controller that restarted it ends the run.
    run
      ..restartController()
      ..report(const ActivityIdle());

    expect(run.ended, isA<ProgramExecutionStopped>());
  });

  testRun('an idle report mid-feed with no restart leaves the run running', (
    run,
  ) {
    run.report(const ActivityIdle());

    expect(run.state, isA<ProgramExecutionRunning>());
  });

  /// A controller reset under motion comes up in alarm. The alarm is a
  /// consequence of the restart, not a failure of the program.
  group('a restart into alarm ends the run as stopped', () {
    const alarm = SafetyAlarm(code: 3);

    testRun('when the banner is handled before the alarm', (run) {
      run
        ..restartController()
        ..deliverWelcomeBanner()
        ..report(const ActivityIdle(), safety: alarm);

      expect(run.ended, isA<ProgramExecutionStopped>());
    });

    testRun('when the alarm is handled before the banner', (run) {
      run
        ..restartController()
        ..report(const ActivityIdle(), safety: alarm);
      expect(run.ended, isA<ProgramExecutionStopped>());

      run.deliverWelcomeBanner();
      expect(run.ended, isA<ProgramExecutionStopped>());
    });

    testRun('and an alarm with no restart fails the run', (run) {
      run.report(const ActivityIdle(), safety: alarm);

      expect(run.ended, isA<ProgramExecutionError>());
    });
  });

  test('a run started right after a restart is not stopped by that '
      'restart', () {
    ScriptedRun.run(backend: ControllerBackend.grblHal, program: _longProgram, (
      run,
    ) {
      // The banner has passed the seam, and neither its event nor a status
      // report that follows it has reached the bloc when the run starts.
      run
        ..connect()
        ..restartController()
        ..request(const ProgramExecutionStartRequested());
      final fed = run.fedLines.length;
      expect(fed, greaterThan(0));

      run
        ..deliverWelcomeBanner()
        ..report(_executing);

      expect(run.state, isA<ProgramExecutionRunning>());
      run.acknowledge();
      expect(run.fedLines, hasLength(fed + 1));
    });
  });

  /// Between the banner passing the seam and the bloc handling the
  /// restart, the record of outbound lines reads as an empty buffer.
  testRun('a restart feeds nothing more before the bloc has handled it, '
      'though a reply arrives', (run) {
    final fed = run.fedLines.length;

    run
      ..restartController()
      ..sendFromAnotherSubsystem(r'$G')
      ..acknowledge();

    expect(run.fedLines.where((line) => line != r'$G'), hasLength(fed));
  });

  testRun('a restart during a pause ends the run as stopped', (run) {
    run.request(const ProgramExecutionPauseRequested());
    expect(run.state, isA<ProgramExecutionPaused>());

    run.reportWelcomeBanner();

    expect(run.ended, isA<ProgramExecutionStopped>());
  });

  testRun(
    'a banner leaves a controller-paced run to the controller',
    backend: ControllerBackend.linuxCnc,
    (run) {
      run.reportWelcomeBanner();

      expect(run.state, isA<ProgramExecutionRunning>());
    },
  );

  test('a banner with no run in progress changes nothing', () {
    ScriptedRun.run(backend: ControllerBackend.grblHal, program: _longProgram, (
      run,
    ) {
      run
        ..connect()
        ..reportWelcomeBanner();

      expect(run.state, isA<ProgramExecutionInitial>());
    });
  });
}
