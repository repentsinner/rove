import 'package:material_ui/material_ui.dart';
import 'package:workbench_shell/workbench_shell.dart';

/// Machine-safety class of an action button (§spec:action-button-semantic-roles). The fill encodes the
/// **consequence** of pressing the button — what it does to the machine —
/// not its visual prominence. Which button is the obvious next step is
/// carried by position and context, not colour.
enum ButtonRole {
  /// Dominant action that does **not** start machine motion (Connect,
  /// profile/file actions). Accent fill.
  primaryAction,

  /// Releases the machine into the loaded program's *unbounded* autonomous run
  /// — Start/Resume Job, Confirm Tool Change. This is the longest, truest
  /// unattended motion: the operator commits and steps away, well past the
  /// ~5 s active-tracking window (§spec:jogging). The act-now CTA in its context, so it
  /// wears the full caution (amber) **slab**. There is one per context, so the
  /// slab never tiles into a wall.
  unattendedMotion,

  /// A *bounded* autonomous reposition the operator watches to completion —
  /// Home, named-destination routes. Still autonomous (the move fires and
  /// completes on its own), but short and observed, not a walk-away run. These
  /// recur (Home plus every route destination), so they wear caution as an
  /// amber **outline** — amber border and amber label on a neutral fill —
  /// rather than tiling solid amber into a wall that out-shouts the real CTA.
  repositionMotion,

  /// Moves the machine but stays within the tracking window or is
  /// hold-interlocked (§spec:jogging) — jog pad, probe canned cycle. A single tonal
  /// accent fill, opaque enough to define its own edge, so it joins the
  /// filled family rather than needing a border. Reads as an *action* that
  /// moves the machine, quieter than the primary-action slab and without the
  /// caution weight of unattended motion.
  attendedMotion,

  /// Stops machine motion abruptly (Stop). Error (red) fill, reserved as the
  /// single urgent stop on screen so the operator learns red = stop now.
  halt,

  /// Interrupts/holds motion, resumable (Pause / Feed Hold). Caution (amber)
  /// fill — distinct from [halt] (red) so the one red stays unambiguous.
  pauseHold,

  /// Selects, toggles, or manages the session; no direct motion (Disconnect,
  /// work-zero set, named destinations with no route). Bordered neutral fill.
  neutral,
}

/// Resolves a [ButtonRole] to a [FilledButton]-compatible [ButtonStyle],
/// mapping the rove machine-safety class to chrome colour tokens (§spec:action-button-semantic-roles).
///
/// Every action button routes through this helper instead of setting
/// `backgroundColor`/`foregroundColor` per call site. The style sets only
/// the per-role fill, foreground, and border; shape, height, padding, and
/// flat (elevation-0) rendering are inherited from the chrome's
/// `FilledButtonTheme` (§spec:workbench-chrome-vscode-button). It is the rove-domain peer of
/// `jogButtonStyle` — the helper lives in `rove_ui`, not the chrome, because
/// the role taxonomy is rove-domain; the chrome owns only the tokens.
ButtonStyle semanticButtonStyle(BuildContext context, ButtonRole role) {
  final theme = context.workbenchTheme;
  return switch (role) {
    ButtonRole.primaryAction => FilledButton.styleFrom(
      backgroundColor: theme.focusBorder,
      foregroundColor: theme.buttonForeground,
    ),
    // Caution slab (§spec:action-button-semantic-roles): the act-now control that releases the machine into
    // the loaded program's unbounded run. Singular per context, so the solid
    // amber does not tile into a wall.
    ButtonRole.unattendedMotion => FilledButton.styleFrom(
      backgroundColor: theme.warningForeground,
      foregroundColor: theme.buttonForeground,
    ),
    // Caution outline (§spec:action-button-semantic-roles): amber border and amber label on a neutral fill.
    // The fill stays neutral so the many recurring reposition buttons (Home,
    // route destinations) don't form a wall of solid amber; the caution reads
    // in the border and label instead.
    ButtonRole.repositionMotion => FilledButton.styleFrom(
      backgroundColor: theme.sideBarBackground,
      foregroundColor: theme.warningForeground,
      side: BorderSide(color: theme.warningForeground),
    ),
    // Tonal-motion fill (§spec:action-button-semantic-roles): a single tonal accent fill, no explicit
    // border — it inherits the chrome's neutral buttonBorder like every other
    // filled role. The 0.3 accent tint defines the button's own edge; hover
    // deepens through the shared state-layer overlay. An action that moves the
    // machine, quieter than the primary slab.
    ButtonRole.attendedMotion => FilledButton.styleFrom(
      backgroundColor: theme.focusBorderMuted,
      foregroundColor: theme.foreground,
    ),
    ButtonRole.halt => FilledButton.styleFrom(
      backgroundColor: theme.errorForeground,
      foregroundColor: theme.buttonForeground,
    ),
    ButtonRole.pauseHold => FilledButton.styleFrom(
      backgroundColor: theme.warningForeground,
      foregroundColor: theme.buttonForeground,
    ),
    ButtonRole.neutral => FilledButton.styleFrom(
      backgroundColor: theme.sideBarBackground,
      foregroundColor: theme.foreground,
      side: BorderSide(color: theme.panelBorderOrTransparent),
    ),
  };
}
