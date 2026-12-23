import 'package:rove_domain/rove_domain.dart';

import 'program_execution_bloc.dart';

/// The journal subject of every run outcome. The next run's start closes
/// the last one's.
const runOutcomeSubject = EventSubject(EventKind.runOutcome);

/// The task id every run outcome that asks for attention carries.
const runOutcomeTaskId = 'run_outcome';

/// How the run that [ended] in ended, as an event (§spec:derived-state,
/// run outcomes), or null when [ended] is no outcome.
///
/// The event states the program, how the run ended and the line reached
/// when the app observed it. It states no duration: the app cannot yet
/// show that one link carried the whole run, and a duration across a gap
/// is a value it never measured. A run that did not complete asks for
/// attention. An e-stop or a machine off that [abortReported] says an abort
/// task already reports, as a controller-paced run's does, goes to History
/// alone, so the operator does not acknowledge one stop twice.
OperatorEvent? runOutcomeOf(
  ProgramExecutionState ended, {
  bool abortReported = false,
}) => switch (ended) {
  ProgramExecutionCompleted(:final programFile) => _outcome(
    'Completed ${programFile.filename}',
  ),
  ProgramExecutionStopped(:final programFile, :final lineReached) => _outcome(
    'Stopped ${programFile?.filename ?? 'the program'}'
    '${_atLine(lineReached)}',
    line: lineReached,
    task: (type: UserTaskType.info, title: 'Run Stopped'),
  ),
  ProgramExecutionError(
    :final programFile,
    eStopped: true,
    :final lineReached,
  ) =>
    _outcome(
      'Ended ${programFile.filename} on an emergency stop'
      '${_atLine(lineReached)}',
      line: lineReached,
      task: abortReported
          ? null
          : (type: UserTaskType.error, title: 'Run Ended on E-stop'),
      deliver: !abortReported,
    ),
  ProgramExecutionError(
    :final programFile,
    machineOff: true,
    :final lineReached,
  ) =>
    _outcome(
      'Ended ${programFile.filename} when the machine turned off'
      '${_atLine(lineReached)}',
      line: lineReached,
      task: abortReported
          ? null
          : (type: UserTaskType.error, title: 'Run Ended: Machine Off'),
      deliver: !abortReported,
    ),
  ProgramExecutionError(
    :final programFile,
    :final alarmCode,
    :final lineReached,
  ) =>
    _outcome(
      'Failed ${programFile.filename}: '
      '${alarmCode != null ? 'alarm $alarmCode' : 'the controller aborted it'}'
      '${_atLine(lineReached)}',
      line: lineReached,
      task: (type: UserTaskType.error, title: 'Run Failed'),
    ),
  ProgramExecutionInterrupted(:final programFile, :final lineReached) =>
    _outcome(
      'Interrupted ${programFile.filename} when its link closed'
      '${_atLine(lineReached)}',
      line: lineReached,
      task: (type: UserTaskType.error, title: 'Run Interrupted'),
    ),
  _ => null,
};

/// The line [lineReached] (0-based) names, as the panel numbers lines.
String _atLine(int? lineReached) =>
    lineReached == null ? '' : ' at line ${lineReached + 1}';

OperatorEvent _outcome(
  String summary, {
  int? line,
  ({UserTaskType type, String title})? task,
  bool deliver = true,
}) => OperatorEvent(
  subject: runOutcomeSubject,
  source: UserTaskSource.programExecution,
  summary: summary,
  attention: task == null
      ? null
      : UserTask(
          id: runOutcomeTaskId,
          type: task.type,
          source: UserTaskSource.programExecution,
          title: task.title,
          description: '$summary. Start runs the program from the top.',
          defaultAction: dismissAction,
          additionalActions: [if (line != null) showLineAction(line)],
        ),
  deliver: deliver,
);
