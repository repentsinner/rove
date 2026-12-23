import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:workbench_shell/workbench_shell.dart';

import 'execution_control_affordances.dart';

/// Persistent feed hold / resume overlay on the visualizer.
///
/// Visible whenever a G-code file is loaded. Its action tracks the **motion
/// executor** (`ActivityState`), not the program/interpreter FSM
/// (§spec:program-execution): feed-hold whenever motion is executing — including
/// through a LinuxCNC interpreter-abort drain — resume when holding, confirm a
/// tool change, or start when idle. Coloured by the §spec:action-button-semantic-roles
/// machine-safety palette:
/// - **Grey (disabled)**: not in motion / working, or a start the gate refuses
///   (§spec:program-execution); the tooltip names the refusal.
/// - **Caution (amber)**: every actionable state — start, resume, confirm tool
///   change, and feed hold. The icon distinguishes them; colour signals
///   "machine motion," never green/go.
class FeedHoldOverlay extends StatelessWidget {
  const FeedHoldOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    // Execution state re-emits with every acknowledged command during a run;
    // the overlay renders only the controls it resolves to, so each source
    // contributes only the slice the control reads (§spec:widget-rebuild-scope).
    return BlocSelector<FileManagementBloc, FileManagementState, bool>(
      selector: (fileState) => fileState.hasSelection,
      builder: (context, hasSelection) {
        if (!hasSelection) return const SizedBox.shrink();

        // The start gate's verdict comes from the run panel. Validation
        // adds only whether an override would lift a block, for the
        // tooltip.
        return BlocSelector<PreRunValidationCubit, PreRunValidationState, bool>(
          selector: (validationState) => validationState.canOverride,
          builder: (context, canOverride) {
            return BlocSelector<
              SystemLifecycleCubit,
              SystemLifecycleState,
              _MachineSlice
            >(
              selector: (lifecycleState) => (
                activity: lifecycleState.lifecycle.activityState,
                canPause: lifecycleState.lifecycle.capabilities.contains(
                  MachineCapability.canPause,
                ),
                canResume: lifecycleState.lifecycle.capabilities.contains(
                  MachineCapability.canResume,
                ),
                canAbort: lifecycleState.lifecycle.capabilities.contains(
                  MachineCapability.canAbort,
                ),
              ),
              builder: (context, machine) {
                // A new slice hands in a new selector, which BlocSelector
                // re-applies to the current execution state.
                return BlocSelector<
                  ProgramExecutionBloc,
                  ProgramExecutionState,
                  _ControlSlice
                >(
                  selector: (exec) => _sliceOf(
                    resolveExecutionControls(
                      activity: machine.activity,
                      exec: exec,
                      capabilities: {
                        if (machine.canPause) MachineCapability.canPause,
                        if (machine.canResume) MachineCapability.canResume,
                        if (machine.canAbort) MachineCapability.canAbort,
                      },
                    ),
                  ),
                  builder: (context, controls) {
                    // The start control reads the run panel's start
                    // verdict, the one every start control shares
                    // (§spec:state-management).
                    final startRefusal = context.select(
                      (RunJobPanelCubit cubit) => cubit.state.startRefusal,
                    );
                    final visual = _resolveVisual(
                      context.workbenchTheme,
                      controls: controls,
                      canOverride: canOverride,
                      startRefusal: startRefusal,
                    );

                    return IconButton(
                      onPressed: visual.onPressed != null
                          ? () => visual.onPressed!(context)
                          : null,
                      icon: Icon(visual.icon, size: 48),
                      color: visual.color,
                      disabledColor:
                          context.workbenchTheme.descriptionForeground,
                      tooltip: visual.tooltip,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 56,
                        minHeight: 56,
                      ),
                    );
                  },
                );
              },
            );
          },
        );
      },
    );
  }

  static _ControlSlice _sliceOf(ExecutionControlAffordances a) =>
      (mode: a.mode, canResume: a.canResume, canFeedHold: a.canFeedHold);

  _OverlayVisual _resolveVisual(
    WorkbenchTheme ct, {
    required _ControlSlice controls,
    required bool canOverride,
    required StartRefusal? startRefusal,
  }) {
    final a = controls;

    // Confirm tool change is a program interaction.
    if (a.mode == RunControlMode.toolChange) {
      return _OverlayVisual(
        icon: Symbols.play_circle_rounded,
        color: ct.warningForeground,
        tooltip: 'Confirm Tool Change',
        onPressed: (context) => context.read<ProgramExecutionBloc>().add(
          const ProgramExecutionToolChangeConfirmed(),
        ),
      );
    }
    // Motion-sourced actions key off the same affordance flags the sidebar
    // reads, so the FAB and sidebar cannot disagree (§spec:program-execution):
    // resume when holding, feed-hold while motion executes, including through
    // an interpreter-abort drain, each while the controller offers it.
    if (a.canResume) {
      return _OverlayVisual(
        icon: Symbols.play_circle_rounded,
        color: ct.warningForeground,
        tooltip: a.mode == RunControlMode.resumeController
            ? 'Resume controller (not started from Rove)'
            : 'Resume',
        onPressed: (context) => context.read<ProgramExecutionBloc>().add(
          const ProgramExecutionResumeRequested(),
        ),
      );
    }
    if (a.canFeedHold) {
      return _OverlayVisual(
        icon: Symbols.pause_circle_rounded,
        color: ct.warningForeground,
        tooltip: 'Feed Hold',
        onPressed: (context) => context.read<ProgramExecutionBloc>().add(
          const ProgramExecutionPauseRequested(),
        ),
      );
    }
    // Program transients (Starting/Stopping) and motion the controller
    // offers no pause for: a disabled "working" indicator, no interruptible
    // action.
    if (a.mode == RunControlMode.starting ||
        a.mode == RunControlMode.stopping ||
        a.mode == RunControlMode.running) {
      return const _OverlayVisual(
        icon: Symbols.hourglass_top_rounded,
        color: null,
        tooltip: 'Working...',
        onPressed: null,
      );
    }
    // Idle: start, when the start gate would let a request through
    // (§spec:program-execution). Starting a job is unattended motion
    // (§spec:action-button-semantic-roles), so the open control is caution.
    final refusal = _startRefusalText(startRefusal, canOverride: canOverride);
    return _OverlayVisual(
      icon: Symbols.play_circle_rounded,
      color: refusal == null ? ct.warningForeground : null,
      tooltip: refusal ?? 'Start Job',
      onPressed: refusal == null
          ? (context) => context.read<ProgramExecutionBloc>().add(
              const ProgramExecutionStartRequested(),
            )
          : null,
    );
  }

  /// What the start control says for [refusal], null when a start would
  /// go. [canOverride] is whether an override would lift a validation
  /// block.
  static String? _startRefusalText(
    StartRefusal? refusal, {
    required bool canOverride,
  }) => switch (refusal) {
    null => null,
    StartRefusal.notIdle => 'Start unavailable — reset the job to run it again',
    StartRefusal.machineNotReady =>
      'Start unavailable — the machine is not ready',
    StartRefusal.configurationOwed =>
      'Start unavailable — the machine settings have not loaded',
    StartRefusal.inchReports =>
      r'Start unavailable — the controller reports inches ($13=1)',
    StartRefusal.jogActive => 'Start unavailable — a jog is in progress',
    StartRefusal.programNotValidated =>
      'Start unavailable — the program has not been checked',
    StartRefusal.validationBlocked =>
      canOverride
          ? 'Start blocked — resolve validation errors or override'
          : 'Start blocked — fix the program and load it again',
  };
}

/// What the overlay reads of the machine, compared by value: its activity
/// and the capabilities the run controls take their enabled state from
/// (§spec:capability-provenance).
typedef _MachineSlice = ({
  ActivityState? activity,
  bool canPause,
  bool canResume,
  bool canAbort,
});

/// The affordances the overlay renders, compared by value.
typedef _ControlSlice = ({
  RunControlMode mode,
  bool canResume,
  bool canFeedHold,
});

class _OverlayVisual {
  final IconData icon;
  final Color? color;
  final String tooltip;
  final void Function(BuildContext)? onPressed;

  const _OverlayVisual({
    required this.icon,
    required this.color,
    required this.tooltip,
    required this.onPressed,
  });
}
