import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';

import '../../theming/semantic_button_style.dart';
import 'user_tasks_panel.dart';

final _log = Logger('UserTasks');

/// Resolves a task-action button's §spec:action-button-semantic-roles [ButtonRole] from the action's
/// identity — its [ApplicationActionId] or machine-command type — never from
/// the card it sits in (§spec:task-action-button-roles). Colocated with the exhaustive dispatch switch
/// ([UserTasks._executeApplicationAction]) so styling and dispatch key on one
/// source of truth. The domain never learns about [ButtonRole]; this resolver
/// lives in `rove_ui`.
///
/// [isDefaultAction] only steers a genuinely unmapped machine command: a
/// recommended one reads as a primary action, an additional one as neutral.
/// Mapped identities — including the non-motion commands (Unlock $X, reset)
/// that resolve to [ButtonRole.neutral] — ignore it, so Unlock reads neutral
/// whether it leads the card or follows.
ButtonRole roleFor(UserTaskAction action, {bool isDefaultAction = false}) {
  switch (action.type) {
    case UserTaskActionType.applicationAction:
      return switch (action.applicationActionId!) {
        // Releases the machine into the loaded program's autonomous run —
        // amber caution slab, identical to the Run Job button (§spec:action-button-semantic-roles).
        ApplicationActionId.startJob => ButtonRole.unattendedMotion,
        ApplicationActionId.resumeToolChange => ButtonRole.unattendedMotion,
        // No machine motion — accent-blue primary, identical to the session
        // Connect button.
        ApplicationActionId.connect => ButtonRole.primaryAction,
        ApplicationActionId.clearG92Offset => ButtonRole.primaryAction,
        // Energizes the drives without moving them.
        ApplicationActionId.enableMachine => ButtonRole.primaryAction,
        // A bounded reposition, identical to the Home Machine button.
        ApplicationActionId.homeMachine => ButtonRole.repositionMotion,
        // Moves nothing; it reveals a line of the program.
        ApplicationActionId.showLine => ButtonRole.neutral,
      };
    case UserTaskActionType.machineCommand:
      // Pattern-match the command's identity, consistent with how each reads
      // elsewhere in the UI (§spec:task-action-button-roles). Home is a bounded reposition; cycle-start
      // (Resume) releases motion. Non-motion commands (Unlock $X, soft reset)
      // appear nowhere else as styled buttons, so they read neutral.
      return switch (action.command) {
        HomingCommand() => ButtonRole.repositionMotion,
        CycleStartCommand() => ButtonRole.unattendedMotion,
        UnlockCommand() ||
        SoftResetCommand() ||
        SystemCommand() => ButtonRole.neutral,
        // Genuinely unmapped command: a recommended one leads as a primary
        // action, an additional one stays neutral.
        _ => isDefaultAction ? ButtonRole.primaryAction : ButtonRole.neutral,
      };
    case UserTaskActionType.navigate:
      // Opens a panel (Settings, Explorer, profile selection) — no machine
      // motion, accent-blue primary like every other navigation affordance.
      return ButtonRole.primaryAction;
    case UserTaskActionType.dismiss:
      return ButtonRole.neutral;
  }
}

/// The capability a task action's command needs, or null for an action
/// whose button is always enabled (§spec:capability-provenance). Colocated
/// with [roleFor], so an action's styling, enabled state and dispatch key on
/// its identity in one place.
///
/// - Unlock sends `$X`: [MachineCapability.canClearAlarm].
/// - Resume on a hold or tool-change card sends a cycle start:
///   [MachineCapability.canResume].
/// - Clear G92 sends a G-code line that changes a work offset:
///   [MachineCapability.canSetWorkOffset].
/// - Reset takes no capability. What a controller offers after an e-stop,
///   and by alarm code, is undecided (§road:grblhal-recovery-gating), and a
///   reset is the recovery when the controller reports no state at all.
/// - An action routed through a bloc is decided by that bloc: homing by the
///   homing workflow, a start by the start gate, a tool-change confirmation
///   by the run.
MachineCapability? capabilityFor(UserTaskAction action) =>
    switch (action.type) {
      UserTaskActionType.machineCommand => switch (action.command) {
        UnlockCommand() => MachineCapability.canClearAlarm,
        CycleStartCommand() => MachineCapability.canResume,
        _ => null,
      },
      UserTaskActionType.applicationAction =>
        action.applicationActionId == ApplicationActionId.clearG92Offset
            ? MachineCapability.canSetWorkOffset
            : null,
      UserTaskActionType.navigate || UserTaskActionType.dismiss => null,
    };

/// The capabilities [capabilityFor] names, each as whether the controller
/// offers it, compared by value so the panel rebuilds only when one
/// changes.
typedef _TaskCapabilities = ({
  bool clearAlarm,
  bool resume,
  bool setWorkOffset,
});

/// User tasks wrapper with integrated action handling
class UserTasks extends StatelessWidget {
  const UserTasks({
    super.key,
    required this.communicationService,
    this.onNavigateToSection,
  });

  final CommunicationService communicationService;

  /// Called when a navigate action requests switching to a sidebar section.
  /// The argument is the action ID (e.g. 'open_files_and_jobs',
  /// 'open_settings').
  final void Function(String actionId)? onNavigateToSection;

  @override
  Widget build(BuildContext context) {
    // A task-card action shows disabled while the capability its command
    // needs is absent (§spec:capability-provenance).
    return BlocSelector<
      SystemLifecycleCubit,
      SystemLifecycleState,
      _TaskCapabilities
    >(
      selector: (state) {
        final capabilities = state.lifecycle.capabilities;
        return (
          clearAlarm: capabilities.contains(MachineCapability.canClearAlarm),
          resume: capabilities.contains(MachineCapability.canResume),
          setWorkOffset: capabilities.contains(
            MachineCapability.canSetWorkOffset,
          ),
        );
      },
      builder: (context, offered) => UserTasksPanel(
        onActionTap: (task, action) =>
            _handleUserTaskAction(context, task, action),
        isActionEnabled: (action) => switch (capabilityFor(action)) {
          MachineCapability.canClearAlarm => offered.clearAlarm,
          MachineCapability.canResume => offered.resume,
          MachineCapability.canSetWorkOffset => offered.setWorkOffset,
          _ => true,
        },
      ),
    );
  }

  /// Handle action button taps from user task items
  Future<void> _handleUserTaskAction(
    BuildContext context,
    UserTask task,
    UserTaskAction action,
  ) async {
    switch (action.type) {
      case .machineCommand:
        await _executeMachineCommand(context, action);
      case .applicationAction:
        _executeApplicationAction(context, action);
      case .navigate:
        _handleNavigationAction(context, action);
      case .dismiss:
        _dismissUserTask(context, task);
    }
  }

  /// Execute a machine command (like homing, unlock, etc.)
  ///
  /// Fire-and-forget: sends the command directly to the controller.
  /// Actions that require application-layer coordination (state transitions,
  /// streaming resumption) must use [UserTaskActionType.applicationAction]
  /// instead — see [_executeApplicationAction].
  Future<void> _executeMachineCommand(
    BuildContext context,
    UserTaskAction action,
  ) async {
    if (action.command == null) {
      _log.warning('Machine command action has no command: ${action.id}');

      return;
    }

    final success = await communicationService.sendTypedCommand(
      action.command!,
    );

    if (!context.mounted) return;

    if (success) {
      _showActionFeedback(context, 'Sent: ${action.label}');
    } else {
      _log.severe('Failed to send machine command: ${action.label}');
      _showErrorFeedback(context, 'Failed to send: ${action.label}');
    }
  }

  /// Route an action through the appropriate BLoC.
  ///
  /// These actions require application-layer state coordination that a raw
  /// machine command cannot provide (e.g. clearing UserTasks, resuming
  /// streaming, transitioning FSM state). The switch is exhaustive on
  /// [ApplicationActionId] — adding a new variant without handling it
  /// is a compile error.
  void _executeApplicationAction(BuildContext context, UserTaskAction action) {
    // Constructor assertion guarantees non-null for applicationAction type.
    switch (action.applicationActionId!) {
      case ApplicationActionId.resumeToolChange:
        context.read<ProgramExecutionBloc>().add(
          const ProgramExecutionToolChangeConfirmed(),
        );
      case ApplicationActionId.connect:
        _connectToActiveProfile(context);
      case ApplicationActionId.startJob:
        context.read<ProgramExecutionBloc>().add(
          const ProgramExecutionStartRequested(),
        );
      case ApplicationActionId.clearG92Offset:
        _clearG92Offset(context);
      // The power control owns the e-stop reset and power-on sequence, and
      // reports a physical e-stop that holds the machine.
      case ApplicationActionId.enableMachine:
        context.read<MachinePowerCubit>().enable();
      // The homing bloc decides whether homing may run, as it does for the
      // Home Machine button (§spec:homing).
      case ApplicationActionId.homeMachine:
        context.read<HomingBloc>().add(const HomingRequested());
      // The overlay's view model holds which line the operator asked to
      // see (§spec:user-tasks).
      case ApplicationActionId.showLine:
        context.read<GCodeOverlayViewCubit>().revealLine(action.programLine!);
    }
  }

  /// Connect to the active profile's controller address.
  void _connectToActiveProfile(BuildContext context) {
    final address = context
        .read<ProfileManagementBloc>()
        .state
        .activeProfile
        ?.controllerAddress;
    if (address != null && address.isNotEmpty) {
      context.read<SystemLifecycleCubit>().connect(address);
    } else {
      _showErrorFeedback(context, 'No active profile with controller address');
    }
  }

  /// Sends G92.1.
  ///
  /// The setup task reporter owns the G92 task and derives it from the
  /// offset the controller reports. The accepted line owes the offsets
  /// through the fact refresh, whose answer brings the zeroed offset back,
  /// and the reporter stops handing the task over (§spec:derived-state).
  Future<void> _clearG92Offset(BuildContext context) async {
    final sent = await communicationService.sendTypedCommand(
      const SystemCommand('G92.1'),
    );
    if (!context.mounted) return;
    if (!sent) {
      _showErrorFeedback(context, 'Failed to send G92.1');
      return;
    }
    _showActionFeedback(context, 'Sent: Clear (G92.1)');
  }

  /// Handle navigation actions by switching the sidebar section.
  void _handleNavigationAction(BuildContext context, UserTaskAction action) {
    if (onNavigateToSection != null) {
      onNavigateToSection!(action.id);
    } else {
      _showActionFeedback(context, 'Navigation: ${action.label}');
    }
  }

  /// Dismiss a user task
  void _dismissUserTask(BuildContext context, UserTask task) {
    context.read<UserTasksCubit>().dismissTask(task.id);
  }

  /// Show success feedback to user after action execution
  void _showActionFeedback(BuildContext context, String message) {
    context.read<EventJournal>().publish(
      OperatorEvent(
        subject: _taskActionSubject,
        source: .workbench,
        summary: message,
        deliver: true,
      ),
    );
  }

  /// Show error feedback to user after action execution. The failure is an
  /// event the journal records, and the toast delivers it.
  void _showErrorFeedback(BuildContext context, String message) {
    context.read<EventJournal>().publish(
      OperatorEvent(
        subject: _taskActionSubject,
        source: .workbench,
        summary: message,
        attention: UserTask(
          id: _taskActionTaskId,
          type: .error,
          source: .workbench,
          title: 'Task Action Failed',
          description: message,
          defaultAction: dismissAction,
        ),
        deliver: true,
      ),
    );
  }

  /// The journal subject of a task action's outcome: a later action that
  /// succeeds closes an earlier failure.
  static const _taskActionSubject = EventSubject(EventKind.taskAction);

  /// The task id a failed task action carries.
  static const _taskActionTaskId = 'task_action';
}
