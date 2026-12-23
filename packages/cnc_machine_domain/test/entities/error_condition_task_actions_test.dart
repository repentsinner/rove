import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

const _blocking = ValidationError(
  lineIndex: 0,
  commandText: 'G1 X999',
  errorCode: -1,
  severity: ValidationSeverity.blocking,
  stage: ValidationStage.envelope,
);

const _warning = ValidationError(
  lineIndex: 0,
  commandText: 'G1 X1',
  errorCode: 1,
  severity: ValidationSeverity.warning,
  stage: ValidationStage.parser,
);

bool _offersDismiss(UserTask task) =>
    task.actions.any((action) => action.type == UserTaskActionType.dismiss);

/// A task that describes a standing condition its actions resolve is not
/// dismissible (§spec:user-tasks "Dismissal"). The factory states it once,
/// as [UserTask.dismissible].
void main() {
  final undismissibleTasks = {
    'alarm': UserTaskFactory.stateMachineAlarm(),
    'e-stop': UserTaskFactory.stateEStop(
      const SafetyEStop(recovery: EStopRecovery.reset),
    ),
    'tool change': UserTaskFactory.programExecutionToolChange(),
    'homing timeout': UserTaskFactory.homingTimeout(),
    'completion timeout': UserTaskFactory.executionCompletionTimeout(),
    'stale transport': UserTaskFactory.transportStale(),
    'envelope violation': UserTaskFactory.validationEnvelopeViolation(
      violations: const [_blocking],
    ),
    'blocking controller validation': UserTaskFactory.validationParserError(
      errors: const [_blocking],
    ),
  };

  for (final MapEntry(key: name, value: task) in undismissibleTasks.entries) {
    test('the $name task is not dismissible and offers no dismiss action', () {
      expect(task.dismissible, isFalse);
      expect(_offersDismiss(task), isFalse);
    });
  }

  test('an undismissible task cannot lead with a dismiss action', () {
    expect(
      () => UserTask(
        id: 'standing',
        type: UserTaskType.error,
        source: UserTaskSource.machineState,
        title: 'Standing',
        description: 'Description',
        defaultAction: dismissAction,
        dismissible: false,
      ),
      throwsA(isA<AssertionError>()),
    );
  });

  test('a task is dismissible unless its factory says otherwise', () {
    expect(UserTaskFactory.joggingSafetyBlocked().dismissible, isTrue);
  });

  test('controller validation with warnings only stays dismissible', () {
    final task = UserTaskFactory.validationParserError(
      errors: const [_warning],
    );

    expect(task.type, UserTaskType.warning);
    expect(task.dismissible, isTrue);
    expect(_offersDismiss(task), isTrue);
  });

  test('an error task that records an event stays dismissible', () {
    final task = UserTaskFactory.streamingError(
      lineIndex: 0,
      errorCode: 20,
      commandText: 'G5',
    );

    expect(task.type, UserTaskType.error);
    expect(_offersDismiss(task), isTrue);
  });
}
