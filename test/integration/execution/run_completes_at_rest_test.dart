import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

import '../../utils/real_run_stack.dart';

/// A program that ends on a line the controller executes in step with the
/// machine, so its reply comes once the machine is at rest.
const _program = 'G1 X10 F600\nG1 X20\nM2';
const _lineCount = 3;

/// A program of motion lines alone.
const _motion = 'G1 X10 F600\nG1 X20';

/// Status reports as the controller writes them. Its planner holds 35
/// blocks, so a report of fewer free shows motion planned.
const _idle = '<Idle|MPos:0.000,0.000,0.000|Bf:35,1023|FS:0,0>';

/// Idle with two moves planned and not begun.
const _idleWithMotionPlanned =
    '<Idle|MPos:0.000,0.000,0.000|Bf:33,1023|FS:0,0>';

/// Idle from a controller that does not report its buffers.
const _idleNoBuffers = '<Idle|MPos:0.000,0.000,0.000|FS:0,0>';
const _moving = '<Run|MPos:5.000,0.000,0.000|Bf:34,1023|FS:600,0>';
const _alarm = '<Alarm|MPos:5.000,0.000,0.000|Bf:35,1023|FS:0,0>';

const _programEnd = '[MSG:Pgm End]';
const _ok = 'ok';

/// A sender-paced run completes when its feed has finished and the
/// controller's reports confirm the machine at rest with no motion left,
/// whichever of the two comes last (§spec:program-execution,
/// §spec:derived-state). The lifecycle, the execution bloc, the runners,
/// the streaming service, the link's record, and the message plane are the
/// real components (see [ScriptedRun]).
void main() {
  setUpAll(ScriptedRun.registerFallbacks);

  /// Starts [run] on a controller that has shown its planner empty.
  void start(ScriptedRun run) => run
    ..connect()
    ..controllerSends(_idle)
    ..request(const ProgramExecutionStartRequested());

  group('a run completes', () {
    test('when its last reply follows the machine coming to rest, on the '
        'second report after it, though neither shows a change', () {
      ScriptedRun.run(backend: ControllerBackend.grblHal, program: _program, (
        run,
      ) {
        start(run);
        run
          ..controllerSends(_moving)
          ..acknowledge()
          ..acknowledge();
        expect(run.fedLines, hasLength(_lineCount));

        // The machine comes to rest, and then the controller answers the
        // last line.
        run
          ..controllerSends(_idle)
          ..controllerSends(_programEnd)
          ..acknowledge();
        expect(run.state, isA<ProgramExecutionRunning>());

        // The same rest again: no change of activity.
        run.controllerSends(_idle);
        expect(run.state, isA<ProgramExecutionRunning>());

        run.controllerSends(_idle);
        expect(run.ended, isA<ProgramExecutionCompleted>());

        run.elapse(RealRunStack.completionTimeout);

        expect(run.hasTask(UserTaskIds.executionCompletionTimeout), isFalse);
      });
    });

    test('when it never leaves rest, on the second report after its last '
        'reply', () {
      ScriptedRun.run(backend: ControllerBackend.grblHal, program: _program, (
        run,
      ) {
        start(run);
        run
          ..acknowledge()
          ..acknowledge()
          ..acknowledge()
          ..controllerSends(_idle);
        expect(run.state, isA<ProgramExecutionRunning>());

        run.controllerSends(_idle);

        expect(run.ended, isA<ProgramExecutionCompleted>());
      });
    });

    test('when its last reply and the reports of rest arrive in one '
        'chunk', () {
      ScriptedRun.run(backend: ControllerBackend.grblHal, program: _program, (
        run,
      ) {
        start(run);
        run
          ..acknowledge()
          ..acknowledge()
          ..controllerSendsTogether([_ok, _idle, _idle]);

        expect(run.ended, isA<ProgramExecutionCompleted>());
      });
    });

    test('on a controller that reports no buffers, on the second report '
        'of rest', () {
      ScriptedRun.run(backend: ControllerBackend.grblHal, program: _program, (
        run,
      ) {
        run
          ..connect()
          ..request(const ProgramExecutionStartRequested())
          ..acknowledge()
          ..acknowledge()
          ..acknowledge()
          ..controllerSends(_idleNoBuffers);
        expect(run.state, isA<ProgramExecutionRunning>());

        run.controllerSends(_idleNoBuffers);

        expect(run.ended, isA<ProgramExecutionCompleted>());
      });
    });
  });

  group('a run does not complete', () {
    // The controller answers a motion line when it has planned it, so a
    // short program is answered whole before the machine is seen to move.
    test('on the rest reported before its last reply', () {
      ScriptedRun.run(backend: ControllerBackend.grblHal, program: _motion, (
        run,
      ) {
        start(run);
        run
          ..acknowledge()
          // Written between two replies, before the machine began to move.
          ..controllerSends(_idle)
          ..controllerSends(_idle)
          ..acknowledge();
        expect(run.state, isA<ProgramExecutionRunning>());

        run.controllerSends(_moving);
        expect(run.state, isA<ProgramExecutionRunning>());

        run
          ..controllerSends(_idle)
          ..controllerSends(_idle);

        expect(run.ended, isA<ProgramExecutionCompleted>());
      });
    });

    // The controller writes a report it owes before it starts the motion
    // it has planned, so a report written after the last reply can still
    // show the machine idle with all its motion ahead of it.
    test('on an idle report written after its last reply and before its '
        'motion began', () {
      ScriptedRun.run(backend: ControllerBackend.grblHal, program: _motion, (
        run,
      ) {
        start(run);
        run
          ..acknowledge()
          ..acknowledge()
          ..controllerSends(_idleWithMotionPlanned);
        expect(run.state, isA<ProgramExecutionRunning>());

        run.controllerSends(_moving);
        expect(run.state, isA<ProgramExecutionRunning>());

        run
          ..controllerSends(_idle)
          ..controllerSends(_idle);

        expect(run.ended, isA<ProgramExecutionCompleted>());
      });
    });

    test('on that report when it shows no buffers', () {
      ScriptedRun.run(backend: ControllerBackend.grblHal, program: _motion, (
        run,
      ) {
        run
          ..connect()
          ..request(const ProgramExecutionStartRequested())
          ..acknowledge()
          ..acknowledge()
          ..controllerSends(_idleNoBuffers);
        expect(run.state, isA<ProgramExecutionRunning>());

        run.controllerSends(_moving);

        expect(run.state, isA<ProgramExecutionRunning>());
      });
    });

    test('on that report when it arrives in one chunk with the last '
        'reply', () {
      ScriptedRun.run(backend: ControllerBackend.grblHal, program: _motion, (
        run,
      ) {
        start(run);
        run
          ..acknowledge()
          ..controllerSendsTogether([_ok, _idleWithMotionPlanned]);
        expect(run.state, isA<ProgramExecutionRunning>());

        run.controllerSends(_moving);

        expect(run.state, isA<ProgramExecutionRunning>());
      });
    });

    test('on idle reports that go on showing motion planned', () {
      ScriptedRun.run(backend: ControllerBackend.grblHal, program: _motion, (
        run,
      ) {
        start(run);
        run
          ..acknowledge()
          ..acknowledge()
          ..controllerSends(_idleWithMotionPlanned)
          ..controllerSends(_idleWithMotionPlanned)
          ..controllerSends(_idleWithMotionPlanned);

        expect(run.state, isA<ProgramExecutionRunning>());
      });
    });

    test('on that report when the controller refused its last line after '
        'planning motion', () {
      ScriptedRun.run(backend: ControllerBackend.grblHal, program: _motion, (
        run,
      ) {
        start(run);
        run
          ..acknowledge()
          ..controllerSendsTogether(['error:20'])
          ..controllerSends(_idleWithMotionPlanned);
        expect(run.ended, isNot(isA<ProgramExecutionCompleted>()));

        run.controllerSends(_moving);

        expect(run.ended, isNot(isA<ProgramExecutionCompleted>()));
      });
    });

    test('while the machine reads as at rest between two lines', () {
      ScriptedRun.run(backend: ControllerBackend.grblHal, program: _program, (
        run,
      ) {
        start(run);
        run
          ..controllerSends(_moving)
          ..acknowledge()
          ..controllerSends(_idle)
          ..controllerSends(_idle)
          ..acknowledge()
          ..controllerSends(_idle)
          ..controllerSends(_idle);

        expect(run.state, isA<ProgramExecutionRunning>());
      });
    });

    for (final (name, report) in const [
      ('a hold', '<Hold:0|MPos:5.000,0.000,0.000|Bf:34,1023|FS:0,0>'),
      ('a door', '<Door:0|MPos:5.000,0.000,0.000|Bf:34,1023|FS:0,0>'),
      ('a tool change', '<Tool|MPos:5.000,0.000,0.000|Bf:35,1023|FS:0,0>'),
    ]) {
      test('on reports of $name after its last reply', () {
        ScriptedRun.run(backend: ControllerBackend.grblHal, program: _motion, (
          run,
        ) {
          start(run);
          run
            ..controllerSends(_moving)
            ..acknowledge()
            ..acknowledge()
            ..controllerSends(report)
            ..controllerSends(report);

          expect(run.ended, isNot(isA<ProgramExecutionCompleted>()));
        });
      });
    }

    test('on a report under an alarm after its last reply', () {
      ScriptedRun.run(backend: ControllerBackend.grblHal, program: _program, (
        run,
      ) {
        start(run);
        run
          ..controllerSends(_moving)
          ..acknowledge()
          ..acknowledge()
          ..acknowledge()
          ..controllerSends(_alarm)
          ..controllerSends(_alarm);

        expect(run.ended, isA<ProgramExecutionError>());
      });
    });
  });

  test('a paused run is not ended as stopped by an idle report written '
      'after its last reply and before its motion began', () {
    ScriptedRun.run(backend: ControllerBackend.grblHal, program: _motion, (
      run,
    ) {
      start(run);
      run
        ..acknowledge()
        ..acknowledge()
        ..request(const ProgramExecutionPauseRequested())
        ..controllerSends(_idleWithMotionPlanned);

      expect(run.state, isA<ProgramExecutionPaused>());
    });
  });
}
