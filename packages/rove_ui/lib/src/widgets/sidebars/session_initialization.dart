import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../../theming/semantic_button_style.dart';
import '../section_content.dart';

/// Session Initialization view-stack spec: two height-apportioned panes
/// (§spec:workbench-shell-ui-primitives). The container renders each
/// descriptor's [title] as the pane header and wraps each expanded body in
/// its own scroll view, so the pane bodies own only their content inset.
///
/// Session Initialization owns the machine bring-up stage
/// (§spec:activity-workflow); workpiece positioning lives in the
/// Workpiece Setup activity:
/// - Connection = Device Connection + Machine Power (capability-gated)
/// - Homing = Machine Homing
WorkbenchViewContainerSpec sessionInitializationSpec() =>
    const WorkbenchViewContainerSpec(
      views: [
        WorkbenchViewDescriptor(
          id: 'connection',
          title: 'Connection',
          infoTooltip: 'Configure CNC router connection settings',
          bodyBuilder: _connectionBody,
        ),
        WorkbenchViewDescriptor(
          id: 'homing',
          title: 'Homing',
          infoTooltip: 'Initialize machine position by homing all axes',
          bodyBuilder: _homingBody,
        ),
      ],
    );

Widget _connectionBody(BuildContext context) => const _ConnectionPane();
Widget _homingBody(BuildContext context) => const _HomingPane();

/// Each pane body sits flush under the container-owned header and owns its
/// padding — the container adds none. Preserves the former sidebar content
/// inset.
const _paneInset = EdgeInsets.all(WorkbenchLayoutConstants.spacingSize160);

/// Thin public host retained for existing widget tests, which mount
/// [SessionInitialization] directly. Renders the two panes via the same
/// container the primary sidebar uses, so the headers/collapse behaviour
/// match production. Production wires the panes through
/// [sessionInitializationSpec].
class SessionInitialization extends StatelessWidget {
  const SessionInitialization({super.key});

  @override
  Widget build(BuildContext context) {
    return WorkbenchViewContainer(views: sessionInitializationSpec().views);
  }
}

// ── Connection pane ─────────────────────────────────────────────────────────

/// Device Connection (primary) plus capability-gated Machine Power. Machine
/// Power self-hides on grblHAL (no power capability), so no empty subsection
/// label shows there.
class _ConnectionPane extends StatelessWidget {
  const _ConnectionPane();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: _paneInset,
      child: Column(
        crossAxisAlignment: .start,
        children: [
          _buildDeviceConnection(context),
          // Machine Power — renders only when a power capability is present
          // (LinuxCNC); grblHAL advertises none, so this collapses to nothing.
          // Sits below connection because power-on is the precondition for
          // homing (§spec:machine-enable-power-control).
          _buildMachinePower(context),
        ],
      ),
    );
  }
}

/// The device-connection block (§spec:profile-readiness). Two persistent
/// controls — a profile selector and a connect/disconnect button —
/// present whenever at least one profile exists. Neither appears or
/// disappears with lifecycle state; their *enabled* state and the
/// button's *label* derive from the composed [ProfileManagementBloc] ×
/// [SystemLifecycleState] condition. When no profile exists, the block
/// collapses to a single "Create Profile" affordance.
Widget _buildDeviceConnection(BuildContext context) {
  return BlocBuilder<ProfileManagementBloc, ProfileManagementState>(
    builder: (context, profileState) {
      // No profiles exist — prompt creation. There is nothing to select
      // or connect to, so neither persistent control renders.
      if (profileState is ProfileManagementEmpty) {
        return SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: () => _showNewProfileDialog(context),
            icon: const Icon(Symbols.add_rounded),
            label: const Text('Create Profile'),
            style: semanticButtonStyle(context, ButtonRole.primaryAction),
          ),
        );
      }

      // Loaded-family states carry the profile list and the active
      // profile; initial/loading carry neither. Treat the latter as a
      // not-yet-loaded selector with no active profile.
      final profiles = profileState.profiles;
      final activeProfile = profileState.activeProfile;

      return BlocBuilder<SystemLifecycleCubit, SystemLifecycleState>(
        builder: (context, lifecycleState) {
          final lifecycle = lifecycleState.lifecycle;
          return Column(
            crossAxisAlignment: .start,
            children: [
              _buildProfileSelector(
                context,
                profiles: profiles,
                activeProfile: activeProfile,
                lifecycle: lifecycle,
              ),
              const SizedBox(height: WorkbenchLayoutConstants.spacingSize80),
              _buildConnectionButton(
                context,
                activeProfile: activeProfile,
                lifecycle: lifecycle,
              ),
            ],
          );
        },
      );
    },
  );
}

/// Persistent profile selector. Always names the active profile;
/// enabled only while disconnected so the operator switches machines by
/// tapping (§req:user-stories). Disabled once connecting/operational —
/// the binding is fixed for the live session — but still names the
/// active profile so the connection surface answers "which machine?".
Widget _buildProfileSelector(
  BuildContext context, {
  required List<MachineProfile> profiles,
  required MachineProfile? activeProfile,
  required SystemLifecycle lifecycle,
}) {
  final isEnabled = lifecycle.mayChangeActiveProfile;
  return SizedBox(
    width: double.infinity,
    child: DropdownButton<MachineProfile>(
      isExpanded: true,
      isDense: true,
      value: activeProfile,
      hint: const Text('Select a profile'),
      items: profiles
          .map(
            (profile) => DropdownMenuItem<MachineProfile>(
              value: profile,
              child: Text(profile.name),
            ),
          )
          .toList(),
      onChanged: isEnabled
          ? (selected) {
              if (selected != null) {
                context.read<ProfileManagementBloc>().add(
                  ProfileManagementSwitchRequested(selected.id),
                );
              }
            }
          : null,
    ),
  );
}

/// Persistent connect/disconnect button. Labels are static verbs —
/// "Connect"/"Disconnect" — not profile-qualified; the noun lives in
/// the adjacent selector (§spec:profile-readiness). Transient phases keep
/// their lifecycle-driven "Connecting…"/"Initializing…" text.
Widget _buildConnectionButton(
  BuildContext context, {
  required MachineProfile? activeProfile,
  required SystemLifecycle lifecycle,
}) {
  final phase = lifecycle.phase;
  final isOperational = lifecycle.isOperational;

  final String buttonText;
  if (phase == .connecting) {
    buttonText = 'Connecting...';
  } else if (phase == .initializing) {
    buttonText = 'Initializing...';
  } else if (isOperational) {
    buttonText = 'Disconnect';
  } else {
    buttonText = 'Connect';
  }

  // Connect needs an active profile to dial; disconnect is always
  // available while operational. Transient phases are inert.
  final isButtonEnabled =
      isOperational || (phase == .disconnected && activeProfile != null);

  // Connect is a primary action (no motion); Disconnect is a neutral
  // session control — not red. Red is reserved for motion-halt
  // (§spec:action-button-semantic-roles), so disconnect must not read as
  // an emergency response.
  final role = isOperational ? ButtonRole.neutral : ButtonRole.primaryAction;

  return SizedBox(
    width: double.infinity,
    child: FilledButton.icon(
      onPressed: isButtonEnabled
          ? (isOperational
                ? () => _disconnectDevice(context)
                : () =>
                      _connectDevice(context, activeProfile!.controllerAddress))
          : null,
      icon: Icon(
        isOperational ? Symbols.wifi_off_rounded : Symbols.wifi_rounded,
      ),
      label: Text(buttonText),
      style: semanticButtonStyle(context, role),
    ),
  );
}

/// Machine Power control (§spec:machine-enable-power-control). Capability-gated: renders only when a
/// machine-power capability is present (LinuxCNC). grblHAL advertises
/// none, so [MachinePowerUnavailable] collapses the section to nothing —
/// the UI never tests backend type (§spec:machine-state-abstraction, §spec:linuxcnc-jog-control).
///
/// Three live modes: Enable (machine off / E-stop cleared), Disable
/// (machine on), and an E-stop-blocked report when a physical E-stop
/// holds the machine. The mode reflects live state from
/// [MachinePowerCubit]; the button is inert during the transient
/// power-up sequence.
Widget _buildMachinePower(BuildContext context) {
  return BlocBuilder<MachinePowerCubit, MachinePowerState>(
    builder: (context, powerState) {
      if (powerState is MachinePowerUnavailable) {
        return const SizedBox.shrink();
      }

      // Subsection label only shows when Machine Power renders — the early
      // return above keeps grblHAL from showing an empty "Machine Power" head.
      return Padding(
        padding: const EdgeInsets.only(
          top: WorkbenchLayoutConstants.spacingSize240,
        ),
        child: RoveSubsection(
          title: 'Machine Power',
          child: _buildMachinePowerBody(context, powerState),
        ),
      );
    },
  );
}

Widget _buildMachinePowerBody(
  BuildContext context,
  MachinePowerState powerState,
) {
  final (
    String label,
    IconData icon,
    VoidCallback? onPressed,
  ) = switch (powerState) {
    MachinePowerEnable() || MachinePowerEStopBlocked() => (
      'Enable',
      Symbols.power_settings_new_rounded,
      () => _enableMachine(context),
    ),
    MachinePowerDisable() => (
      'Disable',
      Symbols.power_off_rounded,
      () => _disableMachine(context),
    ),
    // Transient power-up: button inert until live state resolves.
    MachinePowerEnabling() => (
      'Enabling…',
      Symbols.power_settings_new_rounded,
      null,
    ),
    // Handled by the caller (_buildMachinePower returns early); fail loud
    // rather than render a dead button if that guard is ever removed.
    MachinePowerUnavailable() => throw StateError(
      'MachinePowerUnavailable is handled by _buildMachinePower',
    ),
  };

  return Column(
    crossAxisAlignment: .start,
    children: [
      SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          onPressed: onPressed,
          icon: Icon(icon),
          label: Text(label),
          // Energizing or de-energizing the drives is a deliberate
          // session-control action, not motion — neutral, not red.
          style: semanticButtonStyle(context, ButtonRole.primaryAction),
        ),
      ),
      if (powerState is MachinePowerEStopBlocked) ...[
        const SizedBox(height: WorkbenchLayoutConstants.spacingSize80),
        Container(
          padding: const EdgeInsets.all(WorkbenchLayoutConstants.spacingSize80),
          decoration: BoxDecoration(
            color: context.workbenchTheme.warningBackgroundSubtle,
            border: Border.fromBorderSide(
              BorderSide(color: context.workbenchTheme.warningBorderMuted),
            ),
            borderRadius: WorkbenchLayoutConstants.controlsRadius,
          ),
          child: Row(
            children: [
              Icon(
                Symbols.warning_rounded,
                size: WorkbenchLayoutConstants.iconMd,
                color: context.workbenchTheme.warningForeground,
              ),
              const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
              Expanded(
                child: Text(
                  'Release the hardware E-stop, then try again.',
                  style: context.workbenchTheme.captionText.copyWith(
                    color: context.workbenchTheme.warningForeground,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    ],
  );
}

// ── Homing pane ─────────────────────────────────────────────────────────────

/// Machine Homing. Single part — no subsection label.
class _HomingPane extends StatelessWidget {
  const _HomingPane();

  @override
  Widget build(BuildContext context) {
    return Padding(padding: _paneInset, child: _buildMachineHoming());
  }
}

Widget _buildMachineHoming() {
  return BlocBuilder<SystemLifecycleCubit, SystemLifecycleState>(
    builder: (context, lifecycleState) {
      return BlocBuilder<HomingBloc, HomingState>(
        builder: (context, homingState) {
          final isEnabled = HomingBloc.canHome(lifecycleState, homingState);

          return SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: isEnabled ? () => _homeMachine(context) : null,
              icon: const Icon(Symbols.home_rounded),
              label: const Text('Home Machine'),
              // Homing is a bounded autonomous reposition the operator
              // watches — caution outline, not primary-blue (§spec:action-button-semantic-roles).
              style: semanticButtonStyle(context, ButtonRole.repositionMotion),
            ),
          );
        },
      );
    },
  );
}

// ── Action handlers ─────────────────────────────────────────────────────────

void _connectDevice(BuildContext context, String controllerAddress) {
  context.read<SystemLifecycleCubit>().connect(controllerAddress);
}

void _disconnectDevice(BuildContext context) {
  context.read<SystemLifecycleCubit>().disconnect();
}

void _homeMachine(BuildContext context) {
  context.read<HomingBloc>().add(const HomingRequested());
}

void _enableMachine(BuildContext context) {
  context.read<MachinePowerCubit>().enable();
}

void _disableMachine(BuildContext context) {
  context.read<MachinePowerCubit>().disable();
}

void _showNewProfileDialog(BuildContext context) {
  final bloc = context.read<ProfileManagementBloc>();
  final nameController = TextEditingController();
  final addressController = TextEditingController();

  showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: context.workbenchTheme.dropdownBackground,
      title: Text(
        'Create New Profile',
        style: context.workbenchTheme.labelText,
      ),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: .min,
          children: [
            TextField(
              controller: nameController,
              decoration: const InputDecoration(
                labelText: 'Profile Name',
                hintText: 'e.g., My CNC Router',
              ),
              style: context.workbenchTheme.bodyText,
            ),
            const SizedBox(height: WorkbenchLayoutConstants.spacingSize160),
            TextField(
              controller: addressController,
              decoration: const InputDecoration(
                labelText: 'Controller Address',
                hintText: 'ws://192.168.1.100:80',
              ),
              style: context.workbenchTheme.bodyText,
            ),
            const SizedBox(height: WorkbenchLayoutConstants.spacingSize120),
            Text(
              'Enter the WebSocket address of your CNC controller.\n'
              'This is usually ws://[IP_ADDRESS]:80',
              style: context.workbenchTheme.captionText,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('Cancel', style: context.workbenchTheme.captionText),
        ),
        FilledButton(
          onPressed: () {
            final name = nameController.text.trim();
            final address = addressController.text.trim();

            if (name.isNotEmpty && address.isNotEmpty) {
              bloc.add(
                ProfileManagementCreateRequested(
                  name: name,
                  controllerAddress: address,
                ),
              );
              Navigator.of(context).pop();
            }
          },
          style: semanticButtonStyle(context, ButtonRole.primaryAction),
          child: Text('Create', style: context.workbenchTheme.labelText),
        ),
      ],
    ),
  );
}
