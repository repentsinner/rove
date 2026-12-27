import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../../theming/semantic_button_style.dart';
import 'jog_distance_selector.dart';
import 'jog_percent_selector.dart';
import 'xy_jog_pad.dart';
import 'z_jog_controls.dart';

/// Default jog controls composite — mode toggle plus parallel XY and Z
/// sections. Each section's secondary selector swaps with the mode:
/// distance ladder in Step mode, percentage rate in Continuous mode.
///
/// @spec §spec:jogging — There is exactly one rate concept (per-axis percentage)
/// shared across XY and Z; both percentage selectors bind to the same
/// `selectedRatePercent` so the chosen value is visible in both
/// sections. The Continuous segment is disabled with a tooltip until the
/// controller reports the machine homed and its work envelope.
///
/// Reads [JoggingBloc], [SystemLifecycleCubit], and
/// [MachineConfigurationCubit] from context.
class DefaultJogControls extends StatelessWidget {
  const DefaultJogControls({super.key});

  @override
  Widget build(BuildContext context) {
    final jogging = context.read<JoggingBloc>();
    // The jogging bloc publishes the rule's verdict whenever any fact it
    // reads changes: the machine state, the run's phase, the record.
    return StreamBuilder<bool>(
      stream: jogging.jogAvailableChanges,
      initialData: jogging.jogAvailable,
      builder: (context, availability) {
        return BlocBuilder<SystemLifecycleCubit, SystemLifecycleState>(
          builder: (context, lifecycleState) {
            return BlocBuilder<JoggingBloc, JoggingState>(
              builder: (context, joggingState) {
                return BlocBuilder<
                  MachineConfigurationCubit,
                  MachineConfigurationState
                >(
                  buildWhen: (prev, next) =>
                      _hasEnvelopeOf(prev) != _hasEnvelopeOf(next) ||
                      _homingEnableOf(prev) != _homingEnableOf(next),
                  builder: (context, configState) {
                    // The jogging bloc's rule, the one that refuses a jog
                    // request (§spec:jogging).
                    final canJog =
                        joggingState is! JoggingDisabled &&
                        (availability.data ?? false);
                    final homingRefusal = SafetyValidator.holdJogRefusal(
                      homingEnabled: _homingEnableOf(configState),
                      isHomed: lifecycleState.isHomed,
                    );
                    final continuousAvailable =
                        canJog &&
                        homingRefusal == null &&
                        _hasEnvelopeOf(configState);

                    final settings = joggingState.settings;
                    final mode = settings.mode;
                    final selectedDistanceValue =
                        settings.selectedDistance.value;
                    final selectedZDistanceValue =
                        settings.selectedZDistance.value;
                    final selectedRatePercent = settings.selectedRatePercent;
                    final secondaryTextStyle = context.workbenchTheme.labelText
                        .copyWith(
                          color: context.workbenchTheme.descriptionForeground,
                        );

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const _LimitRecoveryBanner(),
                        _JogModeToggle(
                          canJog: canJog,
                          continuousAvailable: continuousAvailable,
                          unavailableReason:
                              homingRefusal ??
                              'Continuous jog waits for the controller to '
                                  'report its travel limits.',
                          mode: mode,
                        ),
                        const SizedBox(
                          height: WorkbenchLayoutConstants.spacingSize160,
                        ),

                        // ── XY section ──
                        Text(
                          _xySecondaryLabel(mode),
                          style: secondaryTextStyle,
                        ),
                        const SizedBox(
                          height: WorkbenchLayoutConstants.spacingSize80,
                        ),
                        if (mode == JogMode.discrete)
                          JogDistanceSelector(
                            selectedDistance: selectedDistanceValue,
                            canJog: canJog,
                          )
                        else
                          JogPercentSelector(
                            selectedPercent: selectedRatePercent,
                            canJog: canJog,
                          ),
                        const SizedBox(
                          height: WorkbenchLayoutConstants.spacingSize80,
                        ),
                        XYJogPad(
                          canJog: canJog,
                          mode: mode,
                          selectedDistance: selectedDistanceValue,
                          selectedRatePercent: selectedRatePercent,
                        ),

                        const SizedBox(
                          height: WorkbenchLayoutConstants.spacingSize160,
                        ),

                        // ── Z section ──
                        Text(_zSecondaryLabel(mode), style: secondaryTextStyle),
                        const SizedBox(
                          height: WorkbenchLayoutConstants.spacingSize80,
                        ),
                        if (mode == JogMode.discrete)
                          ZDistanceSelector(
                            selectedZDistance: selectedZDistanceValue,
                            canJog: canJog,
                          )
                        else
                          JogPercentSelector(
                            selectedPercent: selectedRatePercent,
                            canJog: canJog,
                          ),
                        const SizedBox(
                          height: WorkbenchLayoutConstants.spacingSize80,
                        ),
                        ZDirectionButtons(
                          canJog: canJog,
                          mode: mode,
                          selectedZDistance: selectedZDistanceValue,
                          selectedRatePercent: selectedRatePercent,
                        ),
                      ],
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

  static String _xySecondaryLabel(JogMode mode) => mode == JogMode.discrete
      ? 'XY Jog Distance (mm)'
      : 'XY Jog Rate (% of axis max)';

  static String _zSecondaryLabel(JogMode mode) => mode == JogMode.discrete
      ? 'Z Jog Distance (mm)'
      : 'Z Jog Rate (% of axis max)';

  /// Whether the machine config has reported the travel limits the work
  /// envelope is built from (`$130/$131/$132`).
  static bool? _homingEnableOf(MachineConfigurationState state) =>
      switch (state) {
        MachineConfigurationUpdated(:final configuration) =>
          configuration.homingEnable,
        MachineConfigurationInitial() => null,
      };

  static bool _hasEnvelopeOf(MachineConfigurationState state) {
    return switch (state) {
      MachineConfigurationUpdated(:final configuration) =>
        configuration.hasWorkEnvelope,
      MachineConfigurationInitial() => false,
    };
  }
}

/// Limit-override recovery affordance (§spec:linuxcnc-display-supplant).
///
/// Shown while a limit is tripped ([MachineSafetyCubit.limitTriggered])
/// and the lifecycle advertises [MachineCapability.canOverrideLimits],
/// which a backend does when it carries [OverrideLimitsCommand]. A tripped
/// soft limit inhibits jogging, so without this the operator is wedged.
/// Pressing it sends the command, which clears the inhibit for one
/// recovery move; the operator then jogs back inside and the override
/// re-arms on the next homing. LinuxCNC advertises the capability and
/// grblHAL does not: grblHAL clears a limit alarm through its own unlock
/// flow.
class _LimitRecoveryBanner extends StatelessWidget {
  const _LimitRecoveryBanner();

  @override
  Widget build(BuildContext context) {
    // The lifecycle emits with every machine mode; the banner reads only
    // whether the override is offered (§spec:widget-rebuild-scope).
    final offered = context.select(
      (SystemLifecycleCubit cubit) => cubit.state.lifecycle.capabilities
          .contains(MachineCapability.canOverrideLimits),
    );
    return BlocBuilder<MachineSafetyCubit, MachineSafetyState>(
      buildWhen: (prev, next) => _limitOf(prev) != _limitOf(next),
      builder: (context, safetyState) {
        final comm = context.read<CommunicationService>();
        if (!offered || _limitOf(safetyState) != true) {
          return const SizedBox.shrink();
        }
        final theme = context.workbenchTheme;
        return Padding(
          padding: const EdgeInsets.only(
            bottom: WorkbenchLayoutConstants.spacingSize160,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Limit tripped — override to jog back inside.',
                  style: theme.labelText.copyWith(
                    color: theme.warningForeground,
                  ),
                ),
              ),
              const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
              FilledButton(
                onPressed: () =>
                    comm.sendTypedCommand(const OverrideLimitsCommand()),
                style: semanticButtonStyle(context, ButtonRole.neutral),
                child: const Text('Override limits'),
              ),
            ],
          ),
        );
      },
    );
  }

  static bool? _limitOf(MachineSafetyState state) => switch (state) {
    final MachineSafetyUpdated updated => updated.limitTriggered,
    MachineSafetyInitial() => null,
  };
}

/// Single-select [SegmentedButton] for [JogMode]. The Continuous
/// segment is disabled — with a tooltip — when the machine has no
/// usable envelope (typically: unhomed), since the hold-jog mechanism
/// can't compute envelope-edge distance without it.
///
/// @spec §spec:jogging — Step / Continuous is a radio choice, not a primary
/// action; the neutral segmented highlight (themed in §spec:workbench-chrome-vscode-button) marks the
/// selection without the primary-action blue. When the machine can't
/// jog at all, both segments disable so the control reflects state.
class _JogModeToggle extends StatelessWidget {
  final bool canJog;
  final bool continuousAvailable;

  /// Why the Continuous segment is disabled, shown as its tooltip.
  final String unavailableReason;
  final JogMode mode;

  const _JogModeToggle({
    required this.canJog,
    required this.continuousAvailable,
    required this.unavailableReason,
    required this.mode,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: SegmentedButton<JogMode>(
        segments: [
          const ButtonSegment(value: JogMode.discrete, label: Text('Step')),
          ButtonSegment(
            value: JogMode.continuous,
            label: const Text('Continuous'),
            enabled: continuousAvailable,
            tooltip: continuousAvailable ? null : unavailableReason,
          ),
        ],
        selected: {mode},
        showSelectedIcon: false,
        // The whole control is inert when the machine can't jog; the
        // Continuous segment additionally disables when unhomed.
        onSelectionChanged: canJog
            ? (selection) => context.read<JoggingBloc>().add(
                JoggingSettingsUpdated(mode: selection.first),
              )
            : null,
      ),
    );
  }
}
