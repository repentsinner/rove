import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../theming/rove_domain_theme.dart';
import '../theming/status_color_providers.dart';

/// Rove status bar — composes [WorkbenchStatusBar] primitives with
/// Rove-specific domain data (connection phase, machine state,
/// performance, user-tasks indicator).
///
/// The shell owns container chrome (height, background, padding,
/// alignment). This widget owns only the domain mapping. Panel-
/// visibility toggling lives in the View menu (see SPEC.md §spec:workbench-shell-ui-primitives
/// item 5), not here.
///
/// **Rebuild scope (§spec:widget-rebuild-scope)**: the bar composes four leaf widgets,
/// each with its own [BlocSelector] that slices only the fields it
/// renders. A connection-phase change no longer rebuilds the
/// performance item, and a performance tick does not rebuild the
/// machine-status item.
class StatusBar extends StatelessWidget {
  final VoidCallback? onUserTasksClick;

  const StatusBar({super.key, this.onUserTasksClick});

  @override
  Widget build(BuildContext context) {
    return WorkbenchStatusBar(
      leading: [
        const _ConnectionStatusItem(),
        const _MachineStatusItem(),
        const _HomedStatusItem(),
        if (onUserTasksClick != null)
          _UserTasksProblemsItem(onTap: onUserTasksClick!),
      ],
      trailing: const [_BugReportAction(), _PerformanceItem()],
    );
  }
}

// ── Connection status ──────────────────────────────────────────────

/// Leaf widget for the connection-phase indicator.
///
/// Subscribes only to `(phase, connectionErrorReason, deviceInfo)`.
/// Rebuilds when any of those change — not when buffer stats or
/// performance metrics tick.
class _ConnectionStatusItem extends StatelessWidget {
  const _ConnectionStatusItem();

  @override
  Widget build(BuildContext context) {
    return BlocSelector<
      StatusBarViewCubit,
      StatusBarViewState,
      _ConnectionSlice
    >(
      selector: (state) => _ConnectionSlice(
        phase: state.phase,
        connectionErrorReason: state.connectionErrorReason,
        deviceInfo: state.deviceInfo,
      ),
      builder: (context, slice) {
        final ct = context.workbenchTheme;
        final (
          IconData icon,
          String text,
          Color iconColor,
        ) = switch (slice.phase) {
          SystemPhase.disconnected when slice.connectionErrorReason != null => (
            Symbols.wifi_off_rounded,
            slice.connectionErrorReason!,
            ct.errorForeground,
          ),
          SystemPhase.disconnected => (
            Symbols.wifi_off_rounded,
            'Not connected',
            ct.descriptionForeground,
          ),
          SystemPhase.connecting => (
            Symbols.wifi_rounded,
            'Connecting...',
            ct.warningForeground,
          ),
          SystemPhase.initializing => (
            Symbols.wifi_rounded,
            'Initializing...',
            ct.warningForeground,
          ),
          SystemPhase.operational => (
            Symbols.wifi_rounded,
            slice.deviceInfo ?? 'Connected',
            ct.successForeground,
          ),
        };
        return WorkbenchStatusBarItem(
          icon: icon,
          iconColor: iconColor,
          label: text,
        );
      },
    );
  }
}

@immutable
class _ConnectionSlice {
  final SystemPhase phase;
  final String? connectionErrorReason;
  final String? deviceInfo;

  const _ConnectionSlice({
    required this.phase,
    required this.connectionErrorReason,
    required this.deviceInfo,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _ConnectionSlice &&
          other.phase == phase &&
          other.connectionErrorReason == connectionErrorReason &&
          other.deviceInfo == deviceInfo;

  @override
  int get hashCode => Object.hash(phase, connectionErrorReason, deviceInfo);
}

// ── Machine status ─────────────────────────────────────────────────

/// Leaf widget for the machine-state indicator (safety/activity +
/// buffer stats).
///
/// Subscribes to `isOperational` and the decomposed machine state.
/// Renders nothing while disconnected; lights up once operational.
class _MachineStatusItem extends StatelessWidget {
  const _MachineStatusItem();

  @override
  Widget build(BuildContext context) {
    return BlocSelector<
      StatusBarViewCubit,
      StatusBarViewState,
      _MachineStatusSlice
    >(
      selector: (state) => _MachineStatusSlice(
        isOperational: state.isOperational,
        safetyState: state.safetyState,
        activityState: state.activityState,
        pluginNames: state.pluginNames,
        plannerBlocksAvailable: state.plannerBlocksAvailable,
        rxBytesAvailable: state.rxBytesAvailable,
      ),
      builder: (context, slice) {
        if (!slice.isOperational) return const SizedBox.shrink();

        final safety = slice.safetyState;
        final activity = slice.activityState;
        final colorProvider = StatusColorProviders.getProviderForPlugins(
          slice.pluginNames,
        );
        // Proof-of-life for the HCT pipeline (§spec:workbench-theme-ownership): when the machine is
        // in alarm/E-Stop, the indicator color comes from the domain
        // theme's `alarm` palette resolved against the chrome surface
        // tone, not from the legacy plugin-based StatusColorProvider. The
        // result stays "red-identified" but shifts tone to maintain
        // contrast against dark vs light chrome.
        final Color statusColor;
        if (safety is SafetyAlarm || safety is SafetyEStop) {
          statusColor = context.roveDomain.alarmColor(
            context.workbenchTheme.surfaceTone,
          );
        } else {
          statusColor = colorProvider.getColorForDecomposedState(
            safety,
            activity,
          );
        }
        final icon = _iconForDecomposedState(safety, activity);

        String statusText = _labelForDecomposedState(safety, activity);
        if (slice.plannerBlocksAvailable != null) {
          final blocks = slice.plannerBlocksAvailable;
          final rx = slice.rxBytesAvailable;
          statusText += ' ($blocks/$rx)';
        }

        return WorkbenchStatusBarItem(
          icon: icon,
          iconColor: statusColor,
          label: statusText,
        );
      },
    );
  }
}

@immutable
class _MachineStatusSlice {
  final bool isOperational;
  final SafetyState? safetyState;
  final ActivityState? activityState;
  final List<String> pluginNames;
  final int? plannerBlocksAvailable;
  final int? rxBytesAvailable;

  const _MachineStatusSlice({
    required this.isOperational,
    required this.safetyState,
    required this.activityState,
    required this.pluginNames,
    required this.plannerBlocksAvailable,
    required this.rxBytesAvailable,
  });

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! _MachineStatusSlice) return false;
    if (other.isOperational != isOperational) return false;
    if (other.safetyState != safetyState) return false;
    if (other.activityState != activityState) return false;
    if (other.plannerBlocksAvailable != plannerBlocksAvailable) return false;
    if (other.rxBytesAvailable != rxBytesAvailable) return false;
    if (other.pluginNames.length != pluginNames.length) return false;
    for (var i = 0; i < pluginNames.length; i++) {
      if (other.pluginNames[i] != pluginNames[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    isOperational,
    safetyState,
    activityState,
    Object.hashAll(pluginNames),
    plannerBlocksAvailable,
    rxBytesAvailable,
  );
}

// ── Homed status ───────────────────────────────────────────────────

/// Leaf widget for machine-level homed status (§spec:first-vertical-slice).
///
/// Renders only when the backend reports homed state (LinuxCNC: all
/// joints homed). grblHAL reports none, so the item stays absent and
/// the bar is unchanged for existing connections.
class _HomedStatusItem extends StatelessWidget {
  const _HomedStatusItem();

  @override
  Widget build(BuildContext context) {
    return BlocSelector<StatusBarViewCubit, StatusBarViewState, bool?>(
      selector: (state) => state.isOperational ? state.isHomed : null,
      builder: (context, isHomed) {
        if (isHomed == null) return const SizedBox.shrink();

        final ct = context.workbenchTheme;
        return WorkbenchStatusBarItem(
          icon: isHomed
              ? Symbols.home_rounded
              : Symbols.location_searching_rounded,
          iconColor: isHomed ? ct.successForeground : ct.warningForeground,
          label: isHomed ? 'Homed' : 'Unhomed',
        );
      },
    );
  }
}

// ── User tasks ─────────────────────────────────────────────────────

/// Problems indicator driven by [UserTasksCubit]. Rebuilds only when
/// the per-type counts change (not when unrelated task fields mutate).
class _UserTasksProblemsItem extends StatelessWidget {
  final VoidCallback onTap;

  const _UserTasksProblemsItem({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return BlocSelector<UserTasksCubit, List<UserTask>, _UserTaskCounts>(
      selector: _UserTaskCounts.fromTasks,
      builder: (context, counts) {
        return WorkbenchStatusBarProblemsItem(
          errorCount: counts.errors,
          warningCount: counts.warnings,
          infoCount: counts.info,
          onTap: onTap,
        );
      },
    );
  }
}

@immutable
class _UserTaskCounts {
  final int errors;
  final int warnings;
  final int info;

  const _UserTaskCounts({
    required this.errors,
    required this.warnings,
    required this.info,
  });

  static _UserTaskCounts fromTasks(List<UserTask> tasks) {
    var errors = 0;
    var warnings = 0;
    var info = 0;
    for (final t in tasks) {
      switch (t.type) {
        case UserTaskType.error:
          errors++;
        case UserTaskType.warning:
          warnings++;
        case UserTaskType.info:
        case UserTaskType.guidance:
          info++;
      }
    }
    return _UserTaskCounts(errors: errors, warnings: warnings, info: info);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _UserTaskCounts &&
          other.errors == errors &&
          other.warnings == warnings &&
          other.info == info;

  @override
  int get hashCode => Object.hash(errors, warnings, info);
}

// ── Bug report action ──────────────────────────────────────────────

/// Static bug-report affordance. No state subscription — never
/// rebuilds after first mount.
class _BugReportAction extends StatelessWidget {
  const _BugReportAction();

  @override
  Widget build(BuildContext context) {
    return WorkbenchStatusBarAction(
      label: 'Report a bug / Suggest an improvement',
      icon: Symbols.bug_report_rounded,
      onTap: () {
        launchUrl(Uri.parse('https://github.com/repentsinner/rove/issues'));
      },
    );
  }
}

// ── Performance item ───────────────────────────────────────────────

/// Leaf widget for the performance indicator.
///
/// The gauge stands alone while performance is healthy. A degraded or
/// poor level adds text, so the levels differ without their colors, and
/// hovering shows every figure (§spec:performance-indicator).
///
/// The hover's figures change several times a second, so the tooltip and
/// the item subscribe apart: the item rebuilds only when what it shows
/// changes.
class _PerformanceItem extends StatelessWidget {
  const _PerformanceItem();

  @override
  Widget build(BuildContext context) =>
      BlocSelector<StatusBarViewCubit, StatusBarViewState, String>(
        selector: (state) => state.performanceDetails,
        builder: (context, details) => Tooltip(
          richMessage: TextSpan(
            text: details,
            style: const TextStyle(fontFeatures: _tabularFigures),
          ),
          child: const _PerformanceGauge(),
        ),
      );
}

/// Digits of one width, so a changing figure moves nothing beside it.
const _tabularFigures = [FontFeature.tabularFigures()];

class _PerformanceGauge extends StatelessWidget {
  const _PerformanceGauge();

  @override
  Widget build(BuildContext context) {
    return BlocSelector<
      StatusBarViewCubit,
      StatusBarViewState,
      _PerformanceSlice
    >(
      selector: (state) => _PerformanceSlice(
        level: state.performanceLevel,
        text: state.performanceDisplayText,
      ),
      builder: (context, slice) {
        final ct = context.workbenchTheme;
        final iconColor = switch (slice.level) {
          PerformanceLevel.excellent => ct.successForeground,
          PerformanceLevel.good => ct.warningForeground,
          PerformanceLevel.poor => ct.errorForeground,
        };
        return WorkbenchStatusBarItem(
          icon: Symbols.speed_rounded,
          iconColor: iconColor,
          label: slice.text,
          textStyle: ct.statusBarTextStyle.copyWith(
            fontFeatures: _tabularFigures,
          ),
        );
      },
    );
  }
}

@immutable
class _PerformanceSlice {
  final PerformanceLevel level;
  final String text;

  const _PerformanceSlice({required this.level, required this.text});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _PerformanceSlice && other.level == level && other.text == text;

  @override
  int get hashCode => Object.hash(level, text);
}

// ── Decomposed-state helpers ───────────────────────────────────────

String _labelForDecomposedState(SafetyState? safety, ActivityState? activity) {
  if (safety is SafetyAlarm) return 'Alarm';
  if (safety is SafetyEStop) return 'E-Stop';
  if (safety is SafetyDoor) return 'Door Open';
  if (safety is SafetySleep) return 'Sleep';

  return switch (activity) {
    ActivityIdle() => 'Idle',
    ActivityExecuting() => 'Running',
    ActivityHolding() => 'Hold',
    ActivityJogging() => 'Jogging',
    ActivityHoming() => 'Homing',
    ActivityChecking() => 'Check Mode',
    ActivityToolChanging() => 'Tool',
    ActivityWaiting() => 'Waiting',
    _ => 'Unknown',
  };
}

IconData _iconForDecomposedState(SafetyState? safety, ActivityState? activity) {
  if (safety is SafetyAlarm || safety is SafetyEStop) {
    return Symbols.error_rounded;
  }
  if (safety is SafetyDoor) return Symbols.door_front_rounded;
  if (safety is SafetySleep) return Symbols.bedtime_rounded;

  return switch (activity) {
    ActivityIdle() => Symbols.circle_rounded,
    ActivityExecuting() => Symbols.play_circle_rounded,
    ActivityHolding() => Symbols.pause_rounded,
    ActivityJogging() => Symbols.open_with_rounded,
    ActivityHoming() => Symbols.home_rounded,
    ActivityChecking() => Symbols.check_circle_rounded,
    ActivityToolChanging() => Symbols.build_rounded,
    ActivityWaiting() => Symbols.hourglass_empty_rounded,
    _ => Symbols.help_rounded,
  };
}
