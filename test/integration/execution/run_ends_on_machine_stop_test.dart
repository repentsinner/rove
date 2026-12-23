import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

import '../../utils/real_run_stack.dart';

const _line = 'G1 X10.000 Y10.000 Z10.000 F1000';

/// Longer than the controller's receive buffer, so a sender-paced feed is
/// still in progress after the first burst.
final _program = List.filled(12, _line).join('\n');

const _executing = ActivityExecuting(context: ExecutionContext.program);
const _holding = ActivityHolding(phase: HoldPhase.complete);
const _idle = ActivityIdle();
const _alarmCode = 3;
const _alarm = SafetyAlarm(code: _alarmCode);
const _eStop = SafetyEStop(recovery: EStopRecovery.reset);
const _machineOff = SafetySleep();

/// How long a machine reported off under a run waits for an e-stop.
const _settleWindow = Duration(milliseconds: 250);

/// How the last run ended, as the journal holds it for History.
OperatorEvent _outcome(ScriptedRun run) => run.stack.journal.state.entries
    .lastWhere((entry) => entry.event.subject == runOutcomeSubject)
    .event;

/// The abort task of the last run, or null when it reported none.
UserTask? _abortTask(ScriptedRun run) => attentionTasks(
  run.stack.journal.state.entries,
).where((task) => task.id == UserTaskIds.programExecutionAborted).firstOrNull;

/// An alarm, an e-stop, and the machine turning off each end the run in
/// progress, and the run feeds nothing more (§spec:program-execution,
/// §spec:derived-state run outcomes). What the operator is shown is the
/// same on each backend whoever judges it: the state the run ended in, the
/// task, and the History entry. The execution bloc, the lifecycle, the
/// runners, the streaming service, and the journal are the real components
/// (see [ScriptedRun]).
void main() {
  setUpAll(ScriptedRun.registerFallbacks);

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

  /// Brings the run to a pause, as its backend does.
  void pause(ScriptedRun run) {
    if (run.backend == ControllerBackend.grblHal) {
      run.request(const ProgramExecutionPauseRequested());
    } else {
      run.report(_holding);
    }
    expect(run.state, isA<ProgramExecutionPaused>());
  }

  final failedOnAlarm = isA<ProgramExecutionError>()
      .having((s) => s.alarmCode, 'alarmCode', _alarmCode)
      .having((s) => s.eStopped, 'eStopped', isFalse)
      .having((s) => s.machineOff, 'machineOff', isFalse);
  final endedMachineOff = isA<ProgramExecutionError>()
      .having((s) => s.machineOff, 'machineOff', isTrue)
      .having((s) => s.eStopped, 'eStopped', isFalse)
      .having((s) => s.alarmCode, 'alarmCode', isNull);
  final endedOnEStop = isA<ProgramExecutionError>()
      .having((s) => s.eStopped, 'eStopped', isTrue)
      .having((s) => s.machineOff, 'machineOff', isFalse);

  for (final backend in ControllerBackend.values) {
    final controllerPaced = backend == ControllerBackend.linuxCnc;

    group('an alarm', () {
      testRun('ends a running program as failed with its code', backend, (run) {
        run.report(_idle, safety: _alarm);

        expect(run.ended, failedOnAlarm);
        expect(run.state, isA<ProgramExecutionIdle>());
      });

      testRun('ends a paused program as failed', backend, (run) {
        pause(run);

        run.report(_idle, safety: _alarm);

        expect(run.ended, failedOnAlarm);
      });

      testRun('ends a program at a tool change as failed', backend, (run) {
        run.report(const ActivityToolChanging());
        expect(run.state, isA<ProgramExecutionToolChange>());

        run.report(_idle, safety: _alarm);

        expect(run.ended, failedOnAlarm);
      });

      testRun(
        'goes to History as a failed run, with its own task and no '
        'abort task',
        backend,
        (run) {
          run.report(_idle, safety: _alarm);

          final outcome = _outcome(run);
          expect(outcome.summary, 'Failed job.ngc: alarm $_alarmCode');
          expect(outcome.attention?.title, 'Run Failed');
          expect(outcome.deliver, isTrue);
          expect(_abortTask(run), isNull);
        },
      );

      testRun('that stands after the run ended changes nothing more', backend, (
        run,
      ) {
        run.report(_idle, safety: _alarm);
        final entries = run.stack.journal.state.entries.length;

        run
          ..report(_idle, safety: _alarm)
          ..report(_idle);

        expect(run.state, isA<ProgramExecutionIdle>());
        expect(run.stack.journal.state.entries, hasLength(entries));
      });
    });

    group('an e-stop', () {
      testRun(
        'goes to History once, through the task that reports '
        'it',
        backend,
        (run) {
          run.report(_idle, safety: _eStop);

          final outcome = _outcome(run);
          expect(outcome.summary, 'Ended job.ngc on an emergency stop');
          // A controller-paced run reports the stop through its abort task,
          // so the outcome goes to History alone.
          expect(outcome.deliver, !controllerPaced);
          expect(
            outcome.attention?.title,
            controllerPaced ? isNull : 'Run Ended on E-stop',
          );
          expect(_abortTask(run), controllerPaced ? isNotNull : isNull);
        },
      );

      testRun('that stands after the run ended changes nothing more', backend, (
        run,
      ) {
        run.report(_idle, safety: _eStop);
        final entries = run.stack.journal.state.entries.length;

        run.report(_idle, safety: _eStop);

        expect(run.state, isA<ProgramExecutionIdle>());
        expect(run.stack.journal.state.entries, hasLength(entries));
      });
    });

    group('the machine turning off', () {
      testRun(
        'leaves the run in progress while an e-stop may '
        'follow',
        backend,
        (run) {
          run.report(_idle, safety: _machineOff);

          expect(run.state, isA<ProgramExecutionRunning>());
        },
      );

      testRun('ends the run as machine off once the wait is over', backend, (
        run,
      ) {
        run
          ..report(_idle, safety: _machineOff)
          ..elapse(_settleWindow);

        expect(run.ended, endedMachineOff);
        final outcome = _outcome(run);
        expect(outcome.summary, 'Ended job.ngc when the machine turned off');
        expect(outcome.deliver, !controllerPaced);
        expect(
          outcome.attention?.title,
          controllerPaced ? isNull : 'Run Ended: Machine Off',
        );
        expect(
          _abortTask(run)?.description,
          controllerPaced ? contains('turned off') : isNull,
        );
      });

      testRun('ends the run on the e-stop that follows it', backend, (run) {
        run
          ..report(_idle, safety: _machineOff)
          ..report(_idle, safety: _eStop);

        expect(run.ended, endedOnEStop);

        // The wait the machine off opened ends nothing more.
        final entries = run.stack.journal.state.entries.length;
        run.elapse(_settleWindow);
        expect(run.stack.journal.state.entries, hasLength(entries));
      });

      testRun('ends nothing when the machine comes back on in time', backend, (
        run,
      ) {
        run
          ..report(_idle, safety: _machineOff)
          ..report(_executing)
          ..elapse(_settleWindow);

        expect(run.state, isA<ProgramExecutionRunning>());
      });

      testRun('ends a paused run as machine off', backend, (run) {
        pause(run);

        run
          ..report(_idle, safety: _machineOff)
          ..elapse(_settleWindow);

        expect(run.ended, endedMachineOff);
      });
    });
  }

  group('a sender-paced run feeds nothing more', () {
    /// Whether an acknowledgment lets the sender feed another line.
    bool feedsOnAcknowledgment(ScriptedRun run) {
      final fedBefore = run.fedLines.length;
      run.acknowledge();
      return run.fedLines.length > fedBefore;
    }

    testRun('while it runs, it feeds', ControllerBackend.grblHal, (run) {
      expect(feedsOnAcknowledgment(run), isTrue);
    });

    testRun('after an alarm', ControllerBackend.grblHal, (run) {
      run.report(_idle, safety: _alarm);

      expect(feedsOnAcknowledgment(run), isFalse);
    });

    testRun('after an e-stop', ControllerBackend.grblHal, (run) {
      run.report(_idle, safety: _eStop);

      expect(feedsOnAcknowledgment(run), isFalse);
    });

    testRun('after the machine turned off', ControllerBackend.grblHal, (run) {
      run
        ..report(_idle, safety: _machineOff)
        ..elapse(_settleWindow);

      expect(feedsOnAcknowledgment(run), isFalse);
    });
  });

  testRun(
    'an alarm leaves an abort that is draining to finish at rest',
    ControllerBackend.linuxCnc,
    (run) {
      run.reportControllerError('Requested tool 2 not found');
      expect(run.state, isA<ProgramExecutionAborting>());

      run.report(_executing, safety: _alarm);
      expect(run.state, isA<ProgramExecutionAborting>());

      run.report(_idle);
      expect(run.ended, isA<ProgramExecutionError>());
    },
  );
}
