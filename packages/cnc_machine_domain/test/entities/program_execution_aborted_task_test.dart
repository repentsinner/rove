import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

/// §spec:linuxcnc-program-execution: the abort task cites the interpreter read
/// frontier (error location) and, once known at Idle, the resting line (halt
/// position). It states the resting line as the rest position — not a
/// resume-action claim (resume precision is deferred to §spec:resume-from-line).
void main() {
  group('UserTaskFactory.programExecutionAborted', () {
    test('cites the interpreter line and controller message', () {
      final task = UserTaskFactory.programExecutionAborted(
        sourceLine: 2019,
        controllerMessage: 'Requested tool 2 not found in the tool table',
      );

      expect(task.id, UserTaskIds.programExecutionAborted);
      expect(task.type, UserTaskType.error);
      expect(task.source, UserTaskSource.programExecution);
      expect(
        task.description,
        allOf(
          contains('Requested tool 2 not found in the tool table'),
          contains('line 2019'),
          contains('interpreter'),
        ),
      );
    });

    test('cites the resting line as the rest position when known', () {
      final task = UserTaskFactory.programExecutionAborted(
        sourceLine: 2019,
        restLine: 1015,
        controllerMessage: 'Requested tool 2 not found in the tool table',
      );

      expect(
        task.description,
        allOf(
          // interpreter fault (error location)
          contains('line 2019'),
          // resting line (halt position)
          contains('came to rest at line 1015'),
        ),
      );
    });

    test('states rest as a position, not a resume action', () {
      final task = UserTaskFactory.programExecutionAborted(
        sourceLine: 2019,
        restLine: 1015,
        controllerMessage: 'fault',
      );

      // The resume action is deferred to §spec:resume-from-line.
      expect(task.description, isNot(contains('resume from')));
      expect(task.description.toLowerCase(), isNot(contains('resume from')));
    });

    test('payload carries the interpreter line, rest line, and message', () {
      final task = UserTaskFactory.programExecutionAborted(
        sourceLine: 2019,
        restLine: 1015,
        controllerMessage: 'fault',
      );

      expect(
        task.payload,
        const ProgramHaltPayload(
          // The interpreter read frontier (error location).
          sourceLine: 2019,
          // The executing line at rest (halt/resume position).
          restLine: 1015,
          controllerMessage: 'fault',
        ),
      );
    });

    test('omits the rest clause when the resting line is unknown', () {
      final task = UserTaskFactory.programExecutionAborted(
        sourceLine: 2019,
        controllerMessage: 'fault',
      );

      expect(task.description, isNot(contains('came to rest')));
      expect((task.payload! as ProgramHaltPayload).restLine, isNull);
    });

    test('omits the interpreter clause when its value is null', () {
      final task = UserTaskFactory.programExecutionAborted(sourceLine: null);

      expect(task.description, isNot(contains('line')));
      expect(task.payload, isNull);
    });
  });
}
