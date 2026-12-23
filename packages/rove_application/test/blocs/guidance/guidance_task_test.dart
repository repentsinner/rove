import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

/// What the operator reads of a task, and what its actions do.
typedef _Shape = ({
  String id,
  UserTaskType type,
  UserTaskSource source,
  String title,
  String description,
  List<UserTaskAction> actions,
  bool dismissible,
});

/// Checks [task] field by field: a record compares its action list by
/// identity.
void _expectTask(UserTask? task, _Shape expected) {
  expect(task, isNotNull);
  expect(task!.id, expected.id);
  expect(task.type, expected.type);
  expect(task.source, expected.source);
  expect(task.title, expected.title);
  expect(task.description, expected.description);
  expect(task.actions, expected.actions);
  expect(task.dismissible, expected.dismissible);
}

const _unlock = UserTaskAction(
  id: 'unlock_alarm',
  label: r'Unlock ($X)',
  type: UserTaskActionType.machineCommand,
  command: UnlockCommand(),
);

void main() {
  // @spec §spec:guidance — each readiness rung raises at most one task,
  // decided from the rung alone with no cubit built.
  group('guidanceTask', () {
    final raised = <({String name, GuidanceState rung, _Shape expected})>[
      (
        name: 'no profile',
        rung: const GuidanceNeedsProfile(),
        expected: (
          id: 'session_needs_profile',
          type: UserTaskType.guidance,
          source: UserTaskSource.guidance,
          title: 'Create a Machine Profile',
          description:
              'A machine profile is required to connect to a CNC '
              'controller. Create one in Settings with your controller\'s '
              'WebSocket address.',
          actions: const [
            UserTaskAction(
              id: 'open_settings',
              label: 'Open Settings',
              type: UserTaskActionType.navigate,
            ),
          ],
          dismissible: true,
        ),
      ),
      (
        name: 'no active profile',
        rung: const GuidanceNeedsActiveProfile(),
        expected: (
          id: 'session_needs_active_profile',
          type: UserTaskType.guidance,
          source: UserTaskSource.guidance,
          title: 'Select a Profile',
          description:
              'Multiple profiles exist but none is active. '
              'Select a machine profile to continue.',
          actions: const [
            UserTaskAction(
              id: 'select_profile',
              label: 'Select Profile',
              type: UserTaskActionType.navigate,
            ),
          ],
          dismissible: true,
        ),
      ),
      (
        name: 'not connected, profile named',
        rung: const GuidanceNeedsConnection(profileName: 'Bench'),
        expected: (
          id: 'session_needs_connection',
          type: UserTaskType.guidance,
          source: UserTaskSource.guidance,
          title: 'Connect to Controller',
          description: 'Connect to "Bench" to continue.',
          actions: const [
            UserTaskAction(
              id: 'connect',
              label: 'Connect',
              type: UserTaskActionType.applicationAction,
              applicationActionId: ApplicationActionId.connect,
            ),
          ],
          dismissible: true,
        ),
      ),
      (
        name: 'not connected, profile not named',
        rung: const GuidanceNeedsConnection(),
        expected: (
          id: 'session_needs_connection',
          type: UserTaskType.guidance,
          source: UserTaskSource.guidance,
          title: 'Connect to Controller',
          description: 'Connect to the CNC controller to continue.',
          actions: const [
            UserTaskAction(
              id: 'connect',
              label: 'Connect',
              type: UserTaskActionType.applicationAction,
              applicationActionId: ApplicationActionId.connect,
            ),
          ],
          dismissible: true,
        ),
      ),
      (
        name: 'alarm that homing clears',
        rung: const GuidanceNeedsAlarmRecovery(alarmCode: 11),
        expected: (
          id: 'session_needs_alarm_recovery',
          type: UserTaskType.warning,
          source: UserTaskSource.guidance,
          title: 'Alarm Recovery Required',
          description:
              'Alarm 11: Homing Required. '
              'Clear the alarm before proceeding.',
          actions: const [homeAlarmAction],
          dismissible: true,
        ),
      ),
      (
        name: 'alarm that an unlock clears',
        rung: const GuidanceNeedsAlarmRecovery(alarmCode: 2),
        expected: (
          id: 'session_needs_alarm_recovery',
          type: UserTaskType.warning,
          source: UserTaskSource.guidance,
          title: 'Alarm Recovery Required',
          description:
              'Alarm 2: Soft Limit. '
              'Clear the alarm before proceeding.',
          actions: const [_unlock],
          dismissible: true,
        ),
      ),
      (
        name: 'alarm of unknown code',
        rung: const GuidanceNeedsAlarmRecovery(),
        expected: (
          id: 'session_needs_alarm_recovery',
          type: UserTaskType.warning,
          source: UserTaskSource.guidance,
          title: 'Alarm Recovery Required',
          description:
              'Machine is in alarm state. Clear the alarm before '
              'proceeding.',
          actions: const [homeAlarmAction, _unlock],
          dismissible: true,
        ),
      ),
      (
        name: 'no files',
        rung: const GuidanceNeedsFile(),
        expected: (
          id: 'session_needs_file',
          type: UserTaskType.guidance,
          source: UserTaskSource.guidance,
          title: 'Load a G-code File',
          description:
              'No G-code files are loaded. '
              'Add a file through the Explorer to proceed.',
          actions: const [openExplorerAction],
          dismissible: true,
        ),
      ),
      (
        name: 'no file selected',
        rung: const GuidanceNeedsFileSelection(),
        expected: (
          id: 'session_needs_file_selection',
          type: UserTaskType.guidance,
          source: UserTaskSource.guidance,
          title: 'Select a G-code File',
          description:
              'G-code files are loaded but none is selected. '
              'Select a file to prepare for machining.',
          actions: const [openExplorerAction],
          dismissible: true,
        ),
      ),
      (
        name: 'ready',
        rung: const GuidanceReady(),
        expected: (
          id: 'session_ready',
          type: UserTaskType.guidance,
          source: UserTaskSource.guidance,
          title: 'Ready to Cut',
          description: 'All preconditions met. Start the job when ready.',
          actions: const [
            UserTaskAction(
              id: 'start_job',
              label: 'Start Job',
              type: UserTaskActionType.applicationAction,
              applicationActionId: ApplicationActionId.startJob,
            ),
          ],
          dismissible: true,
        ),
      ),
    ];

    for (final c in raised) {
      test('${c.name} raises its task', () {
        _expectTask(guidanceTask(c.rung), c.expected);
      });
    }

    // Status only: the status bar, or another owner's task, says it.
    final silent = <({String name, GuidanceState rung})>[
      (
        name: 'connecting',
        rung: const GuidanceInitializing(
          profileName: 'Bench',
          isConnecting: true,
        ),
      ),
      (
        name: 'initializing',
        rung: const GuidanceInitializing(profileName: 'Bench'),
      ),
      (name: 'loading settings', rung: const GuidanceLoadingSettings()),
      (name: 'homing', rung: const GuidanceNeedsHoming()),
      (name: 'validating', rung: const GuidanceValidating()),
      (
        name: 'blocked on validation',
        rung: const GuidanceBlockedOnValidation(),
      ),
      (
        name: 'a feature driving the machine',
        rung: const GuidanceWaitingForIdle(isFeatureActive: true),
      ),
      (name: 'a restricted machine', rung: const GuidanceWaitingForIdle()),
      (name: 'an active job', rung: const GuidanceActiveJob()),
    ];

    for (final c in silent) {
      test('${c.name} raises no task', () {
        expect(guidanceTask(c.rung), isNull);
      });
    }
  });
}
