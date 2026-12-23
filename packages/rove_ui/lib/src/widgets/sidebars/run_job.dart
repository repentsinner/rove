import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../../theming/layout_constants.dart';
import '../../theming/semantic_button_style.dart';
import '../execution_control_affordances.dart';

/// Run Job view-stack spec: three height-apportioned panes
/// (§spec:workbench-shell-ui-primitives). The container renders each
/// descriptor's [title] as the pane header and wraps each expanded body in
/// its own scroll view, so the pane bodies own only their content inset.
WorkbenchViewContainerSpec runJobSpec() => const WorkbenchViewContainerSpec(
  views: [
    WorkbenchViewDescriptor(
      id: 'current-job',
      title: 'Current Job',
      infoTooltip: 'Currently selected job and execution status',
      bodyBuilder: _currentJobBody,
    ),
    WorkbenchViewDescriptor(
      id: 'job-controls',
      title: 'Job Controls',
      infoTooltip: 'Start, pause, stop, and reset job execution',
      bodyBuilder: _jobControlsBody,
    ),
    WorkbenchViewDescriptor(
      id: 'runtime-overrides',
      title: 'Runtime Overrides',
      infoTooltip: 'Adjust machine speeds during job execution',
      bodyBuilder: _runtimeOverridesBody,
    ),
  ],
);

Widget _currentJobBody(BuildContext context) => const _CurrentJobPane();
Widget _jobControlsBody(BuildContext context) => const _JobControlsPane();
Widget _runtimeOverridesBody(BuildContext context) =>
    const _RuntimeOverridesPane();

/// Thin public host retained for existing widget tests, which mount [RunJob]
/// directly. Renders the panes via the same container the primary sidebar
/// uses. Production wires the panes through [runJobSpec].
class RunJob extends StatelessWidget {
  const RunJob({super.key});

  @override
  Widget build(BuildContext context) {
    return WorkbenchViewContainer(views: runJobSpec().views);
  }
}

/// Each pane body sits flush under the container-owned header and owns its
/// padding — the container adds none. Preserves the former sidebar content
/// inset.
const _paneInset = EdgeInsets.all(WorkbenchLayoutConstants.spacingSize160);

// ── Shared status-surface helpers ──────────────────────────────────────────

/// Passive status-surface decoration (§spec:action-button-semantic-roles): a soft colour-keyed tint and a
/// soft border, deliberately quieter than an interactive button's crisp
/// full-opacity outline or fill. A status card states a condition; it is not
/// a control, so it must not borrow a button's visual language. The
/// validation banner and the job-status chip share this one recipe so their
/// borders can't drift apart.
BoxDecoration _statusSurfaceDecoration(Color color) => BoxDecoration(
  color: color.withValues(alpha: 0.1),
  borderRadius: WorkbenchLayoutConstants.controlsRadius,
  border: Border.fromBorderSide(
    BorderSide(color: color.withValues(alpha: 0.4)),
  ),
);

/// The colour/icon/text decision for the validation status row. Shared so the
/// read-only banner (Current Job) and the override gate (Job Controls) cannot
/// disagree about how a given [PreRunValidationState] reads.
@immutable
class _ValidationDecision {
  final Color color;
  final IconData icon;
  final String text;

  const _ValidationDecision({
    required this.color,
    required this.icon,
    required this.text,
  });

  factory _ValidationDecision.from(
    BuildContext context,
    PreRunValidationState state,
  ) {
    final ct = context.workbenchTheme;
    switch (state) {
      case PreRunValidationIdle():
        return _ValidationDecision(
          color: ct.descriptionForeground,
          icon: Symbols.hourglass_empty_rounded,
          text: 'Waiting for validation...',
        );
      case PreRunValidationUnreadable():
        return _ValidationDecision(
          color: ct.errorForeground,
          icon: Symbols.error_rounded,
          text: 'Program could not be read',
        );
      case PreRunValidationReading():
        return _ValidationDecision(
          color: ct.infoForeground,
          icon: Symbols.sync_rounded,
          text: 'Reading program...',
        );
      case PreRunValidationRunning(:final activeStage):
        final stageLabel = switch (activeStage) {
          ValidationStage.envelope => 'envelope check',
          ValidationStage.parser => 'parser check',
          ValidationStage.interpreter => 'interpreter check',
          ValidationStage.characters => 'character check',
        };
        return _ValidationDecision(
          color: ct.infoForeground,
          icon: Symbols.sync_rounded,
          text: 'Validating ($stageLabel)...',
        );
      case PreRunValidationCompleted(:final report):
        if (report.hasBlockingErrors) {
          final blockingCount = report.blockingErrors.length;
          final warningCount = report.warnings.length;
          return _ValidationDecision(
            color: ct.errorForeground,
            icon: Symbols.error_rounded,
            text:
                '$blockingCount blocking error(s)'
                '${warningCount > 0 ? ", $warningCount warning(s)" : ""}',
          );
        } else if (report.warnings.isNotEmpty) {
          return _ValidationDecision(
            color: ct.warningForeground,
            icon: Symbols.warning_rounded,
            text:
                '${report.warnings.length} warning(s) — '
                'unsupported commands will be skipped',
          );
        } else {
          return _ValidationDecision(
            color: ct.successForeground,
            icon: Symbols.check_circle_outline_rounded,
            text: 'Validation passed',
          );
        }
    }
  }
}

/// Read-only colour-keyed status row used by the Current Job pane. The icon +
/// message only; the override control lives in the Job Controls pane.
Widget _buildValidationStatusBanner(
  BuildContext context,
  PreRunValidationState validationState,
) {
  final ct = context.workbenchTheme;
  final decision = _ValidationDecision.from(context, validationState);

  return Container(
    width: double.infinity,
    padding: const EdgeInsets.all(WorkbenchLayoutConstants.spacingSize120),
    decoration: _statusSurfaceDecoration(decision.color),
    child: Row(
      children: [
        Icon(decision.icon, size: 18, color: decision.color),
        const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
        Expanded(
          child: Text(
            decision.text,
            style: ct.labelText.copyWith(color: decision.color),
          ),
        ),
      ],
    ),
  );
}

// ── Current Job pane ───────────────────────────────────────────────────────

/// Current-job card plus the read-only validation status line. Reads
/// [RunJobPanelCubit] and [PreRunValidationCubit] only.
///
/// The view state re-emits with every progress tick, so the pane builds its
/// static shell only when the selected file or the validation result
/// changes. The pane computes the execution readout once per emit, and each
/// progress figure rebuilds only when its own value changes
/// (§spec:widget-rebuild-scope).
class _CurrentJobPane extends StatefulWidget {
  const _CurrentJobPane();

  @override
  State<_CurrentJobPane> createState() => _CurrentJobPaneState();
}

class _CurrentJobPaneState extends State<_CurrentJobPane> {
  late final ValueNotifier<_ExecutionData> _readout = ValueNotifier(
    _readoutNow(),
  );

  /// The readout for both cubits' current states. A notifier skips an equal
  /// value, so an emit that changes no figure notifies none.
  _ExecutionData _readoutNow() {
    final viewState = context.read<RunJobPanelCubit>().state;
    return _getExecutionData(
      viewState.programExecutionState,
      context.read<PreRunValidationCubit>().state,
      viewState.estimatedTotalTime,
      elapsedObserved: viewState.elapsedObserved,
      moveProgress: viewState.moveProgress,
    );
  }

  void _publish() => _readout.value = _readoutNow();

  @override
  void dispose() {
    _readout.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiBlocListener(
      listeners: [
        BlocListener<RunJobPanelCubit, RunJobViewState>(
          listener: (_, _) => _publish(),
        ),
        BlocListener<PreRunValidationCubit, PreRunValidationState>(
          listener: (_, _) => _publish(),
        ),
      ],
      child: BlocSelector<RunJobPanelCubit, RunJobViewState, GCodeFile?>(
        selector: (viewState) => viewState.selectedFile,
        builder: (context, selectedFile) {
          return BlocBuilder<PreRunValidationCubit, PreRunValidationState>(
            builder: (context, validationState) {
              return Padding(
                padding: _paneInset,
                child: Column(
                  crossAxisAlignment: .start,
                  children: [
                    _buildCurrentJobCard(context, selectedFile, _readout),
                    // Validation status line, read-only, shown when a file
                    // is loaded.
                    if (selectedFile != null) ...[
                      const SizedBox(
                        height: WorkbenchLayoutConstants.spacingSize240,
                      ),
                      _buildValidationStatusBanner(context, validationState),
                    ],
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

/// One Current Job figure: selects [select] of the pane's [readout] and
/// rebuilds only when that value changes.
class _JobFigure<T> extends StatefulWidget {
  const _JobFigure({
    required this.readout,
    required this.select,
    required this.builder,
  });

  final ValueListenable<_ExecutionData> readout;
  final T Function(_ExecutionData data) select;
  final Widget Function(BuildContext context, T value) builder;

  @override
  State<_JobFigure<T>> createState() => _JobFigureState<T>();
}

class _JobFigureState<T> extends State<_JobFigure<T>> {
  late T _value = widget.select(widget.readout.value);

  @override
  void initState() {
    super.initState();
    widget.readout.addListener(_onReadout);
  }

  @override
  void didUpdateWidget(_JobFigure<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.readout != widget.readout) {
      oldWidget.readout.removeListener(_onReadout);
      widget.readout.addListener(_onReadout);
    }
    _value = widget.select(widget.readout.value);
  }

  @override
  void dispose() {
    widget.readout.removeListener(_onReadout);
    super.dispose();
  }

  void _onReadout() {
    final next = widget.select(widget.readout.value);
    if (next != _value) setState(() => _value = next);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _value);
}

/// A caption over a [_JobFigure] text value.
Widget _buildJobStatistic(
  BuildContext context,
  String caption,
  ValueListenable<_ExecutionData> readout,
  String Function(_ExecutionData data) select,
) {
  final ct = context.workbenchTheme;
  return Column(
    crossAxisAlignment: .start,
    children: [
      Text(caption, style: ct.captionText),
      _JobFigure<String>(
        readout: readout,
        select: select,
        builder: (context, value) => Text(value, style: ct.labelText),
      ),
    ],
  );
}

Widget _buildCurrentJobCard(
  BuildContext context,
  GCodeFile? selectedFile,
  ValueListenable<_ExecutionData> readout,
) {
  final ct = context.workbenchTheme;
  if (selectedFile == null) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(WorkbenchLayoutConstants.spacingSize160),
      decoration: BoxDecoration(
        color: ct.editorBackground,
        borderRadius: WorkbenchLayoutConstants.controlsRadius,
        border: Border.fromBorderSide(
          BorderSide(color: ct.panelBorderOrTransparent),
        ),
      ),
      child: Column(
        children: [
          Icon(
            Symbols.description_rounded,
            size: RoveLayoutConstants.iconXxl,
            color: ct.descriptionForeground,
          ),
          const SizedBox(height: WorkbenchLayoutConstants.spacingSize80),
          Text(
            'No Job Selected',
            style: ct.labelText.copyWith(color: ct.descriptionForeground),
          ),
          const SizedBox(height: WorkbenchLayoutConstants.spacingSize40),
          Text('Select a job from the Explorer', style: ct.captionText),
        ],
      ),
    );
  }

  return Container(
    width: double.infinity,
    padding: const EdgeInsets.all(WorkbenchLayoutConstants.spacingSize160),
    decoration: BoxDecoration(
      color: ct.editorBackground,
      borderRadius: WorkbenchLayoutConstants.controlsRadius,
      border: Border.fromBorderSide(
        BorderSide(color: ct.panelBorderOrTransparent),
      ),
    ),
    child: Column(
      crossAxisAlignment: .start,
      children: [
        // Job name and status
        Row(
          mainAxisAlignment: .spaceBetween,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: .start,
                children: [
                  Text(
                    selectedFile.filename.split('.').first,
                    style: ct.bodyText.copyWith(fontWeight: FontWeight.w600),
                    overflow: .ellipsis,
                  ),
                  Text(
                    selectedFile.filename,
                    style: ct.captionText,
                    overflow: .ellipsis,
                  ),
                ],
              ),
            ),
            _JobFigure<(String, _StatusTone)>(
              readout: readout,
              select: (data) => (data.statusText, data.statusTone),
              builder: (context, status) {
                final (text, tone) = status;
                final color = tone.color(ct);
                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: WorkbenchLayoutConstants.spacingSize80,
                    vertical: WorkbenchLayoutConstants.spacingSize40,
                  ),
                  decoration: _statusSurfaceDecoration(color),
                  child: Text(
                    text,
                    style: ct.statusText.copyWith(color: color),
                  ),
                );
              },
            ),
          ],
        ),

        const SizedBox(height: WorkbenchLayoutConstants.spacingSize160),

        // Progress bar
        Row(
          children: [
            Text(
              'Progress:',
              style: ct.labelText.copyWith(color: ct.descriptionForeground),
            ),
            const Spacer(),
            _JobFigure<String>(
              readout: readout,
              select: (data) => '${(data.progress * 100).toStringAsFixed(1)}%',
              builder: (context, percent) => Text(percent, style: ct.labelText),
            ),
          ],
        ),
        const SizedBox(height: WorkbenchLayoutConstants.spacingSize40),
        _JobFigure<double>(
          readout: readout,
          select: (data) => data.progress,
          builder: (context, progress) => LinearProgressIndicator(
            value: progress,
            backgroundColor: ct.panelBorderOrTransparent,
            valueColor: AlwaysStoppedAnimation<Color>(ct.focusBorder),
          ),
        ),

        const SizedBox(height: WorkbenchLayoutConstants.spacingSize160),

        // Job statistics
        Row(
          children: [
            Expanded(
              child: _buildJobStatistic(
                context,
                'Line:',
                readout,
                (data) => data.lineInfo,
              ),
            ),
            Expanded(
              child: _buildJobStatistic(
                context,
                'Elapsed:',
                readout,
                (data) => data.elapsedTime,
              ),
            ),
          ],
        ),
        const SizedBox(height: WorkbenchLayoutConstants.spacingSize80),
        Row(
          children: [
            Expanded(
              child: _buildJobStatistic(
                context,
                'Remaining:',
                readout,
                (data) => data.remainingTime,
              ),
            ),
            Expanded(
              child: _buildJobStatistic(
                context,
                'Estimated:',
                readout,
                (data) => data.estimatedTime,
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

// ── Job Controls pane ──────────────────────────────────────────────────────

/// Job-control buttons plus the validation-override gate. Stateless — the
/// override is shared reactive state owned by [PreRunValidationCubit]
/// (§spec:program-execution), not local widget state, so the run-job Start, the
/// visualizer FAB, and the bloc gate all reflect one decision and the override
/// resets with each validation result.
class _JobControlsPane extends StatelessWidget {
  const _JobControlsPane();

  @override
  Widget build(BuildContext context) {
    // The view state re-emits with every progress tick; the pane renders
    // only the selected file and whether a program can start. The buttons
    // select their own slices (§spec:widget-rebuild-scope).
    return BlocSelector<
      RunJobPanelCubit,
      RunJobViewState,
      ({GCodeFile? selectedFile, bool canStart})
    >(
      selector: (viewState) =>
          (selectedFile: viewState.selectedFile, canStart: viewState.canStart),
      builder: (context, slice) {
        // Validation emits each stage's report; the pane reads only
        // whether an override is offered and taken.
        return BlocSelector<
          PreRunValidationCubit,
          PreRunValidationState,
          ({bool canOverride, bool overridden})
        >(
          selector: (validationState) => (
            canOverride: validationState.canOverride,
            overridden: validationState.overridden,
          ),
          builder: (context, gate) {
            return Padding(
              padding: _paneInset,
              child: Column(
                crossAxisAlignment: .start,
                children: [
                  // Override gate: only when an override would let the
                  // run start.
                  if (gate.canOverride) ...[
                    _buildOverrideRow(context, gate.overridden),
                    const SizedBox(
                      height: WorkbenchLayoutConstants.spacingSize120,
                    ),
                  ],
                  _buildJobControls(
                    context,
                    slice.selectedFile,
                    startAvailable: slice.canStart,
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  /// Override checkbox/row: lets the operator run despite blocking validation
  /// errors. Writes the shared override on [PreRunValidationCubit] so every
  /// start surface re-gates together.
  Widget _buildOverrideRow(BuildContext context, bool overridden) {
    final ct = context.workbenchTheme;
    void setOverride(bool value) =>
        context.read<PreRunValidationCubit>().setOverride(value);
    return Row(
      children: [
        SizedBox(
          height: 20,
          width: 20,
          child: Checkbox(
            value: overridden,
            onChanged: (value) => setOverride(value ?? false),
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
        const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
        Expanded(
          child: GestureDetector(
            onTap: () => setOverride(!overridden),
            child: Text(
              'Override — run despite errors',
              style: ct.captionText.copyWith(color: ct.foreground),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildJobControls(
    BuildContext context,
    GCodeFile? selectedFile, {
    required bool startAvailable,
  }) {
    final hasJob = selectedFile != null;

    return Column(
      children: [
        // Primary controls row
        Row(
          children: [
            Expanded(
              child: _StartResumeButton(
                hasJob: hasJob,
                startAvailable: startAvailable,
                onStart: () => _startJob(context),
                onResume: () => _resumeJob(context),
              ),
            ),
            const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
            Expanded(
              child: _PauseButton(
                hasJob: hasJob,
                onPressed: () => _pauseJob(context),
              ),
            ),
          ],
        ),
        const SizedBox(height: WorkbenchLayoutConstants.spacingSize80),
        _StopButton(hasJob: hasJob, onPressed: () => _stopJob(context)),
      ],
    );
  }
}

// Job control methods using focused ProgramExecutionBloc
void _startJob(BuildContext context) {
  context.read<ProgramExecutionBloc>().add(
    const ProgramExecutionStartRequested(),
  );
}

void _pauseJob(BuildContext context) {
  context.read<ProgramExecutionBloc>().add(
    const ProgramExecutionPauseRequested(),
  );
}

void _resumeJob(BuildContext context) {
  context.read<ProgramExecutionBloc>().add(
    const ProgramExecutionResumeRequested(),
  );
}

void _stopJob(BuildContext context) {
  context.read<ProgramExecutionBloc>().add(
    const ProgramExecutionStopRequested(),
  );
}

// ── Runtime Overrides pane ─────────────────────────────────────────────────

/// Which override rows the controller takes a command for.
typedef _OverridesOffered = ({bool feed, bool rapid, bool spindle});

/// Feed / rapid / spindle override rows. Stateless: each row takes its
/// enabled state from its own capability, read from [RunJobPanelCubit]
/// (§spec:capability-provenance), and the override values come from
/// [MachinePerformanceCubit].
class _RuntimeOverridesPane extends StatelessWidget {
  const _RuntimeOverridesPane();

  @override
  Widget build(BuildContext context) {
    return BlocSelector<RunJobPanelCubit, RunJobViewState, _OverridesOffered>(
      selector: (viewState) => (
        feed: viewState.capabilities.contains(
          MachineCapability.canOverrideFeed,
        ),
        rapid: viewState.capabilities.contains(
          MachineCapability.canOverrideRapid,
        ),
        spindle: viewState.capabilities.contains(
          MachineCapability.canOverrideSpindle,
        ),
      ),
      builder: (context, offered) {
        return Padding(
          padding: _paneInset,
          child: _buildRuntimeOverrides(context, offered: offered),
        );
      },
    );
  }
}

Widget _buildRuntimeOverrides(
  BuildContext context, {
  required _OverridesOffered offered,
}) {
  return BlocBuilder<MachinePerformanceCubit, MachinePerformanceState>(
    buildWhen: (previous, current) {
      // Rebuild only when override values change
      final prevOverrides = previous is MachinePerformanceUpdated
          ? previous.overrides
          : null;
      final currOverrides = current is MachinePerformanceUpdated
          ? current.overrides
          : null;

      return prevOverrides != currOverrides;
    },
    builder: (context, perfState) {
      final overrides = perfState is MachinePerformanceUpdated
          ? perfState.overrides
          : null;

      return Column(
        children: [
          _buildFeedOverrideRow(context, overrides, isEnabled: offered.feed),
          const SizedBox(height: WorkbenchLayoutConstants.spacingSize80),
          _buildRapidOverrideRow(context, overrides, isEnabled: offered.rapid),
          const SizedBox(height: WorkbenchLayoutConstants.spacingSize80),
          _buildSpindleOverrideRow(
            context,
            overrides,
            isEnabled: offered.spindle,
          ),
        ],
      );
    },
  );
}

/// Feed override row: [--] [-] [Reset] [+] [++]
Widget _buildFeedOverrideRow(
  BuildContext context,
  OverrideStatus? overrides, {
  required bool isEnabled,
}) {
  final displayValue = overrides != null ? '${overrides.feedOverride}%' : '--%';
  final overrideService = context.read<OverrideService>();

  return _OverrideRow(
    label: 'Feed',
    value: displayValue,
    isEnabled: isEnabled,
    buttons: [
      _OverrideButton(
        label: '--',
        tooltip: 'Decrease feed 10%',
        onPressed: () => overrideService.adjustFeedOverride(.coarseDecrease),
      ),
      _OverrideButton(
        label: '-',
        tooltip: 'Decrease feed 1%',
        onPressed: () => overrideService.adjustFeedOverride(.fineDecrease),
      ),
      _OverrideButton(
        label: 'Reset',
        tooltip: 'Reset feed to 100%',
        onPressed: () => overrideService.adjustFeedOverride(.reset),
      ),
      _OverrideButton(
        label: '+',
        tooltip: 'Increase feed 1%',
        onPressed: () => overrideService.adjustFeedOverride(.fineIncrease),
      ),
      _OverrideButton(
        label: '++',
        tooltip: 'Increase feed 10%',
        onPressed: () => overrideService.adjustFeedOverride(.coarseIncrease),
      ),
    ],
  );
}

/// Rapid override row: [25%] [50%] [100%]
Widget _buildRapidOverrideRow(
  BuildContext context,
  OverrideStatus? overrides, {
  required bool isEnabled,
}) {
  final displayValue = overrides != null
      ? '${overrides.rapidsOverride}%'
      : '--%';
  final overrideService = context.read<OverrideService>();

  return _OverrideRow(
    label: 'Rapid',
    value: displayValue,
    isEnabled: isEnabled,
    buttons: [
      _OverrideButton(
        label: '25%',
        tooltip: 'Set rapid to 25%',
        onPressed: () => overrideService.adjustRapidOverride(.quarter),
      ),
      _OverrideButton(
        label: '50%',
        tooltip: 'Set rapid to 50%',
        onPressed: () => overrideService.adjustRapidOverride(.half),
      ),
      _OverrideButton(
        label: '100%',
        tooltip: 'Set rapid to 100%',
        onPressed: () => overrideService.adjustRapidOverride(.reset),
      ),
    ],
  );
}

/// Spindle override row: [--] [-] [Reset] [+] [++]
Widget _buildSpindleOverrideRow(
  BuildContext context,
  OverrideStatus? overrides, {
  required bool isEnabled,
}) {
  final displayValue = overrides != null
      ? '${overrides.spindleOverride}%'
      : '--%';
  final overrideService = context.read<OverrideService>();

  return _OverrideRow(
    label: 'Spindle',
    value: displayValue,
    isEnabled: isEnabled,
    buttons: [
      _OverrideButton(
        label: '--',
        tooltip: 'Decrease spindle 10%',
        onPressed: () => overrideService.adjustSpindleOverride(.coarseDecrease),
      ),
      _OverrideButton(
        label: '-',
        tooltip: 'Decrease spindle 1%',
        onPressed: () => overrideService.adjustSpindleOverride(.fineDecrease),
      ),
      _OverrideButton(
        label: 'Reset',
        tooltip: 'Reset spindle to 100%',
        onPressed: () => overrideService.adjustSpindleOverride(.reset),
      ),
      _OverrideButton(
        label: '+',
        tooltip: 'Increase spindle 1%',
        onPressed: () => overrideService.adjustSpindleOverride(.fineIncrease),
      ),
      _OverrideButton(
        label: '++',
        tooltip: 'Increase spindle 10%',
        onPressed: () => overrideService.adjustSpindleOverride(.coarseIncrease),
      ),
    ],
  );
}

/// The Current Job readout for an execution [state].
///
/// Pure in its arguments, so a figure's selector can compare one field
/// across emits.
_ExecutionData _getExecutionData(
  ProgramExecutionState state,
  PreRunValidationState validationState,
  Duration? estimatedTotalTime, {
  required bool elapsedObserved,
  double? moveProgress,
}) {
  // Pre-start estimate: the whole job is still ahead, so remaining equals the
  // total (§spec:execution-time-estimation). '--' when no profile is available.
  final preStartEstimate = estimatedTotalTime != null
      ? _formatDuration(estimatedTotalTime)
      : '--';
  if (state case ProgramExecutionRunning(
    :final startTime,
    :final lastUpdate,
    :final progress,
    :final commandsSent,
    :final totalCommands,
    :final currentLineIndex,
  )) {
    // Elapsed as of the state's own update, not the wall clock, so the
    // readout depends only on the state, and elapsed and the remaining-time
    // estimate measure from the same instant.
    final elapsed = lastUpdate.difference(startTime);
    // While a run shows, the total is the running program's
    // ([RunJobViewState.estimatedTotalTime]).
    final remaining = state.estimatedTimeRemaining(
      profileTotal: estimatedTotalTime,
      moveProgress: moveProgress,
    );
    return _ExecutionData(
      // Along the active move when the scene reads it, so the figure moves
      // through a long move between line reports (§spec:derived-state).
      progress: moveProgress ?? progress,
      statusText: 'Running',
      statusTone: .success,
      lineInfo: _lineDisplay(currentLineIndex, commandsSent, totalCommands),
      // A run the app did not watch whole has no elapsed time it measured
      // (§spec:derived-state), so neither that nor the total built on it
      // shows.
      elapsedTime: elapsedObserved ? _formatDuration(elapsed) : '--',
      remainingTime: remaining != null ? _formatDuration(remaining) : '--',
      estimatedTime: elapsedObserved
          ? _formatDuration(elapsed + (remaining ?? Duration.zero))
          : '--',
    );
  } else if (state case ProgramExecutionToolChange(
    :final progress,
    :final commandsSent,
    :final totalCommands,
    :final currentLineIndex,
  )) {
    return _ExecutionData(
      progress: progress,
      // A tool change is a hold awaiting the operator — caution, matching
      // the feed-hold overlay (§spec:action-button-semantic-roles). Not a raw hardcoded colour.
      statusText: 'Tool Change',
      statusTone: .caution,
      lineInfo: _lineDisplay(currentLineIndex, commandsSent, totalCommands),
      elapsedTime: 'Tool Change',
      remainingTime: '--',
      estimatedTime: '--',
    );
  } else if (state case ProgramExecutionPaused(
    :final progress,
    :final commandsSent,
    :final totalCommands,
    :final currentLineIndex,
  )) {
    return _ExecutionData(
      progress: progress,
      statusText: 'Paused',
      statusTone: .caution,
      lineInfo: _lineDisplay(currentLineIndex, commandsSent, totalCommands),
      elapsedTime: 'Paused',
      remainingTime: '--',
      estimatedTime: '--',
    );
  } else if (state case ProgramExecutionAborting(:final currentLineIndex)) {
    // The interpreter aborted but motion is still draining to its resting line
    // (§spec:linuxcnc-program-execution) — the chip must say so, not fall
    // through to "Ready"/"Validation Failed" while the machine is still cutting.
    return _ExecutionData(
      progress: 0.0,
      statusText: 'Aborting',
      statusTone: .error,
      lineInfo: currentLineIndex != null
          ? 'Line ${currentLineIndex + 1}'
          : '--',
      elapsedTime: '--',
      remainingTime: '--',
      estimatedTime: '--',
    );
  } else if (state is ProgramExecutionStopping) {
    return const _ExecutionData(
      progress: 0.0,
      statusText: 'Stopping',
      statusTone: .caution,
      lineInfo: '--',
      elapsedTime: 'Stopping',
      remainingTime: '--',
      estimatedTime: '--',
    );
  } else if (state is ProgramExecutionStarting) {
    return _ExecutionData(
      progress: 0.0,
      statusText: 'Starting',
      statusTone: .starting,
      lineInfo: 'Starting...',
      elapsedTime: '0m 0s',
      remainingTime: preStartEstimate,
      estimatedTime: preStartEstimate,
    );
  }

  // Default state (idle/initial): the chip reflects the start gate
  // (§spec:program-execution). Blocking validation is not "Ready" — surface it
  // here so the status pill agrees with the disabled Start controls.
  if (validationState.hasBlockingErrors) {
    return _ExecutionData(
      progress: 0.0,
      statusText: 'Validation Failed',
      statusTone: .error,
      lineInfo: '--',
      elapsedTime: '0m 0s',
      remainingTime: preStartEstimate,
      estimatedTime: preStartEstimate,
    );
  }
  if (validationState is PreRunValidationRunning) {
    return _ExecutionData(
      progress: 0.0,
      statusText: 'Validating…',
      statusTone: .caution,
      lineInfo: '--',
      elapsedTime: '0m 0s',
      remainingTime: preStartEstimate,
      estimatedTime: preStartEstimate,
    );
  }
  return _ExecutionData(
    progress: 0.0,
    statusText: 'Ready',
    statusTone: .success,
    lineInfo: '--',
    elapsedTime: '0m 0s',
    remainingTime: preStartEstimate,
    estimatedTime: preStartEstimate,
  );
}

/// Current-line readout for the active-program status chip: the 1-based
/// executing line over the total, falling back to acknowledged-command count
/// before a line is known. Shared by the Running/ToolChange/Paused states so
/// they cannot format it three different ways.
String _lineDisplay(
  int? currentLineIndex,
  int commandsSent,
  int totalCommands,
) => currentLineIndex != null
    ? '${currentLineIndex + 1}/$totalCommands'
    : '$commandsSent/$totalCommands';

/// Format duration for display
String _formatDuration(Duration duration) {
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60);
  final seconds = duration.inSeconds.remainder(60);

  return hours > 0 ? '${hours}h ${minutes}m' : '${minutes}m ${seconds}s';
}

// ── Private widget helpers ─────────────────────────────────────────────

/// A single override row: label + value + button bar.
class _OverrideRow extends StatelessWidget {
  final String label;
  final String value;
  final List<_OverrideButton> buttons;
  final bool isEnabled;

  const _OverrideRow({
    required this.label,
    required this.value,
    required this.buttons,
    this.isEnabled = true,
  });

  @override
  Widget build(BuildContext context) {
    final ct = context.workbenchTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Label + current value
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: ct.labelText),
            Text(value, style: ct.valueText),
          ],
        ),
        const SizedBox(height: WorkbenchLayoutConstants.spacingSize40),
        // Button row
        Row(
          children: [
            for (int i = 0; i < buttons.length; i++) ...[
              if (i > 0)
                const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
              Expanded(
                child: _OverrideButton(
                  label: buttons[i].label,
                  tooltip: buttons[i].tooltip,
                  onPressed: isEnabled ? buttons[i].onPressed : null,
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

/// A compact override action button.
class _OverrideButton extends StatelessWidget {
  final String label;
  final String tooltip;
  final VoidCallback? onPressed;

  const _OverrideButton({
    required this.label,
    required this.tooltip,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: SizedBox(
        height: 28,
        child: FilledButton.tonal(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            textStyle: context.workbenchTheme.smallText,
          ),
          child: Text(label),
        ),
      ),
    );
  }
}

/// Colour role of the job-status chip, resolved against the theme when the
/// chip builds.
enum _StatusTone {
  success,
  caution,
  error,
  starting;

  Color color(WorkbenchTheme ct) => switch (this) {
    success => ct.successForeground,
    caution => ct.warningForeground,
    error => ct.errorForeground,
    starting => ct.focusBorder,
  };
}

/// The Current Job readout. Compared by value, so an emit that leaves every
/// figure unchanged notifies none.
@immutable
class _ExecutionData {
  final double progress;
  final String statusText;
  final _StatusTone statusTone;
  final String lineInfo;
  final String elapsedTime;
  final String remainingTime;
  final String estimatedTime;

  const _ExecutionData({
    required this.progress,
    required this.statusText,
    required this.statusTone,
    required this.lineInfo,
    required this.elapsedTime,
    required this.remainingTime,
    required this.estimatedTime,
  });

  @override
  bool operator ==(Object other) =>
      other is _ExecutionData &&
      other.progress == progress &&
      other.statusText == statusText &&
      other.statusTone == statusTone &&
      other.lineInfo == lineInfo &&
      other.elapsedTime == elapsedTime &&
      other.remainingTime == remainingTime &&
      other.estimatedTime == estimatedTime;

  @override
  int get hashCode => Object.hash(
    progress,
    statusText,
    statusTone,
    lineInfo,
    elapsedTime,
    remainingTime,
    estimatedTime,
  );
}

// ── Job-control leaf widgets (§spec:widget-rebuild-scope) ────────────────────────────────
//
// Each button subscribes to only the slice of `RunJobPanelCubit` it
// needs to decide enablement and label. A state change that affects
// the Start button (e.g. Running → Paused) no longer forces the Stop
// or Reset button to rebuild — Flutter's `==` on the selected slice
// suppresses rebuilds when the projection is unchanged.

/// Primary Start / Resume action.
class _StartResumeButton extends StatelessWidget {
  final bool hasJob;
  final bool startAvailable;
  final VoidCallback onStart;
  final VoidCallback onResume;

  const _StartResumeButton({
    required this.hasJob,
    required this.startAvailable,
    required this.onStart,
    required this.onResume,
  });

  @override
  Widget build(BuildContext context) {
    // Mode comes from the motion executor (§spec:program-execution): Resume when
    // holding, Running/Starting/ToolChange when motion is busy, Start when idle.
    return BlocSelector<RunJobPanelCubit, RunJobViewState, RunControlMode>(
      selector: (state) => resolveExecutionControls(
        activity: state.activityState,
        exec: state.programExecutionState,
        capabilities: state.capabilities,
      ).mode,
      builder: (context, mode) {
        final (label, icon) = _runControlLabelIcon(mode);
        final VoidCallback? onPressed;
        switch (mode) {
          // Resume tracks motion (holding) — not gated by start-eligibility.
          case RunControlMode.resume:
            onPressed = hasJob ? onResume : null;
          // The controller's own hold needs no job loaded to release.
          case RunControlMode.resumeController:
            onPressed = onResume;
          // Start is program-level: a file present, and the start gate
          // open (§spec:program-execution).
          case RunControlMode.start:
            onPressed = hasJob && startAvailable ? onStart : null;
          case RunControlMode.running:
          case RunControlMode.starting:
          case RunControlMode.stopping:
          case RunControlMode.toolChange:
            onPressed = null;
        }
        // Start/Resume commits the whole job — the longest run of
        // unattended motion (§spec:action-button-semantic-roles): caution, not primary-blue.
        final button = FilledButton.icon(
          onPressed: onPressed,
          icon: Icon(icon, size: 18),
          label: Text(label),
          style: semanticButtonStyle(context, ButtonRole.unattendedMotion),
        );
        return mode == RunControlMode.resumeController
            ? Tooltip(message: _controllerHoldMessage, child: button)
            : button;
      },
    );
  }
}

/// What the controller is doing when it holds motion no run of Rove's owns.
const String _controllerHoldMessage =
    'The controller is holding motion not started from Rove';

/// Label and icon for the primary run control in each motion-derived mode.
(String, IconData) _runControlLabelIcon(RunControlMode mode) => switch (mode) {
  RunControlMode.start => ('Start', Symbols.play_arrow_rounded),
  RunControlMode.resume => ('Resume', Symbols.play_arrow_rounded),
  RunControlMode.resumeController => (
    'Resume controller',
    Symbols.play_arrow_rounded,
  ),
  RunControlMode.running => ('Running', Symbols.play_arrow_rounded),
  RunControlMode.starting => ('Starting', Symbols.hourglass_empty_rounded),
  RunControlMode.stopping => ('Stopping', Symbols.hourglass_empty_rounded),
  RunControlMode.toolChange => ('Tool Change', Symbols.build_rounded),
};

/// Pause action: enabled while the machine runs and the controller offers
/// the pause.
class _PauseButton extends StatelessWidget {
  final bool hasJob;
  final VoidCallback onPressed;

  const _PauseButton({required this.hasJob, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return BlocSelector<RunJobPanelCubit, RunJobViewState, bool>(
      selector: (state) => resolveExecutionControls(
        activity: state.activityState,
        exec: state.programExecutionState,
        capabilities: state.capabilities,
      ).canFeedHold,
      builder: (context, canPause) {
        // Pause is resumable (§spec:action-button-semantic-roles: pauseHold, amber) — distinct from the
        // single red Stop, so the one urgent red stays unambiguous.
        return FilledButton.icon(
          onPressed: hasJob && canPause ? onPressed : null,
          icon: const Icon(Symbols.pause_rounded, size: 18),
          label: const Text('Pause'),
          style: semanticButtonStyle(context, ButtonRole.pauseHold),
        );
      },
    );
  }
}

/// Full-width Stop action.
class _StopButton extends StatelessWidget {
  final bool hasJob;
  final VoidCallback onPressed;

  const _StopButton({required this.hasJob, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return BlocSelector<RunJobPanelCubit, RunJobViewState, bool>(
      selector: (state) => resolveExecutionControls(
        activity: state.activityState,
        exec: state.programExecutionState,
        capabilities: state.capabilities,
      ).canStop,
      builder: (context, canStop) {
        // Stop aborts motion — halt/red (§spec:action-button-semantic-roles).
        return SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            // A Stop with no job loaded goes to the controller, so the job
            // does not gate it.
            onPressed: canStop ? onPressed : null,
            icon: const Icon(Symbols.stop_rounded, size: 18),
            label: const Text('Stop Job'),
            style: semanticButtonStyle(context, ButtonRole.halt),
          ),
        );
      },
    );
  }
}
