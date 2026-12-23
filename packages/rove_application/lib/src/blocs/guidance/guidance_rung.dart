import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    show
        ActivityExecuting,
        ActivityHolding,
        ActivityHoming,
        ActivityJogging,
        ActivityToolChanging,
        AlarmCode,
        AlarmPayload,
        ApplicationActionId,
        MachineProfile,
        SafetyAlarm,
        SystemLifecycleOperational,
        UserTask,
        UserTaskAction,
        UserTaskActionType,
        UserTaskFactory,
        UserTaskIds,
        openExplorerAction;
import 'package:rove_domain/rove_domain.dart' show ProgramExecutionPolicy;

import '../file_management/file_management_state.dart';
import '../pre_run_validation/pre_run_validation_state.dart';
import '../system_lifecycle/system_lifecycle_state.dart';
import 'guidance_state.dart';

/// Returns the session readiness rung (§spec:guidance).
///
/// Checks the preconditions top to bottom: a profile exists
/// ([hasProfiles]) and one is active ([activeProfile]), the controller is
/// connected and free to run ([lifecycleState]), a program is loaded and
/// selected ([files]), and the validation verdict covers that program
/// ([validation]). Returns the first rung that does not hold, or
/// [GuidanceReady] when all do.
GuidanceState guidanceRung({
  required MachineProfile? activeProfile,
  required bool hasProfiles,
  required SystemLifecycleState lifecycleState,
  required FileManagementState files,
  required PreRunValidationState validation,
}) {
  // Rungs 1–2: Profile preconditions. Profiles not yet loaded read as
  // none.
  if (activeProfile == null) {
    return !hasProfiles
        ? const GuidanceNeedsProfile()
        : const GuidanceNeedsActiveProfile();
  }

  // Rungs 3–7: Connection and machine state.
  final lifecycle = lifecycleState.lifecycle;
  final profileName = activeProfile.name;

  switch (lifecycle.phase) {
    case .disconnected:
      return GuidanceNeedsConnection(profileName: profileName);

    case .connecting:
      return GuidanceInitializing(profileName: profileName, isConnecting: true);
    case .initializing:
      return GuidanceInitializing(profileName: profileName);

    case .operational:
      // Check machine mode within operational.
      final operational = lifecycle as SystemLifecycleOperational;

      if (operational.safetyState is SafetyAlarm) {
        return GuidanceNeedsAlarmRecovery(alarmCode: operational.alarmCode);
      }

      if (operational.activityState is ActivityHoming) {
        return const GuidanceNeedsHoming();
      }

      // Jogging — a feature is actively driving but not a job.
      // Block session readiness: operator must finish current operation.
      if (operational.activityState is ActivityJogging) {
        return const GuidanceWaitingForIdle(isFeatureActive: true);
      }

      // Door, Sleep, Waiting — restricted but not alarm/home.
      if (operational.modeClassification == .restricted) {
        return const GuidanceWaitingForIdle();
      }
  }

  // Rungs 8–9: File preconditions.
  if (files.isEmpty) {
    return const GuidanceNeedsFile();
  }
  if (!files.hasSelection) {
    return const GuidanceNeedsFileSelection();
  }

  // Validation gates Ready but is not an operator rung (§spec:guidance):
  // it runs autonomously on program selection. Hold below Ready while it
  // runs (transient) or when it found blocking findings (the independent
  // validation error task owns the operator's action). §spec:program-execution
  // enforces the start gate; the ladder only reflects it.
  // A verdict for another program, or none for a program that could not
  // be read, blocks as the start gate does; the unreadable program has
  // its own validation task.
  if (validation is PreRunValidationRunning ||
      validation is PreRunValidationReading) {
    return const GuidanceValidating();
  }
  // The file state shows the selection its repository holds, the one
  // the start gate reads, so the rung above and this one name one
  // program.
  if (!ProgramExecutionPolicy.verdictCoversSelection(
        selectedProgram: files.selectedFile,
        validatedProgram: validation.program,
      ) ||
      validation.startBlocked) {
    return const GuidanceBlockedOnValidation();
  }

  // Rung 10: Active job — the terminal success state.
  // The ladder evaluated all preconditions; the machine is now executing
  // the job the user prepared. This is the outcome the ladder builds toward.
  // Only .operational falls through the switch without returning.
  final activity = lifecycle.activityState;
  if (activity is ActivityExecuting ||
      activity is ActivityHolding ||
      activity is ActivityToolChanging) {
    return const GuidanceActiveJob();
  }

  // The start gate refuses a program while the controller owes its
  // configuration (§spec:system-lifecycle), so the ladder stops short
  // of ready and says the settings are loading.
  if (lifecycleState.initializationOwed) {
    return const GuidanceLoadingSettings();
  }

  return const GuidanceReady();
}

/// Returns the task [rung] raises, or null for a rung that raises none
/// (§spec:guidance).
///
/// A rung the operator can act on raises one task that names the action.
/// A rung that passes without the operator, or whose condition another
/// owner's task already states, raises none: the status bar shows it.
UserTask? guidanceTask(GuidanceState rung) {
  return switch (rung) {
    GuidanceNeedsProfile() => UserTask(
      id: UserTaskIds.sessionNeedsProfile,
      type: .guidance,
      source: .guidance,
      title: 'Create a Machine Profile',
      description:
          'A machine profile is required to connect to a CNC controller. '
          'Create one in Settings with your controller\'s WebSocket address.',
      defaultAction: const UserTaskAction(
        id: 'open_settings',
        label: 'Open Settings',
        type: UserTaskActionType.navigate,
      ),
    ),
    GuidanceNeedsActiveProfile() => UserTask(
      id: UserTaskIds.sessionNeedsActiveProfile,
      type: .guidance,
      source: .guidance,
      title: 'Select a Profile',
      description:
          'Multiple profiles exist but none is active. '
          'Select a machine profile to continue.',
      defaultAction: const UserTaskAction(
        id: 'select_profile',
        label: 'Select Profile',
        type: UserTaskActionType.navigate,
      ),
    ),
    GuidanceNeedsConnection(:final profileName) => UserTask(
      id: UserTaskIds.sessionNeedsConnection,
      type: .guidance,
      source: .guidance,
      title: 'Connect to Controller',
      description: profileName != null
          ? 'Connect to "$profileName" to continue.'
          : 'Connect to the CNC controller to continue.',
      defaultAction: const UserTaskAction(
        id: 'connect',
        label: 'Connect',
        type: UserTaskActionType.applicationAction,
        applicationActionId: ApplicationActionId.connect,
      ),
    ),
    // Initializing/connecting is transient status, not an actionable task.
    // The status bar shows connection state; no UserTask needed.
    GuidanceInitializing() => null,
    // Settings load without the operator — status only. While the
    // controller cannot give them, the initialization's task says why.
    GuidanceLoadingSettings() => null,
    GuidanceNeedsAlarmRecovery(:final alarmCode) => _alarmRecoveryTask(
      alarmCode,
    ),
    // Homing is non-actionable — status bar only.
    GuidanceNeedsHoming() => null,
    // Validation runs autonomously — status bar only, no operator task.
    GuidanceValidating() => null,
    // Blocking validation defers to the error-category validation task
    // (§spec:pre-run-validation); guidance emits no duplicate task.
    GuidanceBlockedOnValidation() => null,
    // Feature-active jogging is non-actionable — status bar only.
    GuidanceWaitingForIdle(isFeatureActive: true) => null,
    // Restricted states (Door, Sleep, etc.) are handled by dedicated
    // machine state cubits — no duplicate UserTask needed here.
    GuidanceWaitingForIdle() => null,
    GuidanceNeedsFile() => UserTask(
      id: UserTaskIds.sessionNeedsFile,
      type: .guidance,
      source: .guidance,
      title: 'Load a G-code File',
      description:
          'No G-code files are loaded. '
          'Add a file through the Explorer to proceed.',
      defaultAction: openExplorerAction,
    ),
    GuidanceNeedsFileSelection() => UserTask(
      id: UserTaskIds.sessionNeedsFileSelection,
      type: .guidance,
      source: .guidance,
      title: 'Select a G-code File',
      description:
          'G-code files are loaded but none is selected. '
          'Select a file to prepare for machining.',
      defaultAction: openExplorerAction,
    ),
    GuidanceActiveJob() => null,
    GuidanceReady() => UserTask(
      id: UserTaskIds.sessionReady,
      type: .guidance,
      source: .guidance,
      title: 'Ready to Cut',
      description: 'All preconditions met. Start the job when ready.',
      defaultAction: const UserTaskAction(
        id: 'start_job',
        label: 'Start Job',
        type: UserTaskActionType.applicationAction,
        applicationActionId: ApplicationActionId.startJob,
      ),
    ),
  };
}

/// Build alarm recovery UserTask with code-aware actions.
///
/// Offers the actions every alarm task offers
/// ([UserTaskFactory.alarmRecoveryActions]): homing for homing-required
/// codes, unlock for recoverable ones, and both when the code is unknown.
UserTask _alarmRecoveryTask(int? alarmCodeInt) {
  final alarmCode = alarmCodeInt != null
      ? AlarmCode.fromCode(alarmCodeInt)
      : null;

  final description = alarmCode != null
      ? 'Alarm ${alarmCode.code}: ${alarmCode.displayName}. '
            'Clear the alarm before proceeding.'
      : 'Machine is in alarm state. Clear the alarm before proceeding.';

  final actions = UserTaskFactory.alarmRecoveryActions(alarmCode);

  return UserTask(
    id: UserTaskIds.sessionNeedsAlarmRecovery,
    type: .warning,
    source: .guidance,
    title: 'Alarm Recovery Required',
    description: description,
    payload: alarmCodeInt != null
        ? AlarmPayload(alarmCode: alarmCodeInt)
        : null,
    defaultAction: actions.first,
    additionalActions: actions.skip(1).toList(),
  );
}
