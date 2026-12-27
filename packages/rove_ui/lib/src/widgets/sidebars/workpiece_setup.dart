import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:gcode_core/gcode_core.dart' as cnc;
import 'package:logging/logging.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../../slots/slot_id.dart';
import '../../slots/slot_registry.dart';
import '../../theming/semantic_button_style.dart';
import '../jog_controls/default_jog_controls.dart';
import '../section_content.dart';

final _log = Logger('WorkpieceSetup');

/// Workpiece Setup view-stack spec: three height-apportioned panes
/// (§spec:workbench-shell-ui-primitives). The container renders each
/// descriptor's [title] as the pane header and wraps each expanded body in
/// its own scroll view, so the pane bodies own only their content inset.
///
/// The panes follow the operator's setup sequence (§spec:activity-workflow):
/// - Manual Control = Jog Controls + Navigation
/// - Probe = probe the work surface
/// - Work Coordinates = set work-coordinate origins (WCS zeroing)
WorkbenchViewContainerSpec workpieceSetupSpec() =>
    const WorkbenchViewContainerSpec(
      views: [
        WorkbenchViewDescriptor(
          id: 'manual-control',
          title: 'Manual Control',
          infoTooltip: 'Manually move machine axes for positioning',
          bodyBuilder: _manualControlBody,
        ),
        WorkbenchViewDescriptor(
          id: 'probe',
          title: 'Probe',
          infoTooltip: 'Probe the work surface',
          bodyBuilder: _probeBody,
        ),
        WorkbenchViewDescriptor(
          id: 'work-coordinates',
          title: 'Work Coordinates',
          infoTooltip: 'Set work coordinate origins',
          bodyBuilder: _workCoordinatesBody,
        ),
      ],
    );

/// Secondary side-bar spec showing the Manual Control pane on its own
/// (§spec:ui-layout, View menu parity). The secondary has no activity bar, so
/// the host assigns this container directly; `mergeSingleView` renders the pane
/// as a full-body sidebar without a collapsible header. The pane is the same
/// one Workpiece Setup hosts — sharing the descriptor keeps a single source.
WorkbenchViewContainerSpec manualControlSpec() =>
    const WorkbenchViewContainerSpec(
      // Labels the secondary side bar's title-row tab. Only a container the
      // activity bar lists can leave this null and inherit its activity-item
      // label; the secondary bar has no activity bar, so an untitled member
      // renders a blank tab (workbench_shell §spec:secondary-sidebar).
      title: 'Manual Control',
      views: [
        WorkbenchViewDescriptor(
          id: 'manual-control',
          title: 'Manual Control',
          infoTooltip: 'Manually move machine axes for positioning',
          bodyBuilder: _manualControlBody,
        ),
      ],
      mergeSingleView: true,
    );

Widget _manualControlBody(BuildContext context) => const _ManualControlPane();
Widget _probeBody(BuildContext context) => const _ProbePane();
Widget _workCoordinatesBody(BuildContext context) =>
    const _WorkCoordinatesPane();

/// Each pane body sits flush under the container-owned header and owns its
/// padding — the container adds none. Preserves the former sidebar content
/// inset.
const _paneInset = EdgeInsets.all(WorkbenchLayoutConstants.spacingSize160);

/// Thin public host retained for widget tests, which mount [WorkpieceSetup]
/// directly. Renders the three panes via the same container the primary
/// sidebar uses, so the headers/collapse behaviour match production.
/// Production wires the panes through [workpieceSetupSpec].
class WorkpieceSetup extends StatelessWidget {
  const WorkpieceSetup({super.key});

  @override
  Widget build(BuildContext context) {
    return WorkbenchViewContainer(views: workpieceSetupSpec().views);
  }
}

// ── Manual Control pane ─────────────────────────────────────────────────────

/// Jog Controls plus Navigation. The jog pad is extension-slot-overridable
/// ([SlotId.jogControls]); Navigation is a sibling subsection so a pro-edition
/// override replaces only the pad, never Navigation. (§spec:extension-model)
class _ManualControlPane extends StatelessWidget {
  const _ManualControlPane();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: _paneInset,
      child: Column(
        crossAxisAlignment: .start,
        children: [
          RoveSubsection(title: 'Jog Controls', child: _buildJogPad(context)),
          const SizedBox(height: WorkbenchLayoutConstants.spacingSize240),
          // Manual spindle and coolant for tool setup and warm-up
          // (§spec:linuxcnc-display-supplant).
          RoveSubsection(
            title: 'Spindle & Coolant',
            child: _buildSpindleCoolant(context),
          ),
          const SizedBox(height: WorkbenchLayoutConstants.spacingSize240),
          // Navigation is a sibling of the jog pad so SlotId.jogControls
          // overrides only the jog pad, never Navigation. (§spec:extension-model)
          RoveSubsection(title: 'Navigation', child: _buildNavigation()),
        ],
      ),
    );
  }
}

/// Default manual spindle speed (RPM) for warm-up and tool setup. A fixed
/// safe value keeps the control a single gesture; precise speeds go through
/// MDI (§spec:mdi-console).
const double _manualSpindleRpm = 12000;

/// Manual spindle and coolant controls (§spec:linuxcnc-display-supplant).
///
/// Spindle, flood and mist toggles send the typed
/// [ManualSpindleCommand] and [CoolantCommand]. A control is enabled while
/// the lifecycle advertises its capability, which a backend does when it
/// carries the command: LinuxCNC advertises both and grblHAL neither. Live
/// state reads back from the safety projection (spindle running, coolant
/// active).
Widget _buildSpindleCoolant(BuildContext context) {
  return BlocBuilder<SystemLifecycleCubit, SystemLifecycleState>(
    builder: (context, lifecycleState) {
      // The lifecycle holds what the machine can do, and holds nothing
      // while it is not operational (§spec:state-management).
      final capabilities = lifecycleState.lifecycle.capabilities;
      final spindleSends = capabilities.contains(
        MachineCapability.canManualSpindle,
      );
      final coolantSends = capabilities.contains(
        MachineCapability.canManualCoolant,
      );
      return BlocBuilder<MachineSafetyCubit, MachineSafetyState>(
        builder: (context, safetyState) {
          final projection = switch (safetyState) {
            MachineSafetyUpdated(:final projection) => projection,
            MachineSafetyInitial() => const SafetyProjectionUpdate(),
          };
          final spindleRunning = projection.spindleRunning ?? false;
          final floodActive = projection.floodActive ?? false;
          final mistActive = projection.mistActive ?? false;
          final comm = context.read<CommunicationService>();
          return SizedBox(
            width: double.infinity,
            child: SegmentedButton<_ManualOutput>(
              multiSelectionEnabled: true,
              emptySelectionAllowed: true,
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: .spindle,
                  label: const Text('Spindle'),
                  enabled: spindleSends,
                ),
                ButtonSegment(
                  value: .flood,
                  label: const Text('Flood'),
                  enabled: coolantSends,
                ),
                ButtonSegment(
                  value: .mist,
                  label: const Text('Mist'),
                  enabled: coolantSends,
                ),
              ],
              selected: {
                if (spindleRunning) _ManualOutput.spindle,
                if (floodActive) _ManualOutput.flood,
                if (mistActive) _ManualOutput.mist,
              },
              onSelectionChanged: spindleSends || coolantSends
                  ? (next) {
                      void send(_ManualOutput output, bool wasOn) {
                        final on = next.contains(output);
                        if (on == wasOn) return;
                        comm.sendTypedCommand(output.command(on: on));
                      }

                      send(.spindle, spindleRunning);
                      send(.flood, floodActive);
                      send(.mist, mistActive);
                    }
                  : null,
            ),
          );
        },
      );
    },
  );
}

/// The outputs the operator switches by hand. Each is one segment of a
/// multi-select selector, lit while the controller reports it on, so the
/// three share one pattern. A press sends only the output that changed.
enum _ManualOutput {
  spindle,
  flood,
  mist;

  /// The command that turns this output [on] or off. The spindle starts
  /// clockwise at the fixed manual speed.
  MachineCommand command({required bool on}) => switch (this) {
    spindle => ManualSpindleCommand(
      on ? .clockwise : .off,
      rpm: on ? _manualSpindleRpm : null,
    ),
    flood => CoolantCommand(.flood, on: on),
    mist => CoolantCommand(.mist, on: on),
  };
}

/// The jog pad — replaceable via [SlotId.jogControls]. Scope is limited
/// to the pad itself; Navigation is rendered as a sibling so a
/// pro-edition override does not accidentally replace it. (§spec:extension-model)
Widget _buildJogPad(BuildContext context) {
  final override = context.read<SlotRegistry>().build(context, .jogControls);
  if (override != null) return override;
  return const DefaultJogControls();
}

/// Navigation section — destination buttons backed by clearance routes.
/// Rendered independently of the jog pad slot so pro overrides cannot
/// suppress it.
Widget _buildNavigation() {
  return BlocBuilder<ProfileManagementBloc, ProfileManagementState>(
    builder: (context, profileState) {
      if (profileState.activeProfile == null) {
        return Text(
          'Create a profile in Settings to enable named destinations.',
          style: context.workbenchTheme.captionText.copyWith(
            color: context.workbenchTheme.descriptionForeground,
          ),
        );
      }

      return BlocBuilder<RouteManagementCubit, RouteManagementState>(
        builder: (context, routeState) {
          if (routeState is! RouteManagementLoaded ||
              routeState.destinations.isEmpty) {
            return const SizedBox.shrink();
          }
          final navigationDestinations = routeState.destinations;
          // The route cubit's verdict, the one that refuses a drive: one
          // drive at a time, under the jog rule, on a homed machine
          // (§spec:state-management, §spec:route-management).
          final refusal = routeState.driveRefusal;

          // Two-column grid of equal-width cells. Expanded gives every
          // button the same width regardless of label length, so variable
          // profile names don't snaggletooth the row the way a
          // content-sized Wrap did.
          Widget cell(int index) => _buildDestinationButtonWithRoute(
            context,
            navigationDestinations[index],
            routed: routeState.hasRouteTo(navigationDestinations[index]),
            mayDrive: refusal == null,
          );

          return Column(
            children: [
              // A route is a run of G53 rapids, and grblHAL's soft limits
              // bound only homed axes, so a route waits for the controller
              // to report the machine homed (§spec:route-management).
              if (refusal == RouteDriveRefusal.notHomed) ...[
                Text(
                  'Routes wait for the controller to report the '
                  'machine homed.',
                  style: context.workbenchTheme.captionText.copyWith(
                    color: context.workbenchTheme.descriptionForeground,
                  ),
                ),
                const SizedBox(height: WorkbenchLayoutConstants.spacingSize80),
              ],
              for (var i = 0; i < navigationDestinations.length; i += 2) ...[
                if (i > 0)
                  const SizedBox(
                    height: WorkbenchLayoutConstants.spacingSize80,
                  ),
                Row(
                  children: [
                    Expanded(child: cell(i)),
                    const SizedBox(
                      width: WorkbenchLayoutConstants.spacingSize80,
                    ),
                    Expanded(
                      child: i + 1 < navigationDestinations.length
                          ? cell(i + 1)
                          : const SizedBox.shrink(),
                    ),
                  ],
                ),
              ],
            ],
          );
        },
      );
    },
  );
}

Widget _buildDestinationButtonWithRoute(
  BuildContext context,
  Destination destination, {
  required bool routed,
  required bool mayDrive,
}) {
  // Executing a route drives the machine autonomously along a clearance
  // path (§spec:route-management) — a bounded reposition when armed (repositionMotion); a
  // neutral, inert tile when offline or routeless (§spec:action-button-semantic-roles). The route's
  // distance/time estimate is intentionally not shown: a live figure
  // embedded in a button reads as noise, and the touch-first UI has no
  // reliable hover affordance to tuck it behind. The label is a single
  // line, elided so variable-length profile names can't snaggletooth the
  // grid (the equal-width cell is supplied by the caller's layout).
  final isArmed = routed && mayDrive;
  return FilledButton(
    onPressed: isArmed
        ? () => _executeRouteToDestination(context, destination)
        : null,
    style: semanticButtonStyle(
      context,
      isArmed ? ButtonRole.repositionMotion : ButtonRole.neutral,
    ),
    child: Text(
      destination.label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
  );
}

Future<void> _executeRouteToDestination(
  BuildContext context,
  Destination destination,
) async {
  // The cubit builds the route at execution time, so it starts where the
  // machine is, and asks the controller for a controller destination
  // first, so it ends where the controller holds the position
  // (§spec:route-management, §spec:derived-state).
  final useCase = context.read<ClearanceRouteExecutionUseCase>();
  final journal = context.read<EventJournal>();
  _log.info('Driving route to ${destination.label}');

  final outcome = await context.read<RouteManagementCubit>().drive(
    destination,
    useCase.execute,
  );

  // Each drive of this destination supersedes the last one's outcome.
  final subject = EventSubject(EventKind.routeDrive, destination.label);
  final taskId = 'route:${destination.label}';
  switch (outcome) {
    case RouteDriveSent(:final commandsSent):
      journal.publish(
        OperatorEvent(
          subject: subject,
          source: .routes,
          summary:
              'Route to ${destination.label} complete '
              '($commandsSent commands sent)',
          deliver: true,
        ),
      );
    case RouteDriveRefused(:final reason):
      _log.warning('Route to ${destination.label} refused: $reason');
      final summary = 'Route to ${destination.label} not driven: $reason';
      journal.publish(
        OperatorEvent(
          subject: subject,
          source: .routes,
          summary: summary,
          attention: UserTask(
            id: taskId,
            type: .error,
            source: .routes,
            title: 'Route Not Driven',
            description: summary,
            defaultAction: dismissAction,
          ),
          deliver: true,
        ),
      );
  }
}

// ── Probe pane ──────────────────────────────────────────────────────────────

/// Probe the work surface. Single part — the pane header is its title.
class _ProbePane extends StatelessWidget {
  const _ProbePane();

  @override
  Widget build(BuildContext context) {
    return Padding(padding: _paneInset, child: _buildProbe(context));
  }
}

Widget _buildProbe(BuildContext context) {
  // Default probe settings (no longer dependent on JogControllerBloc)
  const double probeDistance = 25.0; // Default 25mm probe distance
  const double probeFeedRate = 100.0; // Default 100 mm/min feed rate

  return Column(
    crossAxisAlignment: .start,
    children: [
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: .start,
              children: [
                Text(
                  'Distance (mm)',
                  style: context.workbenchTheme.captionText,
                ),
                const SizedBox(height: WorkbenchLayoutConstants.spacingSize40),
                Text(
                  probeDistance.toStringAsFixed(1),
                  style: context.workbenchTheme.valueText,
                ),
              ],
            ),
          ),
          const SizedBox(width: WorkbenchLayoutConstants.spacingSize240),
          Expanded(
            child: Column(
              crossAxisAlignment: .start,
              children: [
                Text('Feed Rate', style: context.workbenchTheme.captionText),
                const SizedBox(height: WorkbenchLayoutConstants.spacingSize40),
                Text(
                  probeFeedRate.toStringAsFixed(0),
                  style: context.workbenchTheme.valueText,
                ),
              ],
            ),
          ),
        ],
      ),

      const SizedBox(height: WorkbenchLayoutConstants.spacingSize160),

      BlocBuilder<SystemLifecycleCubit, SystemLifecycleState>(
        builder: (context, lifecycleState) {
          final lifecycle = lifecycleState.lifecycle;
          final canProbe =
              lifecycle is SystemLifecycleOperational &&
              lifecycle.capabilities.contains(MachineCapability.canRunProgram);

          return SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: canProbe ? _probeWorkSurface : null,
              icon: const Icon(Symbols.height_rounded),
              label: const Text('Probe Work Surface'),
              // A manual jog plus a short canned cycle, within the
              // tracking window — attended motion, not autonomous amber
              // (§spec:action-button-semantic-roles).
              style: semanticButtonStyle(context, ButtonRole.attendedMotion),
            ),
          );
        },
      ),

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
                'Ensure probe is connected and positioned above work surface',
                style: context.workbenchTheme.captionText.copyWith(
                  color: context.workbenchTheme.warningForeground,
                ),
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

// ── Work Coordinates pane ────────────────────────────────────────────────────

/// Set work-coordinate origins. Single part — the pane header is its title.
class _WorkCoordinatesPane extends StatelessWidget {
  const _WorkCoordinatesPane();

  @override
  Widget build(BuildContext context) {
    return Padding(padding: _paneInset, child: _buildWorkCoordinates(context));
  }
}

Widget _buildWorkCoordinates(BuildContext context) {
  return BlocBuilder<SystemLifecycleCubit, SystemLifecycleState>(
    builder: (context, lifecycleState) {
      // Capability-gated, not backend-gated (§spec:work-coordinate-control,
      // §spec:machine-state-abstraction): the state adapter advertises
      // canSetWorkOffset when the machine is idle and ready to execute
      // G-code — grbl when idle, LinuxCNC when homed and idle. The UI
      // never inspects backend or task mode directly.
      final lifecycle = lifecycleState.lifecycle;
      final canSetWorkOffset =
          lifecycle is SystemLifecycleOperational &&
          lifecycle.capabilities.contains(MachineCapability.canSetWorkOffset);

      return BlocBuilder<MachineCoordinatesCubit, MachineCoordinatesState>(
        buildWhen: (previous, next) => _wcsOf(previous) != _wcsOf(next),
        builder: (context, coordState) {
          // G10 L20 writes the slot it names, so the zero buttons wait for
          // the controller to report the active WCS rather than guess one
          // (§spec:work-zero-setup).
          final wcs = _wcsOf(coordState);
          final canZero = canSetWorkOffset && wcs != null;
          void zero(Set<cnc.Axis> axes) => _setWorkZero(context, axes, wcs!);

          return Column(
            crossAxisAlignment: .start,
            children: [
              _buildWcsSelector(context, canSetWorkOffset),
              const SizedBox(height: WorkbenchLayoutConstants.spacingSize160),
              Text(
                'Set Current Position as Work Zero',
                style: context.workbenchTheme.labelText.copyWith(
                  color: context.workbenchTheme.descriptionForeground,
                ),
              ),
              if (canSetWorkOffset && wcs == null) ...[
                const SizedBox(height: WorkbenchLayoutConstants.spacingSize80),
                Text(
                  'Waiting for the controller to report the active work '
                  'coordinate system.',
                  style: context.workbenchTheme.captionText.copyWith(
                    color: context.workbenchTheme.descriptionForeground,
                  ),
                ),
              ],
              const SizedBox(height: WorkbenchLayoutConstants.spacingSize120),
              Row(
                children: [
                  Expanded(
                    child: _buildZeroButton(
                      context,
                      'X Zero',
                      Symbols.gps_fixed_rounded,
                      () => zero({cnc.Axis.x}),
                      canZero,
                    ),
                  ),
                  const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
                  Expanded(
                    child: _buildZeroButton(
                      context,
                      'Y Zero',
                      Symbols.gps_fixed_rounded,
                      () => zero({cnc.Axis.y}),
                      canZero,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: WorkbenchLayoutConstants.spacingSize80),
              Row(
                children: [
                  Expanded(
                    child: _buildZeroButton(
                      context,
                      'Z Zero',
                      Symbols.gps_fixed_rounded,
                      () => zero({cnc.Axis.z}),
                      canZero,
                    ),
                  ),
                  const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
                  Expanded(
                    child: _buildZeroButton(
                      context,
                      'XYZ Zero',
                      Symbols.gps_fixed_rounded,
                      () => zero({cnc.Axis.x, cnc.Axis.y, cnc.Axis.z}),
                      canZero,
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      );
    },
  );
}

/// The WCS the controller reports active, null until it has.
WorkCoordinateSystem? _wcsOf(MachineCoordinatesState state) => switch (state) {
  final MachineCoordinatesUpdated updated => updated.workCoordinateSystem,
  MachineCoordinatesInitial() => null,
};

/// WCS selector — chip row for G54–G59, highlighting the active system.
Widget _buildWcsSelector(BuildContext context, bool isConnected) {
  return BlocBuilder<ProfileManagementBloc, ProfileManagementState>(
    builder: (context, profileState) {
      if (profileState.activeProfile == null) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Work Coordinate System',
              style: context.workbenchTheme.labelText.copyWith(
                color: context.workbenchTheme.descriptionForeground,
              ),
            ),
            const SizedBox(height: WorkbenchLayoutConstants.spacingSize80),
            Text(
              'Create a profile in Settings to configure work '
              'coordinates.',
              style: context.workbenchTheme.captionText.copyWith(
                color: context.workbenchTheme.descriptionForeground,
              ),
            ),
          ],
        );
      }

      // Coordinates update with every status report; the selector renders
      // only the active system (§spec:widget-rebuild-scope).
      return BlocSelector<
        MachineCoordinatesCubit,
        MachineCoordinatesState,
        int?
      >(
        selector: (coordState) => coordState.workCoordinateSystem?.systemNumber,
        builder: (context, activeSystem) {
          return BlocBuilder<FixtureTableCubit, FixtureTableState>(
            builder: (context, fixtureState) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Work Coordinate System',
                    style: context.workbenchTheme.labelText.copyWith(
                      color: context.workbenchTheme.descriptionForeground,
                    ),
                  ),
                  const SizedBox(
                    height: WorkbenchLayoutConstants.spacingSize80,
                  ),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<int>(
                      // G54–G59 share the chrome's single-select segmented
                      // treatment (§spec:workbench-chrome-vscode-button), the same control the jog ladders
                      // use — no bespoke chip styling. The configured-vs-unset
                      // (hasOffset) distinction is deferred with the rest of
                      // the WCS mechanism work; every slot stays selectable.
                      segments: List.generate(6, (index) {
                        final slot = fixtureState.slots[index];
                        return ButtonSegment<int>(
                          value: index,
                          label: Text(slot?.displayLabel ?? 'G${54 + index}'),
                        );
                      }),
                      selected: activeSystem != null ? {activeSystem} : <int>{},
                      emptySelectionAllowed: true,
                      showSelectedIcon: false,
                      onSelectionChanged: isConnected
                          ? (selection) => _switchWcs(context, selection.first)
                          : null,
                    ),
                  ),
                ],
              );
            },
          );
        },
      );
    },
  );
}

// ignore: unnecessary-nullable
Widget _buildZeroButton(
  BuildContext context,
  String label,
  IconData icon,
  VoidCallback? onPressed,
  bool isConnected,
) {
  // Setting work zero manages the session origin; no machine motion.
  return FilledButton.icon(
    onPressed: isConnected ? onPressed : null,
    icon: Icon(icon, size: WorkbenchLayoutConstants.iconMd),
    label: Text(label),
    style: semanticButtonStyle(context, ButtonRole.neutral),
  );
}

void _switchWcs(BuildContext context, int systemNumber) {
  final wcs = WorkCoordinateSystem(systemNumber: systemNumber);
  _log.info('Switching WCS: ${wcs.gCodeName}');
  // Typed command translated per backend (§spec:work-coordinate-control):
  // grbl text, LinuxCNC MDI. The active WCS reaches the DRO on the next
  // live status report.
  context.read<CommunicationService>().sendTypedCommand(
    SelectWorkCoordinateSystemCommand(wcs),
  );
}

void _setWorkZero(
  BuildContext context,
  Set<cnc.Axis> axes,
  WorkCoordinateSystem wcs,
) {
  _log.info('Setting work zero on ${wcs.gCodeName} for $axes');
  // Typed command translated per backend (§spec:work-coordinate-control):
  // grbl `G10 L20` text, LinuxCNC the same G-code via MDI. The new offset
  // arrives on the next live status report (grbl `WCO:`, LinuxCNC
  // `g5x_offset`), so no follow-up fixture-table `$#` query is fired.
  context.read<CommunicationService>().sendTypedCommand(
    SetWorkZeroCommand(axes: axes, wcs: wcs),
  );
}

void _probeWorkSurface() {
  _log.warning('Probing functionality not yet implemented');
}
