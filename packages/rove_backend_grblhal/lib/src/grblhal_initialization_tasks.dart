import 'package:cnc_machine_domain/cnc_machine_domain.dart';

/// Ids of the user tasks the grblHAL initialization raises.
abstract final class GrblHalInitializationTaskIds {
  static const String machineInitializationTimeout =
      'machine_initialization_timeout';
  static const String machineInitializationNotGrblHalSystem =
      'machine_initialization_not_grblhal_system';
  static const String machineInitializationFirmwareUnresponsive =
      'machine_initialization_firmware_unresponsive';
  static const String machineInitializationHoldState =
      'machine_initialization_hold_state';
  static const String machineInitializationDoorOpen =
      'machine_initialization_door_open';
  static const String machineInitializationSleep =
      'machine_initialization_sleep';
  static const String machineInitializationToolChange =
      'machine_initialization_tool_change';
  static const String machineInitializationMoving =
      'machine_initialization_moving';
  static const String nonstandardPortAdvisory = 'nonstandard_port_advisory';
  static const String statusReportMaskUnconfirmed =
      'status_report_mask_unconfirmed';
}

/// The user tasks the grblHAL initialization raises (§spec:backend-seam).
///
/// They describe grblHAL's own failure and gating modes — its welcome
/// banner, its command-blocked states, its WebSocket port setting — so
/// they are built here, beside the sequence that raises them.
///
/// A task for a state that withholds the configuration is not
/// dismissible when one of its actions ends the state (§spec:user-tasks).
/// The door and moving tasks have no such action, so they stay
/// dismissible.
abstract final class GrblHalInitializationTasks {
  /// The status report mask (`$10`) does not hold every field Rove
  /// requires, or the controller did not answer a read of it. Jogging and
  /// programs wait until it does. [reportedMask] is null when the
  /// controller did not answer.
  static UserTask statusReportMaskUnconfirmed({
    required int? reportedMask,
    required int requiredMask,
  }) {
    final cause = reportedMask == null
        ? 'The controller did not answer a read of its status report mask '
              '(\$10).'
        : 'The controller\'s status report mask (\$10=$reportedMask) lacks '
              'fields Rove reads, and rewriting it did not hold.';

    return UserTask(
      id: GrblHalInitializationTaskIds.statusReportMaskUnconfirmed,
      type: .error,
      source: .machineInitialization,
      title: 'Status Report Mask Not Set',
      description:
          '$cause Programs and jogging stay unavailable until it holds '
          '\$10=$requiredMask. Reboot the controller to try again.',
      payload: StatusReportMaskPayload(
        reportedMask: reportedMask,
        requiredMask: requiredMask,
      ),
      defaultAction: const UserTaskAction(
        id: 'reboot_controller',
        label: 'Reboot Controller',
        type: .machineCommand,
        command: SoftResetCommand(),
      ),
    );
  }

  /// Create a machine initialization timeout error. [timeout] is how long
  /// the queries waited for an answer.
  static UserTask machineInitializationTimeout({
    required int configMessagesReceived,
    required Duration timeout,
  }) {
    final messagePart = configMessagesReceived > 0
        ? ' Only received $configMessagesReceived configuration messages.'
        : ' No configuration responses received.';

    return UserTask(
      id: GrblHalInitializationTaskIds.machineInitializationTimeout,
      type: .error,
      source: .machineInitialization,
      title: 'grblHAL Unresponsive',
      description:
          'The controller reports its status but did not answer the request '
          'for its settings within ${timeout.inSeconds} seconds.$messagePart '
          'Programs and jogging stay unavailable until the settings load. '
          'Reboot the controller to ask again.',
      payload: InitializationTimeoutPayload(
        timeoutSeconds: timeout.inSeconds,
        configMessagesReceived: configMessagesReceived,
      ),
      defaultAction: const UserTaskAction(
        id: 'reboot_controller',
        label: 'Reboot Controller',
        type: .machineCommand,
        command: SoftResetCommand(),
      ),
    );
  }

  /// Create an error for non-grblHAL systems during initialization.
  /// [timeout] is how long the detection waited.
  static UserTask machineInitializationNotGrblHalSystem({
    required Duration timeout,
  }) {
    return UserTask(
      id: GrblHalInitializationTaskIds.machineInitializationNotGrblHalSystem,
      type: .error,
      source: .machineInitialization,
      title: 'Not a grblHAL System',
      description:
          'WebSocket connection established but no grblHAL welcome message received '
          'within the timeout period. The controller may not be running grblHAL firmware '
          'or may not support the expected communication protocol.',
      payload: InitializationTimeoutPayload(timeoutSeconds: timeout.inSeconds),
      defaultAction: reconnectAction,
    );
  }

  /// Create a firmware unresponsive error during initialization
  static UserTask machineInitializationFirmwareUnresponsive() {
    return UserTask(
      id: GrblHalInitializationTaskIds
          .machineInitializationFirmwareUnresponsive,
      type: .error,
      source: .machineInitialization,
      title: 'Firmware Unresponsive',
      description:
          'The firmware sent a welcome message but is not responding to status requests. '
          'This typically indicates the firmware is hung or unresponsive.',
      defaultAction: const UserTaskAction(
        id: 'reboot_firmware',
        label: 'Reboot Firmware',
        type: .machineCommand,
        command: SoftResetCommand(),
      ),
    );
  }

  /// Create a hold state recovery task during initialization
  ///
  /// When grblHAL is in Hold state (from a prior paused job), buffered
  /// init commands sit unprocessed. The operator must resume or reset
  /// before initialization can continue.
  static UserTask machineInitializationHoldState() {
    return UserTask(
      id: GrblHalInitializationTaskIds.machineInitializationHoldState,
      type: .warning,
      source: .machineInitialization,
      title: 'Machine in Hold State',
      description:
          'The machine has a paused job. Buffered initialization commands '
          'cannot be processed until the hold is cleared. Resume the paused '
          'job or reset to discard it.',
      defaultAction: const UserTaskAction(
        id: 'resume_hold',
        label: 'Resume',
        type: .machineCommand,
        command: CycleStartCommand(),
      ),
      additionalActions: [
        const UserTaskAction(
          id: 'reset_hold',
          label: 'Reset',
          type: .machineCommand,
          command: SoftResetCommand(),
        ),
      ],
      dismissible: false,
    );
  }

  /// Create a door-open task during initialization.
  ///
  /// No command actions — the operator must physically close the door.
  static UserTask machineInitializationDoorOpen() {
    return UserTask(
      id: GrblHalInitializationTaskIds.machineInitializationDoorOpen,
      type: .warning,
      source: .machineInitialization,
      title: 'Door Open During Initialization',
      description:
          'The safety door is open. Initialization commands cannot be '
          'processed until the door is closed.',
      defaultAction: dismissAction,
    );
  }

  /// Create a sleep-state task during initialization.
  ///
  /// A soft reset wakes grblHAL from sleep mode.
  static UserTask machineInitializationSleep() {
    return UserTask(
      id: GrblHalInitializationTaskIds.machineInitializationSleep,
      type: .warning,
      source: .machineInitialization,
      title: 'Machine Asleep',
      description:
          'The machine is in sleep mode. Initialization commands cannot '
          'be processed until it is woken. Send a soft reset to wake.',
      defaultAction: const UserTaskAction(
        id: 'wake_sleep',
        label: 'Wake (Reset)',
        type: .machineCommand,
        command: SoftResetCommand(),
      ),
      dismissible: false,
    );
  }

  /// Create a tool-change gating task during initialization.
  ///
  /// The controller rejects `$` commands with error:8 in Tool state.
  /// The operator must complete the tool change and send cycle start
  /// to return to Idle before initialization can proceed.
  static UserTask machineInitializationToolChange() {
    return UserTask(
      id: GrblHalInitializationTaskIds.machineInitializationToolChange,
      type: .warning,
      source: .machineInitialization,
      title: 'Tool Change in Progress',
      description:
          'The machine is waiting for a tool change. Initialization '
          'commands cannot be processed until the tool change is '
          'complete. Insert the new tool and press Resume.',
      defaultAction: const UserTaskAction(
        id: 'resume_tool_change',
        label: 'Resume',
        type: .machineCommand,
        command: CycleStartCommand(),
      ),
      dismissible: false,
    );
  }

  /// Creates the task shown while the machine moves and the controller
  /// refuses the initialization queries.
  ///
  /// It offers no command: stopping a cut to read settings is not advice
  /// the app gives, and the condition ends when the motion does. With no
  /// resolving action it stays dismissible, as the door task does.
  static UserTask machineInitializationMoving() {
    return UserTask(
      id: GrblHalInitializationTaskIds.machineInitializationMoving,
      type: .warning,
      source: .machineInitialization,
      title: 'Machine Settings Not Loaded',
      description:
          'The machine is moving, and the controller reports its settings '
          'only at rest. Position and state are live. Starting a program '
          'and travel limits become available when the machine stops.',
      defaultAction: dismissAction,
    );
  }

  /// Create an info-level advisory when the connected WebSocket port
  /// differs from the grblHAL \$307 setting value.
  ///
  /// This helps users who misconfigure their connection — for example,
  /// copying a tutorial URL that assumes port 81 when their board
  /// (e.g. Sienci SLB) ships with \$307=80.
  static UserTask nonstandardPortAdvisory({
    required int connectedPort,
    required int configuredPort,
  }) {
    return UserTask(
      id: GrblHalInitializationTaskIds.nonstandardPortAdvisory,
      type: .warning,
      source: .machineInitialization,
      title: 'Nonstandard WebSocket Port',
      description:
          'Connected on port $connectedPort \u2014 grblHAL setting \$307 is '
          '$configuredPort. If connections fail, verify the port matches '
          'your controller configuration.',
      payload: PortAdvisoryPayload(
        connectedPort: connectedPort,
        configuredPort: configuredPort,
      ),
      defaultAction: dismissAction,
    );
  }
}
