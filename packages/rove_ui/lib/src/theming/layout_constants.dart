import 'package:flutter/widgets.dart';
import 'package:workbench_shell/workbench_shell.dart';

/// Rove-specific layout constants consumed only by `rove_ui` widgets.
///
/// Spacing scale, icon sizes, structural geometry, and container
/// radius live in `WorkbenchLayoutConstants` (workbench_shell).
/// This class holds domain-specific tokens the shell has no business
/// owning: panel font metrics.
class RoveLayoutConstants {
  RoveLayoutConstants._();

  /// Font size used in panel line views (console, output, machine state).
  static const double panelFontSize = 13.0;

  /// Vertical padding added above and below each panel line.
  static const double panelLinePadding = 0.0;

  /// Standard line height for panel list views.
  static const double panelItemExtent = panelFontSize + panelLinePadding;

  /// TextStyle height multiplier that makes selection rectangles match
  /// [panelItemExtent], eliminating gaps in multi-line selection.
  static const double panelTextHeight = panelItemExtent / panelFontSize;

  /// Width of one leading affordance slot (pin / drag / unpin icon). Two slots
  /// are reserved at the row's left edge in every Status row so the pin (tree)
  /// and the drag+unpin pair (pinned region) occupy the same zone and the keys
  /// align across both sections.
  static const double rowAffordanceSlot = 16;

  /// Two affordance slots: the tree row uses the right slot (pin); the pinned
  /// row uses both (drag, unpin). Keys start after this zone in both.
  static const double rowLeadingZone = 2 * rowAffordanceSlot;

  /// Space between the (monospace, padded-to-longest) key column and the value.
  static const double valueColumnGap = WorkbenchLayoutConstants.spacingSize120;

  /// Opacity of a value whose status reports are overdue
  /// (§spec:status-report-watchdog): plainly fainter than a current value,
  /// and still legible.
  static const double overdueValueOpacity = 0.4;

  /// Largest icon size, used by empty-state placeholders.
  ///
  /// The shell carried this alongside the content primitives it has since
  /// dropped (§spec:workbench-shell-ui-primitives). Empty states are Rove
  /// surfaces, so the size lives here. Kept at the shell's former value so
  /// the placeholders render unchanged.
  static const double iconXxl = 32.0;

  /// Switch track geometry for [RoveToggleCard], scaled down from
  /// Material's default via a [FittedBox]. Same provenance as [iconXxl].
  static const double switchWidth = 28.0;
  static const double switchHeight = 16.0;
}

/// Applies Rove's panel line metrics to a base [TextStyle].
///
/// The chrome owns the base panel typography ([WorkbenchTheme.loglineMessage],
/// [WorkbenchTheme.labelText], [WorkbenchTheme.valueText]); the rove-specific
/// line size and selection-aligned height live in [RoveLayoutConstants]. This
/// extension is the single place those two rove constants are stitched onto a
/// chrome style, so every panel call site reads the metrics from one
/// definition instead of repeating the `copyWith(fontSize:, height:)` pair.
extension RovePanelTextStyle on TextStyle {
  /// Returns this style with the rove panel font size and line height.
  TextStyle withPanelMetrics() => copyWith(
    fontSize: RoveLayoutConstants.panelFontSize,
    height: RoveLayoutConstants.panelTextHeight,
  );
}

/// Rove panel typography derived from the chrome [WorkbenchTheme].
///
/// Panel log lines (Output, Console) render [WorkbenchTheme.loglineMessage]
/// at the rove panel metrics. [panelLogStyle] is that single derived token;
/// the ~7 former `loglineMessage.copyWith(fontSize:, height:)` call sites
/// consume it instead of re-deriving the style each build.
///
/// Lives in `rove_ui` (not `workbench_shell`) because the inputs
/// ([RoveLayoutConstants.panelFontSize] / [RoveLayoutConstants.panelTextHeight])
/// are rove-specific. Pushing them into the chrome would violate the
/// `workbench_shell` → no-rove-deps forward seam.
extension RovePanelTextStyles on WorkbenchTheme {
  /// [loglineMessage] sized to the rove panel line metrics.
  TextStyle get panelLogStyle => loglineMessage.withPanelMetrics();
}

/// Rove second-level form-group typography.
///
/// The shell dropped `subsectionTitleStyle` with the content primitives that
/// used it (§spec:workbench-shell-ui-primitives); VS Code has no such
/// primitive, so the token had no home in the chrome. Rove still needs it for
/// the form-group headings in [RoveSubsection] and [RoveToggleCard].
///
/// Derived from [WorkbenchTheme.bodyStyle] rather than restated, so the family,
/// colour, and size keep tracking the active theme. The former shell token was
/// this same style at [FontWeight.w500], which is the one thing added here.
extension RoveSubsectionTextStyle on WorkbenchTheme {
  /// Heading style for a second-level grouping inside a view-pane body.
  TextStyle get subsectionTitle =>
      bodyStyle.copyWith(fontWeight: FontWeight.w500);
}
