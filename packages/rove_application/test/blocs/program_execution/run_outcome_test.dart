import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

void main() {
  final part = GCodeFile(filename: 'part.ngc', content: 'G0 X0');
  final start = DateTime(2026, 1, 1, 12);

  // @spec §spec:derived-state — how a run ended is an event: it states the
  // program, how the run ended and the line reached when observed, and a
  // run that did not complete asks for attention.
  group('runOutcomeOf', () {
    test('a completed run asks nothing, and a toast delivers it', () {
      final outcome = runOutcomeOf(
        ProgramExecutionCompleted(
          programFile: part,
          totalCommands: 3,
          startTime: start,
          completionTime: start.add(const Duration(minutes: 1)),
          executionDuration: const Duration(minutes: 1),
        ),
      )!;

      expect(outcome.summary, 'Completed part.ngc');
      expect(outcome.needsAttention, isFalse);
      expect(outcome.deliver, isTrue);
      expect(outcome.subject, runOutcomeSubject);
    });

    test('a stopped run names the line it stopped at, one-based', () {
      final outcome = runOutcomeOf(
        ProgramExecutionStopped(
          programFile: part,
          elapsedTime: const Duration(seconds: 30),
          lineReached: 19,
        ),
      )!;

      expect(outcome.summary, 'Stopped part.ngc at line 20');
      expect(outcome.attention?.type, UserTaskType.info);
    });

    test('a failed run names the alarm and asks for attention', () {
      final outcome = runOutcomeOf(
        ProgramExecutionError(
          programFile: part,
          alarmCode: 2,
          lineReached: 4,
          startTime: start,
        ),
      )!;

      expect(outcome.summary, 'Failed part.ngc: alarm 2 at line 5');
      expect(outcome.attention?.type, UserTaskType.error);
    });

    final eStopped = ProgramExecutionError(
      programFile: part,
      eStopped: true,
      lineReached: 4,
      startTime: start,
    );

    test('an e-stop outcome asks for attention on its own', () {
      final outcome = runOutcomeOf(eStopped)!;

      expect(outcome.summary, contains('emergency stop'));
      expect(outcome.attention?.type, UserTaskType.error);
    });

    test('an e-stop outcome an abort task already reports goes to History '
        'alone', () {
      final outcome = runOutcomeOf(eStopped, abortReported: true)!;

      expect(outcome.summary, contains('emergency stop'));
      expect(outcome.needsAttention, isFalse);
    });

    final machineOff = ProgramExecutionError(
      programFile: part,
      machineOff: true,
      lineReached: 4,
      startTime: start,
    );

    test('a run the machine turning off ended says so, not that it '
        'failed', () {
      final outcome = runOutcomeOf(machineOff)!;

      expect(
        outcome.summary,
        'Ended part.ngc when the machine turned off at line 5',
      );
      expect(outcome.attention?.title, 'Run Ended: Machine Off');
      expect(outcome.attention?.type, UserTaskType.error);
    });

    test('a machine-off outcome an abort task already reports goes to '
        'History alone', () {
      final outcome = runOutcomeOf(machineOff, abortReported: true)!;

      expect(outcome.summary, contains('machine turned off'));
      expect(outcome.needsAttention, isFalse);
    });

    test('an interrupted run says its link closed', () {
      final outcome = runOutcomeOf(
        ProgramExecutionInterrupted(
          programFile: part,
          elapsedTime: const Duration(seconds: 10),
        ),
      )!;

      expect(outcome.summary, 'Interrupted part.ngc when its link closed');
      expect(outcome.attention?.type, UserTaskType.error);
    });

    test('states no duration it cannot show one link observed', () {
      final outcome = runOutcomeOf(
        ProgramExecutionStopped(
          programFile: part,
          elapsedTime: const Duration(minutes: 7),
        ),
      )!;

      expect(outcome.summary, isNot(contains('7')));
    });

    // @spec §spec:user-tasks — an event task offers its next step as an
    // action where one exists.
    test('an outcome that names a line offers to show it', () {
      final outcome = runOutcomeOf(
        ProgramExecutionStopped(
          programFile: part,
          elapsedTime: const Duration(seconds: 30),
          lineReached: 19,
        ),
      )!;

      final show = outcome.attention!.actions.singleWhere(
        (action) => action.applicationActionId == ApplicationActionId.showLine,
      );
      expect(show.programLine, 19);
    });

    test('an outcome with no line offers nothing to show', () {
      final outcome = runOutcomeOf(
        ProgramExecutionInterrupted(
          programFile: part,
          elapsedTime: const Duration(seconds: 10),
        ),
      )!;

      expect(
        outcome.attention!.actions.map((action) => action.applicationActionId),
        isNot(contains(ApplicationActionId.showLine)),
      );
    });

    test('a run in progress has no outcome', () {
      expect(runOutcomeOf(const ProgramExecutionIdle()), isNull);
    });
  });
}
