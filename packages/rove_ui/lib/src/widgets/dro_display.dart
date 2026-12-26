import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../theming/layout_constants.dart';

/// Digital Read-Out (DRO) component for machine coordinate information.
///
/// Layout (top to bottom):
/// 1. Feed & Spindle — single line, primary styling
/// 2. WPos (G54) — axis labels row, decimal-aligned values row
/// 3. MPos — same layout, secondary styling
///
/// **Rebuild scope (§spec:widget-rebuild-scope)**: the DRO is composed of leaf widgets
/// that each subscribe to a slice of [DROViewState] via
/// [BlocSelector]. A WPos tick does not rebuild the feed/spindle row,
/// and an MPos tick does not rebuild the WPos row. The operational-
/// gate leaf short-circuits the whole tree while disconnected, keeping
/// the DRO cheap at rest.
class DRODisplay extends StatelessWidget {
  const DRODisplay({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocSelector<DROViewCubit, DROViewState, bool>(
      selector: (state) => state.isOperational,
      builder: (context, isOperational) {
        if (!isOperational) {
          return const SizedBox.shrink();
        }
        return const _OverdueFade(child: _DRODisplayBody());
      },
    );
  }
}

/// Fades [child] while status reports are overdue, because every value the
/// DRO shows is then a last known one (§spec:status-report-watchdog).
///
/// The fade changes no text, so nothing moves and no row rebuilds.
class _OverdueFade extends StatelessWidget {
  const _OverdueFade({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      BlocSelector<DROViewCubit, DROViewState, bool>(
        selector: (state) => state.reportsOverdue,
        builder: (context, overdue) => Opacity(
          opacity: overdue ? RoveLayoutConstants.overdueValueOpacity : 1,
          child: child,
        ),
      );
}

/// DRO body — composes the feed/spindle row, legend, and two
/// coordinate rows. Each leaf selects only the fields it renders.
class _DRODisplayBody extends StatelessWidget {
  const _DRODisplayBody();

  @override
  Widget build(BuildContext context) {
    // The DRO is a monospace surface rendered in the visualizer overlay,
    // outside the bottom-panel mono blanket (§spec:editor-derived-surfaces),
    // so it declares its base typography once here — the editor family plus
    // the DRO value size (14) — and the numeric styles below inherit both,
    // overriding only where their role differs (the axis label drops to 11).
    return DefaultTextStyle.merge(
      style: context.workbenchTheme.editorStyle.copyWith(fontSize: 14),
      child: const Padding(
        padding: EdgeInsets.fromLTRB(
          WorkbenchLayoutConstants.spacingSize120,
          WorkbenchLayoutConstants.spacingSize120,
          WorkbenchLayoutConstants.spacingSize160,
          WorkbenchLayoutConstants.spacingSize120,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            _FeedSpindleRows(),
            _LegendRow(),
            _WPosRow(),
            SizedBox(height: WorkbenchLayoutConstants.spacingSize40),
            _MPosRow(),
          ],
        ),
      ),
    );
  }
}

// ── Feed & Spindle ──────────────────────────────────────────────────

/// Leaf widget for the feed-rate / spindle-speed rows.
///
/// Selector excludes position fields — a WPos/MPos tick does not
/// rebuild this row.
class _FeedSpindleRows extends StatelessWidget {
  const _FeedSpindleRows();

  @override
  Widget build(BuildContext context) {
    return BlocSelector<DROViewCubit, DROViewState, _FeedSpindleSlice>(
      selector: (state) => _FeedSpindleSlice(
        hasPerformanceData: state.hasPerformanceData,
        feedRate: state.feedRate,
        spindleRpm: state.spindleRpm,
        feedOverride: state.feedOverride,
        spindleOverride: state.spindleOverride,
      ),
      builder: (context, slice) {
        if (!slice.hasPerformanceData) return const SizedBox.shrink();

        final dro = _DroStyles(context.workbenchTheme);
        final feedOverrideText =
            slice.feedOverride != null && slice.feedOverride != 100
            ? ' (${slice.feedOverride}%)'
            : '';
        final spindleOverrideText =
            slice.spindleOverride != null && slice.spindleOverride != 100
            ? ' (${slice.spindleOverride}%)'
            : '';

        final feed = PositionReadout.field(
          'Feed',
          _formatFeedRate(slice.feedRate),
        );
        final spindle = PositionReadout.field(
          'Spindle',
          _formatSpindleSpeed(slice.spindleRpm),
        );
        final feedLine = '$feed mm/min$feedOverrideText'.padRight(
          PositionReadout.width,
        );
        final spindleLine = '$spindle RPM$spindleOverrideText'.padRight(
          PositionReadout.width,
        );

        return Padding(
          padding: const EdgeInsets.only(
            bottom: WorkbenchLayoutConstants.spacingSize120,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(feedLine, style: dro.primaryValue),
              Text(spindleLine, style: dro.primaryValue),
            ],
          ),
        );
      },
    );
  }
}

@immutable
class _FeedSpindleSlice {
  final bool hasPerformanceData;
  final double feedRate;
  final double spindleRpm;
  final int? feedOverride;
  final int? spindleOverride;

  const _FeedSpindleSlice({
    required this.hasPerformanceData,
    required this.feedRate,
    required this.spindleRpm,
    required this.feedOverride,
    required this.spindleOverride,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _FeedSpindleSlice &&
          other.hasPerformanceData == hasPerformanceData &&
          other.feedRate == feedRate &&
          other.spindleRpm == spindleRpm &&
          other.feedOverride == feedOverride &&
          other.spindleOverride == spindleOverride;

  @override
  int get hashCode => Object.hash(
    hasPerformanceData,
    feedRate,
    spindleRpm,
    feedOverride,
    spindleOverride,
  );
}

// ── Coordinate Sections (WPos / MPos) ───────────────────────────────

/// Shared X Y Z legend row, aligned to value columns.
///
/// Pure presentation — no state subscription. Rebuilds only when
/// the workbench theme changes, which is rare.
class _LegendRow extends StatelessWidget {
  const _LegendRow();

  @override
  Widget build(BuildContext context) {
    final dro = _DroStyles(context.workbenchTheme);
    return Text(
      PositionReadout.legend(),
      style: dro.primaryValue.copyWith(color: dro.axisLabel.color),
    );
  }
}

/// Work-position (WPos) row. Subscribes to `(workPosition, wcsLabel)`.
///
/// An MPos tick does not rebuild this row.
class _WPosRow extends StatelessWidget {
  const _WPosRow();

  @override
  Widget build(BuildContext context) {
    return BlocSelector<DROViewCubit, DROViewState, _WPosSlice>(
      selector: (state) => _WPosSlice(
        workPosition: state.workPosition,
        wcsLabel: state.wcsLabel,
      ),
      builder: (context, slice) {
        final dro = _DroStyles(context.workbenchTheme);
        final label = PositionReadout.workLabel(slice.wcsLabel);

        if (slice.workPosition == null) {
          return Text(PositionReadout.unset(label), style: dro.notSetPrimary);
        }

        final p = slice.workPosition!;
        return Text(
          PositionReadout.row(label, p.x, p.y, p.z),
          style: dro.primaryValue,
        );
      },
    );
  }
}

@immutable
class _WPosSlice {
  final Point? workPosition;
  final String wcsLabel;

  const _WPosSlice({required this.workPosition, required this.wcsLabel});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _WPosSlice &&
          other.workPosition == workPosition &&
          other.wcsLabel == wcsLabel;

  @override
  int get hashCode => Object.hash(workPosition, wcsLabel);
}

/// Machine-position (MPos) row. Subscribes only to `machinePosition`.
///
/// A WPos tick does not rebuild this row.
class _MPosRow extends StatelessWidget {
  const _MPosRow();

  @override
  Widget build(BuildContext context) {
    return BlocSelector<DROViewCubit, DROViewState, Point?>(
      selector: (state) => state.machinePosition,
      builder: (context, machinePosition) {
        final dro = _DroStyles(context.workbenchTheme);
        const label = PositionReadout.machineLabel;

        if (machinePosition == null) {
          return Text(PositionReadout.unset(label), style: dro.notSetSecondary);
        }

        return Text(
          PositionReadout.row(
            label,
            machinePosition.x,
            machinePosition.y,
            machinePosition.z,
          ),
          style: dro.secondaryValue,
        );
      },
    );
  }
}

// ── Formatters ──────────────────────────────────────────────────────

String _formatFeedRate(double rate) {
  if (rate == rate.roundToDouble()) {
    return rate.toInt().toString();
  }
  return rate.toStringAsFixed(1);
}

String _formatSpindleSpeed(double rpm) {
  if (rpm == rpm.roundToDouble()) {
    return rpm.toInt().toString();
  }
  return rpm.toStringAsFixed(1);
}

/// DRO-specific text styles derived from [WorkbenchTheme] chrome tokens.
///
/// These are presentation-layer concerns (tabular figures, italic
/// placeholders) that don't belong on the shell's theme. The DRO standard
/// — editor (monospace) family and the value size (14) — is inherited from
/// the DRO-level `DefaultTextStyle` (§spec:editor-derived-surfaces); each
/// style below carries only its deviations (colour, weight, figure
/// features, the axis label's smaller size).
class _DroStyles {
  final TextStyle primaryValue;
  final TextStyle secondaryValue;
  final TextStyle axisLabel;
  final TextStyle notSetPrimary;
  final TextStyle notSetSecondary;

  _DroStyles(WorkbenchTheme ct)
    : primaryValue = TextStyle(
        color: ct.foreground,
        fontWeight: FontWeight.w500,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
      secondaryValue = TextStyle(
        color: ct.descriptionForeground,
        fontWeight: FontWeight.w400,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
      axisLabel = TextStyle(
        color: ct.foreground.withValues(alpha: 0.7),
        fontSize: 11,
        fontWeight: FontWeight.w600,
      ),
      notSetPrimary = TextStyle(
        color: ct.foreground.withValues(alpha: 0.6),
        fontWeight: FontWeight.w500,
        fontStyle: FontStyle.italic,
      ),
      notSetSecondary = TextStyle(
        color: ct.descriptionForeground.withValues(alpha: 0.6),
        fontWeight: FontWeight.w400,
        fontStyle: FontStyle.italic,
      );
}
