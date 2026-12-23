import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

import '../../utils/real_run_stack.dart';

/// The last printable ASCII byte, `~`. Above it lie DEL, which grblHAL
/// reads as a backspace, and the real-time command codes from 0x80.
const _lastPrintableByte = 0x7E;

/// A program whose comments carry characters grblHAL would act on: each
/// byte of °, Ø and µ is 0x80 or above, and `!`, `?` and `~` are its
/// feed hold, status report and cycle start.
const _commentedProgram =
    '(Ø6 mm endmill, 25° ramp)\n'
    'G1 X10 F1000 (25°) Y5\n'
    'G1 X20 ; µm finish! check?\n'
    '(Warning! clamps ~)\n'
    'G1 X30';

const _executing = ActivityExecuting(context: ExecutionContext.program);

/// A program line reaches the controller without its comments, and with
/// no byte the controller would act on as a real-time command
/// (§spec:program-execution, §spec:grblhal-message-routing). The
/// lifecycle, the execution bloc, the runner, the streaming service, the
/// translator, and the message plane are the real components (see
/// [ScriptedRun]).
void main() {
  setUpAll(ScriptedRun.registerFallbacks);

  test('a program whose comments hold real-time characters runs to its end '
      'with every line sent without its comments', () {
    ScriptedRun.run(
      backend: ControllerBackend.grblHal,
      program: _commentedProgram,
      (run) {
        run
          ..connect()
          ..request(const ProgramExecutionStartRequested())
          ..report(_executing);
        expect(run.state, isA<ProgramExecutionRunning>());

        for (var i = 0; i < 3; i++) {
          run.acknowledge();
        }
        run.comeToRest();

        expect(run.fedLines, ['N2 G1 X10 F1000  Y5', 'N3 G1 X20', 'N5 G1 X30']);
        for (final line in run.fedLines) {
          expect(
            utf8.encode(line),
            everyElement(lessThanOrEqualTo(_lastPrintableByte)),
          );
          expect(line, isNot(matches(RegExp(r'[!?~]'))));
        }
        expect(run.ended, isA<ProgramExecutionCompleted>());
        expect(run.hasTask(UserTaskIds.programExecutionAborted), isFalse);
      },
    );
  });

  test('a program with a character outside ASCII in code does not start, '
      'and no line of it is sent', () {
    ScriptedRun.run(
      backend: ControllerBackend.grblHal,
      program: 'G1 X10 F1000\nG1 X20°\nG1 X30',
      (run) {
        run
          ..connect()
          ..request(const ProgramExecutionStartRequested());

        expect(
          run.state,
          isNot(
            anyOf(
              isA<ProgramExecutionStarting>(),
              isA<ProgramExecutionRunning>(),
            ),
          ),
        );
        expect(run.hasTask(UserTaskIds.programExecutionStartFailed), isTrue);
        expect(run.fedLines, isEmpty);
      },
    );
  });
}
