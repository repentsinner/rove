import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart' show CncLayoutConstants;
import 'package:rove_domain/rove_domain.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../../theming/semantic_button_style.dart';
import '../clock_time.dart';
import 'user_tasks.dart';

/// One labelled value of a task's payload, as the panel prints it.
typedef UserTaskPayloadField = ({String label, String value});

/// How many program lines a payload lists before it counts the rest.
const int _shownProgramLines = 5;

/// Returns the fields of [payload] in the order the panel prints them
/// (§spec:closed-set-value-typing).
///
/// The switch is exhaustive over the sealed payload, so a variant the
/// panel does not format fails to compile.
List<UserTaskPayloadField> userTaskPayloadFields(
  UserTaskPayload payload,
) => switch (payload) {
  AlarmPayload(:final alarmCode) => [_field('Alarm code', alarmCode)],
  EStopPayload(:final inputAsserted) => [
    _field('E-stop switch', inputAsserted ? 'Pressed' : 'Released'),
  ],
  FailureReasonPayload(:final reason) => [_field('Reason', reason)],
  FileFailurePayload(:final filename, :final reason) => [
    _field('File', filename),
    ..._optional('Reason', reason),
  ],
  OperationPayload(:final operation, :final reason) => [
    _field('Operation', operation),
    ..._optional('Reason', reason),
  ],
  ProgramHaltPayload(
    :final sourceLine,
    :final restLine,
    :final controllerMessage,
  ) =>
    [
      ..._optional('Interpreter stopped at line', sourceLine),
      ..._optional('Machine at rest at line', restLine),
      ..._optional('Controller message', controllerMessage),
    ],
  StreamingErrorPayload(
    :final lineNumber,
    :final errorCode,
    :final commandText,
    :final errorDescription,
  ) =>
    [
      _field('Line', lineNumber),
      _field('Error code', errorCode),
      _field('Command', commandText),
      ..._optional('Controller description', errorDescription),
    ],
  ValidationCountPayload(:final blockingCount, :final warningCount) => [
    _field('Blocking', blockingCount),
    ..._optional('Warnings', warningCount),
  ],
  ToolChangePayload(:final targetToolNumber) => [
    _field('Tool', 'T$targetToolNumber'),
  ],
  CoordinateOffsetPayload(:final x, :final y, :final z) => [
    _field('X', _coordinate(x)),
    _field('Y', _coordinate(y)),
    _field('Z', _coordinate(z)),
  ],
  ToolLengthOffsetPayload(:final offset) => [
    _field('Tool length offset', _coordinate(offset)),
  ],
  ToolChangeModePayload(:final mode) => [
    _field('Tool change mode', mode.displayName),
  ],
  StatusReportMaskPayload(:final reportedMask, :final requiredMask) => [
    _field('Reported mask', reportedMask ?? 'No answer'),
    _field('Required mask', requiredMask),
  ],
  InitializationTimeoutPayload(
    :final timeoutSeconds,
    :final configMessagesReceived,
  ) =>
    [
      _field('Waited', '$timeoutSeconds s'),
      ..._optional('Configuration messages received', configMessagesReceived),
    ],
  PortAdvisoryPayload(:final connectedPort, :final configuredPort) => [
    _field('Connected port', connectedPort),
    _field('Configured port', configuredPort),
  ],
  ModalFieldsPayload(:final fields) => [
    _field('Modal state', fields.map((field) => field.displayName).join(', ')),
  ],
  ProgramLinesPayload(:final lineNumbers) => [
    _field('Lines', _programLines(lineNumbers)),
  ],
};

UserTaskPayloadField _field(String label, Object value) =>
    (label: label, value: '$value');

/// The field for [value], or none when the task has no such value.
List<UserTaskPayloadField> _optional(String label, Object? value) =>
    value == null ? const [] : [_field(label, value)];

/// A coordinate at the DRO's precision.
String _coordinate(double value) =>
    value.toStringAsFixed(CncLayoutConstants.coordinatePrecision);

String _programLines(List<int> lineNumbers) {
  final shown = lineNumbers.take(_shownProgramLines).join(', ');
  final rest = lineNumbers.length - _shownProgramLines;
  return rest > 0 ? '$shown and $rest more' : shown;
}

/// Widget to display a single user task item in the User Tasks panel
class UserTaskItem extends StatelessWidget {
  final UserTask userTask;
  final VoidCallback? onTap;
  final void Function(UserTask task, UserTaskAction action)? onActionTap;

  /// Whether an action's button is enabled. Null enables every action.
  final bool Function(UserTaskAction action)? isActionEnabled;

  const UserTaskItem({
    super.key,
    required this.userTask,
    this.onTap,
    this.onActionTap,
    this.isActionEnabled,
  });

  /// The block that holds a task's payload fields. Absent for a task
  /// without a payload.
  static const payloadKey = ValueKey<String>('user-task-payload');

  /// The repeat count and the latest time of a task whose event happened
  /// more than once (§spec:user-tasks), or null for a single one. It takes
  /// a line of its own, so a repeat never changes the task's title.
  static String? _repeats(UserTask task) {
    final latest = task.createdAt;
    if (task.occurrences < 2 || latest == null) return null;
    return '${task.occurrences}×, last at ${clockTime(latest)}';
  }

  @override
  Widget build(BuildContext context) {
    final ct = context.workbenchTheme;
    final titleColor = _getTitleColor(ct);

    return Container(
      margin: const EdgeInsets.only(
        bottom: WorkbenchLayoutConstants.spacingSize80,
      ),
      padding: const EdgeInsets.all(WorkbenchLayoutConstants.spacingSize120),
      decoration: BoxDecoration(
        color: ct.panelBackground,
        borderRadius: WorkbenchLayoutConstants.controlsRadius,
        border: Border.fromBorderSide(BorderSide(color: _getBorderColor(ct))),
      ),
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: .start,
          children: [
            // Header with icon, title, and source
            Row(
              crossAxisAlignment: .start,
              children: [
                // Severity icon
                Icon(
                  _getIconForSeverity(userTask.type),
                  color: titleColor,
                  size: WorkbenchLayoutConstants.iconMd,
                ),
                const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),

                // Title and source
                Expanded(
                  child: Column(
                    crossAxisAlignment: .start,
                    children: [
                      Text(
                        '${userTask.source}: ${userTask.title}',
                        style: ct.labelText.copyWith(
                          color: titleColor,
                          fontWeight: .w600,
                        ),
                      ),
                      const SizedBox(
                        height: WorkbenchLayoutConstants.spacingSize40,
                      ),
                      Text(
                        userTask.description,
                        style: ct.captionText.copyWith(height: 1.3),
                      ),
                      if (_repeats(userTask) case final repeats?) ...[
                        const SizedBox(
                          height: WorkbenchLayoutConstants.spacingSize40,
                        ),
                        Text(repeats, style: ct.smallText),
                      ],
                    ],
                  ),
                ),
              ],
            ),

            // The payload's fields, each under its label
            // (§spec:closed-set-value-typing).
            if (userTask.payload case final payload?) ...[
              const SizedBox(height: WorkbenchLayoutConstants.spacingSize80),
              Container(
                key: payloadKey,
                padding: const EdgeInsets.symmetric(
                  horizontal: WorkbenchLayoutConstants.spacingSize80,
                  vertical: WorkbenchLayoutConstants.spacingSize40,
                ),
                decoration: BoxDecoration(
                  color: ct.inputBackground,
                  borderRadius: const BorderRadius.all(Radius.circular(3)),
                ),
                child: Column(
                  crossAxisAlignment: .start,
                  children: [
                    for (final field in userTaskPayloadFields(payload))
                      Text(
                        '${field.label}: ${field.value}',
                        style: ct.smallText,
                      ),
                  ],
                ),
              ),
            ],

            // Action buttons. Prominence is order, not styling (§spec:action-button-semantic-roles,
            // §spec:task-action-button-roles): the default (recommended) action leads, additional
            // actions follow. Each button wears the §spec:action-button-semantic-roles role of the action
            // it performs, resolved from the action's identity.
            const SizedBox(height: WorkbenchLayoutConstants.spacingSize120),
            Wrap(
              spacing: WorkbenchLayoutConstants.spacingSize80,
              runSpacing: 6,
              children: [
                _buildActionButton(
                  context,
                  userTask.defaultAction,
                  isDefaultAction: true,
                ),
                // A task its factory states is not dismissible offers no
                // dismiss button (§spec:user-tasks).
                ...userTask.additionalActions
                    .where(
                      (action) =>
                          userTask.dismissible || action.type != .dismiss,
                    )
                    .map(
                      (action) => _buildActionButton(
                        context,
                        action,
                        isDefaultAction: false,
                      ),
                    ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Build an action button. Colour and border come solely from the §spec:action-button-semantic-roles
  /// role of the action ([roleFor]) via [semanticButtonStyle] — no per-call
  /// customization. Height and shape come from the chrome's button theme
  /// (§spec:workbench-chrome-vscode-button). Recommendation is carried by order, so the default and
  /// additional actions share one styling path (§spec:task-action-button-roles).
  Widget _buildActionButton(
    BuildContext context,
    UserTaskAction action, {
    required bool isDefaultAction,
  }) {
    final enabled = isActionEnabled?.call(action) ?? true;
    return FilledButton(
      onPressed: enabled ? () => onActionTap?.call(userTask, action) : null,
      style: semanticButtonStyle(
        context,
        roleFor(action, isDefaultAction: isDefaultAction),
      ),
      // Icon and label carry no explicit text style: they inherit the chrome's
      // button text style and the role's foreground from [semanticButtonStyle],
      // exactly like every other button. An explicit `captionText` style here
      // would re-bake `captionText`'s muted colour over the role foreground,
      // washing the label out relative to a regular button (§spec:task-action-button-roles: no per-call
      // customization).
      child: Row(
        mainAxisSize: .min,
        children: [
          if (action.icon != null) ...[
            Text(action.icon!),
            const SizedBox(width: WorkbenchLayoutConstants.spacingSize40),
          ],
          Text(action.label),
        ],
      ),
    );
  }

  /// Get border color based on severity
  Color _getBorderColor(WorkbenchTheme ct) {
    switch (userTask.type) {
      case .error:
        return ct.errorBorderMuted;
      case .warning:
        return ct.warningBorderMuted;
      case .guidance:
        return ct.panelBorderOrTransparent;
      case .info:
        return ct.infoBorderMuted;
    }
  }

  /// Get title color based on severity
  Color _getTitleColor(WorkbenchTheme ct) {
    switch (userTask.type) {
      case .error:
        return ct.errorForeground;
      case .warning:
        return ct.warningForeground;
      case .guidance:
        return ct.foreground;
      case .info:
        return ct.infoForeground;
    }
  }

  /// Get Material Icon for severity (matching status bar icons)
  IconData _getIconForSeverity(UserTaskType severity) {
    switch (severity) {
      case .error:
        return Symbols.dangerous_rounded;
      case .warning:
        return Symbols.warning_rounded;
      case .guidance:
        return Symbols.info_rounded;
      case .info:
        return Symbols.notes_rounded;
    }
  }
}
