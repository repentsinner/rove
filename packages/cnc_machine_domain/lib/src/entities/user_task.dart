import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

import '../value_objects/validation_report.dart';
import 'alarm_code.dart';
import 'machine_command.dart';
import 'machine_state.dart';
import 'user_task_payload.dart';

/// Represents a user task detected in any subsystem.
///
/// Every UserTask has a [defaultAction] — omitting it is a compile error.
/// Additional recovery options go in [additionalActions].
@immutable
class UserTask extends Equatable {
  /// Unique identifier for this task
  final String id;

  /// Type of the task
  final UserTaskType type;

  /// Source subsystem that reported the task
  final UserTaskSource source;

  /// Brief title describing the task
  final String title;

  /// Detailed description of the task and potential resolution
  final String description;

  /// The structured data this task carries beside its text, or null for
  /// a task whose text is the whole account
  /// (§spec:closed-set-value-typing).
  final UserTaskPayload? payload;

  /// Primary action to resolve this task. Always present.
  final UserTaskAction defaultAction;

  /// Secondary actions (alternative recovery paths).
  final List<UserTaskAction> additionalActions;

  /// Whether the operator may dismiss this task.
  ///
  /// False for a task that describes a standing condition its actions
  /// resolve: an alarm, a tool-change prompt (§spec:user-tasks). The
  /// factory states it once; the repository and the panel both read it.
  final bool dismissible;

  /// When this task was first reported to the repository.
  ///
  /// Set by [UserTasksRepository] on first report — callers should not
  /// supply it. Null only before the repository stamps it. It takes no
  /// part in equality: two tasks are equal when their id and content are,
  /// so the same task derived again equals the one the repository holds.
  final DateTime? createdAt;

  /// How many times the event this task reports has happened, unacknowledged,
  /// since the event that last closed it: repeats coalesce into one task
  /// (§spec:user-tasks). One for a condition task.
  final int occurrences;

  UserTask({
    required this.id,
    required this.type,
    required this.source,
    required this.title,
    required this.description,
    required this.defaultAction,
    this.payload,
    List<UserTaskAction> additionalActions = const [],
    this.dismissible = true,
    this.createdAt,
    this.occurrences = 1,
  }) : assert(
         dismissible || defaultAction.type != UserTaskActionType.dismiss,
         'an undismissible task needs a default action that resolves it',
       ),
       additionalActions = List.unmodifiable(additionalActions);

  /// All actions: [defaultAction] followed by [additionalActions].
  List<UserTaskAction> get actions => [defaultAction, ...additionalActions];

  /// Create a copy with updated fields
  UserTask copyWith({
    String? id,
    UserTaskType? type,
    UserTaskSource? source,
    String? title,
    String? description,
    UserTaskPayload? payload,
    UserTaskAction? defaultAction,
    List<UserTaskAction>? additionalActions,
    bool? dismissible,
    DateTime? createdAt,
    int? occurrences,
  }) {
    return UserTask(
      id: id ?? this.id,
      type: type ?? this.type,
      source: source ?? this.source,
      title: title ?? this.title,
      description: description ?? this.description,
      payload: payload ?? this.payload,
      defaultAction: defaultAction ?? this.defaultAction,
      additionalActions: additionalActions ?? this.additionalActions,
      dismissible: dismissible ?? this.dismissible,
      createdAt: createdAt ?? this.createdAt,
      occurrences: occurrences ?? this.occurrences,
    );
  }

  @override
  List<Object?> get props => [
    id,
    type,
    source,
    title,
    description,
    payload,
    defaultAction,
    additionalActions,
    dismissible,
    occurrences,
  ];

  @override
  String toString() {
    return 'UserTask{id: $id, type: $type, source: ${source.displayName}, title: $title}';
  }
}

/// The Tasks panel's order: by type (errors first), then oldest first, then
/// by id, so the order is total and stable across recomputes.
int compareUserTasks(UserTask a, UserTask b) {
  final typeComparison = a.type.index.compareTo(b.type.index);
  if (typeComparison != 0) return typeComparison;

  final aTime = a.createdAt;
  final bTime = b.createdAt;
  if (aTime != null && bTime != null) {
    final timeComparison = aTime.compareTo(bTime);
    if (timeComparison != 0) return timeComparison;
  }

  return a.id.compareTo(b.id);
}

/// Types of user tasks supported by the system.
///
/// Sort order: [error] > [warning] > [guidance] > [info]. No priority
/// field — the enum declaration order is the sort key.
enum UserTaskType {
  error('Error'),
  warning('Warning'),
  guidance('Guidance'),
  info('Info');

  const UserTaskType(this.displayName);

  /// Display name for the severity level
  final String displayName;
}

/// Source subsystems that can report user tasks
enum UserTaskSource {
  /// The link's event tasks: a failed connect or a lost link.
  cncConnection('CNC Connection'),

  /// The link's condition tasks, such as stale status reports.
  cncCommunication('CNC Communication'),
  machineState('Machine State'),
  machineInitialization('Machine Initialization'),
  profileManager('Profile Manager'),
  fileManager('File Manager'),
  jogging('Jogging'),
  homing('Homing'),
  programExecution('Program Execution'),
  programValidation('Program Validation'),
  guidance('Guidance'),
  sanityCheck('Sanity Check'),
  routes('Routes'),
  workbench('Workbench');

  const UserTaskSource(this.displayName);

  /// Display name for the source subsystem
  final String displayName;

  @override
  String toString() => displayName;
}

/// Predefined user task IDs for common issues
class UserTaskIds {
  static const String communicationDisconnected = 'communication_disconnected';
  static const String communicationConnectionError =
      'communication_connection_error';

  static const String fileManagerInvalidGcode = 'file_manager_invalid_gcode';
  static const String fileManagerFileSelectionFailed =
      'file_manager_file_selection_failed';
  static const String fileManagerOperationFailed =
      'file_manager_operation_failed';

  /// Returns the ID of the failure task for the file-manager [operation].
  /// Each operation has its own ID, so a retry clears its own failure and
  /// leaves the failure of another operation in place.
  static String fileManagerOperationFailedFor(String operation) =>
      _operationFailedFor(fileManagerOperationFailed, operation);

  static const String profileOperationFailed = 'profile_operation_failed';

  /// Returns the ID of the failure task for the profile [operation], one
  /// ID per operation as for [fileManagerOperationFailedFor].
  static String profileOperationFailedFor(String operation) =>
      _operationFailedFor(profileOperationFailed, operation);

  /// Returns the ID of the failure task for [operation] under [prefix].
  static String _operationFailedFor(String prefix, String operation) =>
      '${prefix}_${operation.replaceAll(' ', '_')}';

  static const String stateMachineAlarm = 'state_machine_alarm';
  static const String stateEStop = 'state_estop';
  static const String machineStatePendantMode = 'machine_state_pendant_mode';
  static const String machineStateInchReports = 'machine_state_inch_reports';

  static const String joggingSafetyBlocked = 'jogging_safety_blocked';
  static const String joggingDiscreteOperationFailed =
      'jogging_discrete_operation_failed';
  static const String joggingContinuousOperationFailed =
      'jogging_continuous_operation_failed';
  static const String joggingHomingFailed = 'jogging_homing_failed';

  static const String programExecutionStartFailed =
      'program_execution_start_failed';
  static const String programExecutionPauseFailed =
      'program_execution_pause_failed';
  static const String programExecutionResumeFailed =
      'program_execution_resume_failed';
  static const String programExecutionStopFailed =
      'program_execution_stop_failed';
  static const String programExecutionStopUnconfirmed =
      'program_execution_stop_unconfirmed';
  static const String programExecutionInvalidState =
      'program_execution_invalid_state';
  static const String programExecutionAlarmGated =
      'program_execution_alarm_gated';
  static const String programExecutionConfigurationOwed =
      'program_execution_configuration_owed';
  static const String programExecutionInchReports =
      'program_execution_inch_reports';
  static const String programExecutionAborted = 'program_execution_aborted';

  static const String transportStale = 'transport_stale';
  static const String executionCompletionTimeout =
      'execution_completion_timeout';
  static const String homingTimeout = 'homing_timeout';

  // Session readiness ladder task IDs
  static const String sessionNeedsProfile = 'session_needs_profile';
  static const String sessionNeedsActiveProfile =
      'session_needs_active_profile';
  static const String sessionNeedsConnection = 'session_needs_connection';
  static const String sessionInitializing = 'session_initializing';
  static const String sessionNeedsAlarmRecovery =
      'session_needs_alarm_recovery';
  static const String sessionNeedsHoming = 'session_needs_homing';
  static const String sessionWaitingForIdle = 'session_waiting_for_idle';
  static const String sessionNeedsFile = 'session_needs_file';
  static const String sessionNeedsFileSelection =
      'session_needs_file_selection';
  static const String sessionNeedsValidation = 'session_needs_validation';
  static const String sessionReady = 'session_ready';

  // Streaming error UserTask IDs — one per error, keyed by line index
  static String streamingError(int lineIndex) =>
      'streaming_error_line_$lineIndex';

  // Validation UserTask IDs
  static const String validationEnvelopeViolation =
      'validation_envelope_violation';
  static const String validationParserError = 'validation_parser_error';
  static const String validationRefusedCharacters =
      'validation_refused_characters';
  static const String validationProgramUnreadable =
      'validation_program_unreadable';
  static const String validationServiceOutdated = 'validation_service_outdated';
  static const String validationImplicitState = 'validation_implicit_state';
  static const String validationImplicitStateConflict =
      'validation_implicit_state_conflict';

  // Tool change during execution
  static const String programExecutionToolChange =
      'program_execution_tool_change';

  // Probe settings
  static const String probeSettingsAutonomousMode =
      'probe_settings_autonomous_mode';

  // Connect-time sanity checks
  static const String sanityG92Offset = 'sanity_g92_offset';
  static const String sanityTloWithoutTool = 'sanity_tlo_without_tool';
  static const String sanityToolChangePosition = 'sanity_tool_change_position';
  static const String sanityMachineUnitsUnknown =
      'sanity_machine_units_unknown';

  // Tool length sensor configuration
  static const String tlsPositionMissing = 'tls_position_missing';
  static const String tlsG593ImportAvailable = 'tls_g593_import_available';

  // G-code program lint
  static const String programLintG92Usage = 'program_lint_g92_usage';
}

/// Action that can be performed to address a user task
@immutable
class UserTaskAction extends Equatable {
  /// Unique identifier for the action type
  final String id;

  /// Display label for the action button
  final String label;

  /// Type of action to perform
  final UserTaskActionType type;

  /// Machine command for [UserTaskActionType.machineCommand] actions.
  ///
  /// Required when [type] is [UserTaskActionType.machineCommand].
  /// Must be null for all other action types — carrying a command on an
  /// [applicationAction] would allow a generic handler to bypass the
  /// application-layer coordination that the action requires.
  final MachineCommand? command;

  /// Application action identifier for [UserTaskActionType.applicationAction].
  ///
  /// Required when [type] is [UserTaskActionType.applicationAction].
  /// The UI handler switches exhaustively on this enum to dispatch
  /// the correct BLoC event. Must be null for all other action types.
  final ApplicationActionId? applicationActionId;

  /// Icon to display on the button
  /// The program line, 0-based, a [ApplicationActionId.showLine] action
  /// reveals. Null for every other action.
  final int? programLine;

  final String? icon;

  const UserTaskAction({
    required this.id,
    required this.label,
    required this.type,
    this.command,
    this.applicationActionId,
    this.icon,
    this.programLine,
  }) : assert(
         !(type == UserTaskActionType.machineCommand && command == null),
         'machineCommand actions must provide a command',
       ),
       assert(
         !(type == UserTaskActionType.applicationAction && command != null),
         'applicationAction must not carry a command — route through BLoC',
       ),
       assert(
         !(type == UserTaskActionType.applicationAction &&
             applicationActionId == null),
         'applicationAction must provide an applicationActionId',
       ),
       assert(
         !(type != UserTaskActionType.applicationAction &&
             applicationActionId != null),
         'applicationActionId is only valid for applicationAction type',
       );

  @override
  List<Object?> get props => [
    id,
    label,
    type,
    command,
    applicationActionId,
    icon,
    programLine,
  ];
}

/// Types of actions that can be performed to resolve user tasks
enum UserTaskActionType {
  /// Send a machine command (like homing, reset, etc.)
  ///
  /// The UI handler sends [UserTaskAction.command] directly via
  /// [CommunicationService]. Use only for fire-and-forget commands
  /// that require no application-layer state coordination.
  machineCommand,

  /// Route through application-layer logic (BLoC event dispatch).
  ///
  /// The UI handler switches exhaustively on [ApplicationActionId]
  /// to determine which BLoC event to dispatch. The action must NOT
  /// carry a [command] — constructor assertions enforce this.
  applicationAction,

  /// Navigate to a specific UI panel
  navigate,

  /// Dismiss the user task
  dismiss,
}

/// Identifiers for [UserTaskActionType.applicationAction] actions.
///
/// The UI handler switches exhaustively on this enum. Adding a new value
/// without handling it is a compile error.
enum ApplicationActionId {
  /// Confirm M6 tool change — dispatches [ProgramExecutionToolChangeConfirmed]
  /// to the BLoC, which clears the UserTask, transitions state, and resumes
  /// streaming.
  resumeToolChange,

  /// Trigger connection to the active profile.
  connect,

  /// Start program execution.
  startJob,

  /// Clear G92 offset — sends G92.1 then re-queries $# so the sanity
  /// check service sees the zeroed register and clears the UserTask.
  clearG92Offset,

  /// Bring the machine to its operable state, clearing a software e-stop
  /// first (§spec:machine-enable-power-control).
  enableMachine,

  /// Request homing through the homing workflow, which decides whether
  /// homing may run and follows the cycle (§spec:homing).
  homeMachine,

  /// Reveal a line of the selected program in the G-code overlay, the line
  /// the action's [UserTaskAction.programLine] names (§spec:user-tasks).
  showLine,
}

/// Clears an alarm by homing, through the homing workflow (§spec:homing).
const homeAlarmAction = UserTaskAction(
  id: 'home_alarm',
  label: r'Home ($H)',
  type: UserTaskActionType.applicationAction,
  applicationActionId: ApplicationActionId.homeMachine,
);

/// Common dismiss action for transient tasks.
const dismissAction = UserTaskAction(
  id: 'dismiss',
  label: 'Dismiss',
  type: UserTaskActionType.dismiss,
);

/// Reveals [line] (0-based) of the selected program in the G-code overlay:
/// the next step of a task that names a line (§spec:user-tasks).
UserTaskAction showLineAction(int line) => UserTaskAction(
  id: 'show_line',
  label: 'Show line',
  type: UserTaskActionType.applicationAction,
  applicationActionId: ApplicationActionId.showLine,
  programLine: line,
);

/// Opens the explorer, where the operator loads or selects a program.
///
/// The action of a task whose condition only another program resolves.
const openExplorerAction = UserTaskAction(
  id: 'open_files_and_jobs',
  label: 'Open Explorer',
  type: UserTaskActionType.navigate,
);

/// Common reconnect action for connection errors.
const reconnectAction = UserTaskAction(
  id: 'reconnect',
  label: 'Reconnect',
  type: UserTaskActionType.applicationAction,
  applicationActionId: ApplicationActionId.connect,
);

/// Common reset action for controller errors.
const resetAction = UserTaskAction(
  id: 'reset_controller',
  label: 'Reset',
  type: UserTaskActionType.machineCommand,
  command: SoftResetCommand(),
);

/// Factory methods for creating common user tasks
class UserTaskFactory {
  /// Create a machine alarm required task with code-aware recovery actions.
  ///
  /// [code] is the number the controller reported. When the table knows
  /// it, the task offers only the action valid for that code: Home ($H)
  /// for homing-required codes, Unlock ($X) for recoverable codes. When
  /// [code] is null or unknown, both actions appear.
  static UserTask stateMachineAlarm({int? code}) {
    final known = code != null ? AlarmCode.fromCode(code) : null;
    final alarmCode = known == AlarmCode.unknown ? null : known;
    final description = code != null
        ? 'Alarm $code: ${(known ?? AlarmCode.unknown).displayName}. '
              'Check safety systems and clear alarms before continuing.'
        : 'Machine is in alarm state. '
              'Check safety systems and clear alarms before continuing.';
    final actions = alarmRecoveryActions(alarmCode);
    return UserTask(
      id: UserTaskIds.stateMachineAlarm,
      type: .warning,
      source: .machineState,
      title: 'Alarm Condition',
      description: description,
      payload: code != null ? AlarmPayload(alarmCode: code) : null,
      defaultAction: actions.first,
      additionalActions: actions.skip(1).toList(),
      dismissible: false,
    );
  }

  /// Creates the e-stop task for [eStop].
  ///
  /// Neither an unlock nor homing clears an e-stop, so the task offers
  /// neither. Its default action is the [SafetyEStop.recovery] the backend
  /// names (§spec:code-aware-recovery). The task asks the operator to
  /// release the switch only when the controller reports the input
  /// asserted: a LinuxCNC machine starts in a software e-stop with no
  /// switch pressed.
  static UserTask stateEStop(SafetyEStop eStop) {
    final (clear, action) = switch (eStop.recovery) {
      EStopRecovery.enable => ('enable the machine', _enableMachineAction),
      EStopRecovery.reset => ('reset the controller', resetAction),
    };
    final inputAsserted = eStop.inputAsserted;
    final pressed = inputAsserted ?? false;
    return UserTask(
      id: UserTaskIds.stateEStop,
      type: .error,
      source: .machineState,
      title: pressed ? 'E-Stop Pressed' : 'Machine in E-Stop',
      description: pressed
          ? 'The e-stop switch is pressed. Release it, then $clear.'
          : 'The machine is in e-stop. To clear it, $clear.',
      payload: inputAsserted != null
          ? EStopPayload(inputAsserted: inputAsserted)
          : null,
      defaultAction: action,
      dismissible: false,
    );
  }

  static const _enableMachineAction = UserTaskAction(
    id: 'enable_machine',
    label: 'Enable',
    type: .applicationAction,
    applicationActionId: ApplicationActionId.enableMachine,
  );

  /// Return the recovery actions appropriate for [alarmCode].
  ///
  /// Shared by every task that asks the operator to clear an alarm.
  static List<UserTaskAction> alarmRecoveryActions(AlarmCode? alarmCode) {
    if (alarmCode == null) {
      // Code not yet known — offer both actions.
      return [
        homeAlarmAction,
        const UserTaskAction(
          id: 'unlock_alarm',
          label: 'Unlock (\$X)',
          type: .machineCommand,
          command: UnlockCommand(),
        ),
      ];
    }

    if (alarmCode.isHomingRequired) {
      return [homeAlarmAction];
    }

    return [
      const UserTaskAction(
        id: 'unlock_alarm',
        label: 'Unlock (\$X)',
        type: .machineCommand,
        command: UnlockCommand(),
      ),
    ];
  }

  /// Create a generic connection error
  static UserTask communicationConnectionError(String errorMessage) {
    return UserTask(
      id: UserTaskIds.communicationConnectionError,
      type: .error,
      source: .cncConnection,
      title: 'Connection Error',
      description: 'Connection error occurred: $errorMessage',
      payload: FailureReasonPayload(reason: errorMessage),
      defaultAction: reconnectAction,
    );
  }

  /// Create a disconnected error (for when connection was lost)
  static UserTask communicationDisconnected({required String reason}) {
    return UserTask(
      id: UserTaskIds.communicationDisconnected,
      type: .error,
      source: .cncConnection,
      title: 'Connection Lost',
      description:
          'Connection to CNC controller was lost: $reason. Check network connectivity and controller status.',
      payload: FailureReasonPayload(reason: reason),
      defaultAction: reconnectAction,
    );
  }

  /// Create a file selection operation failed error
  static UserTask fileManagerFileSelectionFailed(
    String filename,
    String reason,
  ) {
    return UserTask(
      id: UserTaskIds.fileManagerFileSelectionFailed,
      type: .error,
      source: .fileManager,
      title: 'File Selection Failed',
      description:
          'Failed to select file "$filename": $reason. '
          'Try selecting a different file or reload the file list.',
      payload: FileFailurePayload(filename: filename, reason: reason),
      defaultAction: dismissAction,
    );
  }

  /// Create a general file manager operation failed error
  static UserTask fileManagerOperationFailed(String operation, String reason) {
    return UserTask(
      id: UserTaskIds.fileManagerOperationFailedFor(operation),
      type: .error,
      source: .fileManager,
      title: 'Operation Failed',
      description:
          'File manager operation "$operation" failed: $reason. '
          'Try the operation again or check the file status.',
      payload: OperationPayload(operation: operation, reason: reason),
      defaultAction: dismissAction,
    );
  }

  /// Create a warning task for jogging blocked by safety validator
  static UserTask joggingSafetyBlocked() {
    return UserTask(
      id: UserTaskIds.joggingSafetyBlocked,
      type: .warning,
      source: .jogging,
      title: 'Jogging Blocked',
      description:
          'Jogging operation blocked by safety validator. '
          'Check machine connection, status, and safety conditions.',
      defaultAction: dismissAction,
    );
  }

  /// Create an error for discrete jogging operation failure
  static UserTask joggingDiscreteOperationFailed(String error) {
    return UserTask(
      id: UserTaskIds.joggingDiscreteOperationFailed,
      type: .error,
      source: .jogging,
      title: 'Discrete Jog Failed',
      description:
          'Discrete jogging operation failed: $error. '
          'Check machine connectivity and try again.',
      payload: FailureReasonPayload(reason: error),
      defaultAction: dismissAction,
    );
  }

  /// Create an error for continuous jogging operation failure
  static UserTask joggingContinuousOperationFailed(String error) {
    return UserTask(
      id: UserTaskIds.joggingContinuousOperationFailed,
      type: .error,
      source: .jogging,
      title: 'Continuous Jog Failed',
      description:
          'Continuous jogging operation failed: $error. '
          'Check machine connectivity and try again.',
      payload: FailureReasonPayload(reason: error),
      defaultAction: dismissAction,
    );
  }

  /// Create an error for homing operation failure
  static UserTask joggingHomingFailed(String error) {
    return UserTask(
      id: UserTaskIds.joggingHomingFailed,
      type: .error,
      source: .homing,
      title: 'Homing Failed',
      description:
          'Machine homing operation failed: $error. '
          'Check limit switches, machine configuration, and try again.',
      payload: FailureReasonPayload(reason: error),
      defaultAction: dismissAction,
    );
  }

  /// Create an error for program execution start failure
  static UserTask programExecutionStartFailed(String reason) {
    return UserTask(
      id: UserTaskIds.programExecutionStartFailed,
      type: .error,
      source: .programExecution,
      title: 'Program Start Failed',
      description:
          'Unable to start program execution: $reason. '
          'Check machine status and selected file before trying again.',
      defaultAction: dismissAction,
    );
  }

  /// Create an error for program execution pause failure
  static UserTask programExecutionPauseFailed(String reason) {
    return UserTask(
      id: UserTaskIds.programExecutionPauseFailed,
      type: .error,
      source: .programExecution,
      title: 'Program Pause Failed',
      description:
          'Unable to pause program execution: $reason. '
          'Check machine connection and try again.',
      payload: FailureReasonPayload(reason: reason),
      defaultAction: dismissAction,
    );
  }

  /// Create an error for program execution resume failure
  static UserTask programExecutionResumeFailed(String reason) {
    return UserTask(
      id: UserTaskIds.programExecutionResumeFailed,
      type: .error,
      source: .programExecution,
      title: 'Program Resume Failed',
      description:
          'Unable to resume program execution: $reason. '
          'Check machine connection and try again.',
      payload: FailureReasonPayload(reason: reason),
      defaultAction: dismissAction,
    );
  }

  /// Create an error for program execution stop failure
  /// Create a warning that a stop went out and the controller still
  /// reports motion or a hold, so the stop may have been missed.
  static UserTask programExecutionStopUnconfirmed() {
    return UserTask(
      id: UserTaskIds.programExecutionStopUnconfirmed,
      type: .warning,
      source: .programExecution,
      title: 'Stop Not Confirmed',
      description:
          'The machine still reports motion after Stop. '
          'Press Stop again, or use the emergency stop.',
      defaultAction: dismissAction,
    );
  }

  static UserTask programExecutionStopFailed(String reason) {
    return UserTask(
      id: UserTaskIds.programExecutionStopFailed,
      type: .error,
      source: .programExecution,
      title: 'Program Stop Failed',
      description:
          'Unable to stop program execution: $reason. '
          'Check machine connection and consider emergency stop if needed.',
      payload: FailureReasonPayload(reason: reason),
      defaultAction: resetAction,
    );
  }

  /// Create an error when program start is blocked by an active alarm
  static UserTask programExecutionAlarmGated() {
    return UserTask(
      id: UserTaskIds.programExecutionAlarmGated,
      type: .error,
      source: .programExecution,
      title: 'Alarm Active',
      description:
          'Cannot start program execution while the machine is in alarm state. '
          'Clear the alarm condition before starting the program.',
      defaultAction: resetAction,
    );
  }

  /// Creates the error for a start refused because the controller has
  /// not reported its settings on this connection.
  static UserTask programExecutionConfigurationOwed() {
    return UserTask(
      id: UserTaskIds.programExecutionConfigurationOwed,
      type: .error,
      source: .programExecution,
      title: 'Machine Settings Not Loaded',
      description:
          'The program was not started. The controller has not reported '
          'its settings yet. Start again when the machine is at rest and '
          'the settings have loaded.',
      defaultAction: dismissAction,
    );
  }

  /// A start refused because the controller reports positions in inches
  /// (§spec:machine-state-abstraction).
  static UserTask programExecutionInchReports() {
    return UserTask(
      id: UserTaskIds.programExecutionInchReports,
      type: .error,
      source: .programExecution,
      title: 'Controller Reports Inches',
      description:
          r'The program was not started. The controller reports positions '
          r'in inches ($13=1), and Rove checks a program in millimetres. '
          r'Set $13=0, then start again.',
      defaultAction: dismissAction,
    );
  }

  /// Create an error for invalid program execution state
  /// A start refused because the controller has not reported the jog's
  /// machine at rest (§spec:jogging). Reports that stopped arriving keep
  /// it so until they resume; the stale-transport task says why.
  static UserTask programExecutionWaitsForJog() {
    return UserTask(
      id: UserTaskIds.programExecutionInvalidState,
      type: .error,
      source: .programExecution,
      title: 'Waiting for the Jog to Stop',
      description:
          'The program starts once the controller reports the jog has '
          'stopped. Start again when the machine is at rest.',
      defaultAction: dismissAction,
    );
  }

  static UserTask programExecutionInvalidState(String operation) {
    return UserTask(
      id: UserTaskIds.programExecutionInvalidState,
      type: .error,
      source: .programExecution,
      title: 'Invalid Operation',
      description:
          'Cannot perform "$operation" in current execution state. '
          'Check program execution status and try appropriate operation.',
      payload: OperationPayload(operation: operation),
      defaultAction: dismissAction,
    );
  }

  /// Create a timeout warning when homing doesn't complete within the
  /// expected duration.
  static UserTask homingTimeout() {
    return UserTask(
      id: UserTaskIds.homingTimeout,
      type: UserTaskType.error,
      source: UserTaskSource.homing,
      title: 'Homing Timeout',
      description:
          'Homing has not completed within the expected time. '
          'Check limit switches, homing seek rate, and machine '
          'travel distance. The machine may be stalled.',
      defaultAction: resetAction,
      dismissible: false,
    );
  }

  /// Create a timeout warning when machine doesn't return to Idle after
  /// streaming completes.
  static UserTask executionCompletionTimeout() {
    return UserTask(
      id: UserTaskIds.executionCompletionTimeout,
      type: UserTaskType.error,
      source: UserTaskSource.programExecution,
      title: 'Execution Completion Timeout',
      description:
          'All G-code commands were sent and acknowledged, but the machine '
          'has not returned to Idle. The controller may be stalled or '
          'executing a long dwell command.',
      defaultAction: resetAction,
      dismissible: false,
    );
  }

  /// Create an error when a controller-paced run aborts before end-of-file
  /// (§spec:linuxcnc-program-execution).
  ///
  /// A LinuxCNC interpreter abort (a G-code error, or an `M6 Tn` whose tool
  /// is absent from the controller's tool table) resets the interpreter to
  /// Idle exactly as a clean finish does, so the controller's own error
  /// message is the operator's only signal that the job failed.
  ///
  /// [sourceLine] (1-based) is the interpreter's read frontier — where the
  /// interpreter faulted. The interpreter reads ahead of motion, so this is
  /// the *error location*, not where the machine physically comes to rest:
  /// motion keeps draining its committed queue past this report before it
  /// stops.
  ///
  /// [restLine] (1-based) is the executing line at which the machine came to
  /// rest after the committed-motion drain — its *halt position*. Captured at
  /// Idle (§spec:linuxcnc-program-execution), so it is the true stopping line,
  /// not the executing line at the moment of fault. Null until the machine has
  /// reached rest. This is the resume point consumed by
  /// §spec:resume-from-line; the task states it as the rest position, not a
  /// resume-action claim.
  ///
  /// [controllerMessage] is the drained operator/interpreter text when one
  /// arrived, else null. [sourceLine] may be null when the controller never
  /// reported it.
  static UserTask programExecutionAborted({
    required int? sourceLine,
    int? restLine,
    String? controllerMessage,
  }) {
    final cause = controllerMessage != null
        ? 'Program execution aborted: $controllerMessage.'
        : 'Program execution aborted — the controller returned to Idle before '
              'reaching the end of the program.';
    final interpreterPart = sourceLine != null
        ? ' The interpreter faulted at line $sourceLine (read ahead of the '
              'cut)'
        : '';
    final restPart = restLine != null
        ? '${sourceLine != null ? ';' : '.'} the machine finished its '
              'committed motion and came to rest at line $restLine.'
        : sourceLine != null
        ? '.'
        : '';
    return UserTask(
      id: UserTaskIds.programExecutionAborted,
      type: UserTaskType.error,
      source: UserTaskSource.programExecution,
      title: 'Program Aborted',
      description: '$cause$interpreterPart$restPart',
      payload: _haltPayload(
        sourceLine: sourceLine,
        restLine: restLine,
        controllerMessage: controllerMessage,
      ),
      defaultAction: resetAction,
    );
  }

  /// Creates the abort task for a controller-paced run that an e-stop
  /// stopped. It shares the abort task's id, so it holds and clears as an
  /// abort does.
  ///
  /// An e-stop stops motion where it is, so there is no drain: [restLine]
  /// (1-based) is the executing line when the machine stopped, and
  /// [sourceLine] (1-based) the line the interpreter had read to. Either
  /// is null when the controller never reported it.
  static UserTask programExecutionEStopped({
    required int? sourceLine,
    required int? restLine,
  }) {
    final restPart = restLine != null
        ? ' The machine stopped at line $restLine.'
        : '';
    final readPart = sourceLine != null
        ? ' The interpreter had read to line $sourceLine.'
        : '';
    return UserTask(
      id: UserTaskIds.programExecutionAborted,
      type: UserTaskType.error,
      source: UserTaskSource.programExecution,
      title: 'Program Stopped by E-Stop',
      description: 'The emergency stop ended the program.$restPart$readPart',
      payload: _haltPayload(sourceLine: sourceLine, restLine: restLine),
      defaultAction: resetAction,
    );
  }

  /// Creates the abort task for a run the machine turning off stopped. It
  /// shares the abort task's id, so it holds and clears as an abort does.
  ///
  /// [restLine] and [sourceLine] (1-based) are as for
  /// [programExecutionEStopped].
  static UserTask programExecutionMachineOff({
    int? sourceLine,
    required int? restLine,
  }) {
    final restPart = restLine != null
        ? ' The machine stopped at line $restLine.'
        : '';
    final readPart = sourceLine != null
        ? ' The interpreter had read to line $sourceLine.'
        : '';
    return UserTask(
      id: UserTaskIds.programExecutionAborted,
      type: UserTaskType.error,
      source: UserTaskSource.programExecution,
      title: 'Program Stopped: Machine Off',
      description:
          'The machine turned off and ended the program.'
          '$restPart$readPart',
      payload: _haltPayload(sourceLine: sourceLine, restLine: restLine),
      defaultAction: resetAction,
    );
  }

  /// Returns where a run halted, or null when the controller reported
  /// nothing to carry.
  static ProgramHaltPayload? _haltPayload({
    required int? sourceLine,
    required int? restLine,
    String? controllerMessage,
  }) {
    final payload = ProgramHaltPayload(
      sourceLine: sourceLine,
      restLine: restLine,
      controllerMessage: controllerMessage,
    );
    return payload.isEmpty ? null : payload;
  }

  /// Create a transport stale warning when status reports stop arriving.
  ///
  /// Surfaced by [StatusReportWatchdog] via [SystemLifecycleCubit] when
  /// no status report arrives within the staleness threshold.
  static UserTask transportStale() {
    return UserTask(
      id: UserTaskIds.transportStale,
      type: UserTaskType.error,
      source: UserTaskSource.cncCommunication,
      title: 'Status Reports Stale',
      description:
          'No status reports received from the controller within the '
          'expected interval. The transport may be degraded or the '
          'controller unresponsive. Coordinates and machine state may '
          'be stale.',
      defaultAction: resetAction,
      dismissible: false,
    );
  }

  /// Create a UserTask for a streaming error encountered during execution.
  ///
  /// Each error gets its own task keyed by line index, so the operator
  /// sees per-line error context in the UserTasks panel.
  static UserTask streamingError({
    required int lineIndex,
    required int errorCode,
    required String commandText,
    String? errorDescription,
  }) {
    final desc = errorDescription ?? 'Error $errorCode';
    final lineNumber = lineIndex + 1;
    return UserTask(
      id: UserTaskIds.streamingError(lineIndex),
      type: UserTaskType.error,
      source: UserTaskSource.programExecution,
      title: 'Streaming Error (line $lineNumber)',
      description: 'Command "$commandText" rejected by controller: $desc.',
      payload: StreamingErrorPayload(
        lineNumber: lineNumber,
        errorCode: errorCode,
        commandText: commandText,
        errorDescription: errorDescription,
      ),
      defaultAction: dismissAction,
    );
  }

  /// Create a UserTask for envelope violations found during pre-run
  /// validation (Stage 1). Gates "Run Job."
  ///
  /// The violation stands while this program is loaded on this machine,
  /// so the task offers no dismiss action (§spec:user-tasks).
  static UserTask validationEnvelopeViolation({
    required List<ValidationError> violations,
  }) {
    final violationCount = violations.length;
    final lines = violations
        .take(5)
        .map(
          (v) => 'Line ${v.lineIndex + 1}: ${v.description ?? v.commandText}',
        )
        .join('\n');
    final suffix = violationCount > 5
        ? '\n...and ${violationCount - 5} more'
        : '';
    return UserTask(
      id: UserTaskIds.validationEnvelopeViolation,
      type: UserTaskType.error,
      source: UserTaskSource.programValidation,
      title: 'Envelope Violation ($violationCount)',
      description:
          'G-code exceeds machine work envelope. Resolve violations '
          'before running the job.\n$lines$suffix',
      payload: ValidationCountPayload(blockingCount: violationCount),
      defaultAction: openExplorerAction,
      dismissible: false,
    );
  }

  /// Create a UserTask for a selected program the processor could not
  /// read (§spec:pre-run-validation). No verdict stands for it, so "Run
  /// Job" stays refused.
  ///
  /// The condition stands while this program is selected, so the task
  /// offers no dismiss action (§spec:user-tasks).
  static UserTask validationProgramUnreadable({required String filename}) {
    return UserTask(
      id: UserTaskIds.validationProgramUnreadable,
      type: UserTaskType.error,
      source: UserTaskSource.programValidation,
      title: 'Program Could Not Be Read',
      description:
          'Rove could not read "$filename" as G-code, so it cannot run. '
          'Edit the program, then load it again.',
      payload: FileFailurePayload(filename: filename),
      defaultAction: openExplorerAction,
      dismissible: false,
    );
  }

  /// Create a UserTask for a controller whose validation service is too
  /// old to say which program a verdict is for
  /// (§spec:controller-interpreter-validation). No program is checked by
  /// the controller's interpreter on this link, and "Run Job" is not
  /// refused for it: an inconclusive check is not a fault.
  static UserTask validationServiceOutdated() {
    return UserTask(
      id: UserTaskIds.validationServiceOutdated,
      type: UserTaskType.warning,
      source: UserTaskSource.programValidation,
      title: 'Update the Bridge on the Controller',
      description:
          "Programs are not checked by the controller's interpreter, "
          'because the bridge on the controller is too old. A program the '
          'controller would refuse can start and stop partway. Update the '
          'bridge on the controller, then connect again.',
      defaultAction: dismissAction,
    );
  }

  /// Create a UserTask for characters in the program's code that cannot
  /// be sent to the controller (§spec:pre-run-validation). Gates "Run
  /// Job", and no override lifts it.
  ///
  /// The finding stands while this program is loaded, so the task offers
  /// no dismiss action (§spec:user-tasks).
  static UserTask validationRefusedCharacters({
    required List<ValidationError> findings,
  }) {
    const shown = 5;
    final lines = findings
        .take(shown)
        .map((f) => f.description ?? 'Line ${f.lineIndex + 1}')
        .join('\n');
    final suffix = findings.length > shown
        ? '\n...and ${findings.length - shown} more'
        : '';
    return UserTask(
      id: UserTaskIds.validationRefusedCharacters,
      type: UserTaskType.error,
      source: UserTaskSource.programValidation,
      title: 'Characters the Controller Cannot Receive (${findings.length})',
      description:
          'Edit the program, then load it again. These lines cannot be '
          'sent.\n$lines$suffix',
      payload: ValidationCountPayload(blockingCount: findings.length),
      defaultAction: openExplorerAction,
      dismissible: false,
    );
  }

  static int _countOf(
    List<ValidationError> errors,
    ValidationSeverity severity,
  ) => errors.where((error) => error.severity == severity).length;

  /// Create a UserTask for parser errors found during pre-run
  /// validation (Stage 2). Gates "Run Job" when blocking errors exist.
  ///
  /// With a blocking error the task is an `error` that stands while this
  /// program is loaded, so it offers no dismiss action (§spec:user-tasks).
  static UserTask validationParserError({
    required List<ValidationError> errors,
  }) {
    final blockingCount = _countOf(errors, ValidationSeverity.blocking);
    final warningCount = _countOf(errors, ValidationSeverity.warning);
    final total = blockingCount + warningCount;
    final type = blockingCount > 0 ? UserTaskType.error : UserTaskType.warning;
    final lines = errors
        .take(5)
        .map(
          (e) =>
              'Line ${e.lineIndex + 1}: '
              '${e.description ?? "error ${e.errorCode}"} '
              '[${e.severity.name}]',
        )
        .join('\n');
    final suffix = total > 5 ? '\n...and ${total - 5} more' : '';
    return UserTask(
      id: UserTaskIds.validationParserError,
      type: type,
      source: UserTaskSource.programValidation,
      title: 'Controller Validation ($total)',
      description:
          'Controller validation found $blockingCount blocking error(s) '
          'and $warningCount warning(s).\n$lines$suffix',
      payload: ValidationCountPayload(
        blockingCount: blockingCount,
        warningCount: warningCount,
      ),
      defaultAction: blockingCount > 0 ? openExplorerAction : dismissAction,
      dismissible: blockingCount == 0,
    );
  }

  /// Create a UserTask for M6 tool change during program execution.
  ///
  /// The operator must confirm the tool change before execution resumes.
  /// The "Resume" action sends [CycleStartCommand] to the controller.
  static UserTask programExecutionToolChange({int? targetToolNumber}) {
    final toolDesc = targetToolNumber != null ? ' T$targetToolNumber' : '';
    return UserTask(
      id: UserTaskIds.programExecutionToolChange,
      type: UserTaskType.warning,
      source: UserTaskSource.programExecution,
      title: 'Tool Change Required$toolDesc',
      description:
          'The program requires a tool change${toolDesc.isNotEmpty ? " to tool $targetToolNumber" : ""}. '
          'Insert the new tool and press Resume to continue.',
      payload: targetToolNumber != null
          ? ToolChangePayload(targetToolNumber: targetToolNumber)
          : null,
      defaultAction: const UserTaskAction(
        id: 'resume_tool_change',
        label: 'Resume',
        type: UserTaskActionType.applicationAction,
        applicationActionId: ApplicationActionId.resumeToolChange,
      ),
      dismissible: false,
    );
  }
}
