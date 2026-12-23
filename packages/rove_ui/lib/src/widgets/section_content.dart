import 'package:material_ui/material_ui.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../theming/layout_constants.dart';

/// Rove-local content-grouping widgets, replacing the `workbench_shell`
/// `WorkbenchSubsection`/`WorkbenchToggleCard` primitives.
///
/// These are second-level groupings *inside* a view-pane body — a settings
/// form section, a config group. VS Code has no such primitive: view panes are
/// the sections, and pane bodies are plain content. So the shell is dropping
/// these exports to match canon, and Rove owns them here for the surfaces that
/// legitimately need form-group headings (Settings, Session Init config, G-code
/// annotations). Genuine peer sections (e.g. the Manual Control jog groups)
/// should become view panes instead — tracked separately.
///
/// Styling reads from [WorkbenchTheme] (still exported by the shell) so these
/// stay visually identical to the widgets they replace.

/// A titled second-level grouping: a heading over [child]. Drop-in for the
/// former `WorkbenchSubsection`.
class RoveSubsection extends StatelessWidget {
  final String title;
  final Widget child;

  const RoveSubsection({super.key, required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    final theme = context.workbenchTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.subsectionTitle),
        const SizedBox(height: WorkbenchLayoutConstants.spacingSize80),
        child,
      ],
    );
  }
}

/// A bordered card fronted by a switch that enables/disables (and dims) its
/// body. Drop-in for the former `WorkbenchToggleCard`.
class RoveToggleCard extends StatelessWidget {
  final String title;
  final bool enabled;
  final ValueChanged<bool>? onChanged;
  final Widget child;
  final EdgeInsetsGeometry padding;

  const RoveToggleCard({
    super.key,
    required this.title,
    required this.enabled,
    required this.onChanged,
    required this.child,
    this.padding = const EdgeInsets.all(
      WorkbenchLayoutConstants.spacingSize120,
    ),
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.workbenchTheme;
    final borderSide = theme.borderColor == null
        ? BorderSide.none
        : BorderSide(color: theme.borderColor!);
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        border: Border.fromBorderSide(borderSide),
        borderRadius: WorkbenchLayoutConstants.controlsRadius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: RoveLayoutConstants.switchWidth,
                height: RoveLayoutConstants.switchHeight,
                child: FittedBox(
                  child: Switch(
                    value: enabled,
                    onChanged: onChanged,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ),
              const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
              Expanded(child: Text(title, style: theme.subsectionTitle)),
            ],
          ),
          const SizedBox(height: WorkbenchLayoutConstants.spacingSize80),
          IgnorePointer(
            ignoring: !enabled,
            child: Opacity(opacity: enabled ? 1.0 : 0.4, child: child),
          ),
        ],
      ),
    );
  }
}

/// A centred placeholder for a surface with nothing to show. Drop-in for the
/// former `WorkbenchEmptyState`.
///
/// Adopted for the same reason as the widgets above: an empty state is a
/// property of the host's content, not of the chrome, so the shell dropped it
/// (§spec:workbench-shell-ui-primitives).
class RoveEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? action;

  const RoveEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.workbenchTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(WorkbenchLayoutConstants.spacingSize160),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: RoveLayoutConstants.iconXxl,
              color: theme.descriptionForeground,
            ),
            const SizedBox(height: WorkbenchLayoutConstants.spacingSize120),
            Text(title, style: theme.sectionTitle, textAlign: TextAlign.center),
            if (subtitle != null) ...[
              const SizedBox(height: WorkbenchLayoutConstants.spacingSize40),
              Text(
                subtitle!,
                style: theme.helperStyle,
                textAlign: TextAlign.center,
              ),
            ],
            if (action != null) ...[
              const SizedBox(height: WorkbenchLayoutConstants.spacingSize120),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}
