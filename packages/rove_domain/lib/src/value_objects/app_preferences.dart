/// Theme-pairing mode that determines how the active workbench theme
/// is resolved against the OS appearance setting.
///
/// Mirrors `package:material_ui/material_ui.dart`'s `ThemeMode` semantics while
/// keeping the domain layer free of Flutter dependencies. The
/// presentation layer maps `AppThemeMode` to `ThemeMode` when seeding
/// `WorkbenchThemeController`.
enum AppThemeMode {
  /// Active theme tracks the OS appearance via the preferred light/dark
  /// slots (workbench_shell §7.5).
  system,

  /// Active theme is pinned to the preferred-light slot regardless of
  /// OS appearance.
  light,

  /// Active theme is pinned to the preferred-dark slot regardless of
  /// OS appearance.
  dark,
}

/// User-configurable application preferences persisted across sessions.
class AppPreferences {
  /// Name of the active color theme file (e.g. 'dark_modern.json').
  final String colorThemeName;

  /// Active visualizer theme variant name ('classic', 'highContrast',
  /// 'colorblindSafe').
  final String visualizerVariant;

  /// Three-mode theme preference driving brightness pairing
  /// (workbench_shell §7.5). Defaults to [AppThemeMode.system].
  final AppThemeMode themeMode;

  /// Filename of the preferred light theme — active in
  /// [AppThemeMode.light] and in [AppThemeMode.system] when the OS is
  /// in light mode.
  final String preferredLight;

  /// Filename of the preferred dark theme — active in
  /// [AppThemeMode.dark] and in [AppThemeMode.system] when the OS is
  /// in dark mode.
  final String preferredDark;

  /// Ordered Status-panel pin keys per controller profile, keyed by the
  /// active profile name (§spec:pinned-status-items). Each value is the
  /// operator's manual ordering of breadcrumb pin keys; the list order is
  /// the displayed order of the Pinned region. Per-profile because pin keys
  /// name machine-specific signals — a global set would surface pins that
  /// exist on one machine and not another. Empty by default (no pins).
  final Map<String, List<String>> pinnedItemKeys;

  /// Persisted sidebar width in pixels, or null to use the shell's own
  /// default (§spec:ui-layout, Layout geometry persistence). Seeded into
  /// `WorkbenchLayout.initialSidebarWidth` once at startup and re-committed
  /// on a sash drag release.
  final double? sidebarWidth;

  /// Persisted bottom-panel height in pixels, or null for the shell default.
  /// Mirrors [sidebarWidth].
  final double? panelHeight;

  // Workbench layout customization (§spec:ui-layout, View menu parity). Each
  // flag mirrors a `WorkbenchLayout` controlled property and a View-menu
  // toggle. Defaults match the shell's own defaults so a fresh install opens
  // in the canonical VS Code arrangement.

  /// Primary side bar edge: false = left (default), true = right.
  final bool sidebarOnRight;

  /// Whether the primary side bar is shown (VS Code Cmd/Ctrl+B).
  final bool primarySidebarVisible;

  /// Whether the secondary side bar is shown (VS Code Cmd/Ctrl+Alt+B). Shown by
  /// default: the secondary hosts Manual Control, which the operator reaches
  /// whenever the machine is idle, so it is a default-visible companion surface
  /// (§spec:ui-layout) — matching VS Code defaulting Chat to the secondary bar.
  /// The jog controls themselves stay gated on motion state.
  final bool secondarySidebarVisible;

  /// Whether the status bar is shown.
  final bool statusBarVisible;

  /// Zen mode — hides all chrome around the editor.
  final bool zenMode;

  /// Centered editor layout.
  final bool centeredLayout;

  /// Persisted secondary side-bar width in pixels, or null for the shell
  /// default. Mirrors [sidebarWidth].
  final double? secondarySidebarWidth;

  /// Id of the last-active primary activity-bar section (an [ActivitySection]
  /// name or a `slot_<id>` extension slot), restored on launch so the app
  /// reopens where the operator left it. Null (fresh install) opens the
  /// default section. Seeded into `WorkbenchLayout.activeViewContainerId` and
  /// re-committed on section change.
  final String? activeSectionId;

  /// Persisted view-pane sash sizing per container: container id → (descriptor
  /// id → body height) (§spec:resize-geometry). Seeded into a container's
  /// `initialSizes` once at build and re-committed on a sash drag release, so
  /// multi-pane sidebars restore their apportionment. Empty by default.
  final Map<String, Map<String, double>> viewPaneSizes;

  /// Bottom-panel alignment as a `WorkbenchPanelAlignment` name
  /// ('center' | 'justify' | 'left' | 'right'). Stored as a string to keep the
  /// domain free of the shell's enum; the presentation layer maps it. Defaults
  /// to 'center', the shell default.
  final String panelAlignment;

  /// Persisted view-pane render order per container: container id → descriptor
  /// ids in order (§spec:view-stack). Includes hidden views, which keep their
  /// slot. Absent container → shell's default (declaration) order. Empty by
  /// default.
  final Map<String, List<String>> viewPaneOrder;

  /// Persisted per-view expansion per container: container id → (descriptor id
  /// → expanded) (§spec:section-disclosure). Absent entry → the descriptor's
  /// own default. Empty by default.
  final Map<String, Map<String, bool>> viewPaneExpanded;

  /// Persisted per-view visibility per container: container id → (descriptor id
  /// → visible) (§spec:view-container-title). A hidden view leaves the stack but
  /// keeps its order slot. Absent entry → the descriptor's own default. Empty by
  /// default.
  final Map<String, Map<String, bool>> viewPaneVisible;

  const AppPreferences({
    this.colorThemeName = 'dark_modern.json',
    this.visualizerVariant = 'classic',
    this.themeMode = AppThemeMode.system,
    this.preferredLight = 'light_modern.json',
    this.preferredDark = 'dark_modern.json',
    this.pinnedItemKeys = const {},
    this.sidebarWidth,
    this.panelHeight,
    this.sidebarOnRight = false,
    this.primarySidebarVisible = true,
    this.secondarySidebarVisible = true,
    this.statusBarVisible = true,
    this.zenMode = false,
    this.centeredLayout = false,
    this.secondarySidebarWidth,
    this.activeSectionId,
    this.viewPaneSizes = const {},
    this.panelAlignment = 'center',
    this.viewPaneOrder = const {},
    this.viewPaneExpanded = const {},
    this.viewPaneVisible = const {},
  });

  AppPreferences copyWith({
    String? colorThemeName,
    String? visualizerVariant,
    AppThemeMode? themeMode,
    String? preferredLight,
    String? preferredDark,
    Map<String, List<String>>? pinnedItemKeys,
    double? sidebarWidth,
    double? panelHeight,
    bool? sidebarOnRight,
    bool? primarySidebarVisible,
    bool? secondarySidebarVisible,
    bool? statusBarVisible,
    bool? zenMode,
    bool? centeredLayout,
    double? secondarySidebarWidth,
    String? activeSectionId,
    Map<String, Map<String, double>>? viewPaneSizes,
    String? panelAlignment,
    Map<String, List<String>>? viewPaneOrder,
    Map<String, Map<String, bool>>? viewPaneExpanded,
    Map<String, Map<String, bool>>? viewPaneVisible,
  }) {
    return AppPreferences(
      colorThemeName: colorThemeName ?? this.colorThemeName,
      visualizerVariant: visualizerVariant ?? this.visualizerVariant,
      themeMode: themeMode ?? this.themeMode,
      preferredLight: preferredLight ?? this.preferredLight,
      preferredDark: preferredDark ?? this.preferredDark,
      pinnedItemKeys: pinnedItemKeys ?? this.pinnedItemKeys,
      sidebarWidth: sidebarWidth ?? this.sidebarWidth,
      panelHeight: panelHeight ?? this.panelHeight,
      sidebarOnRight: sidebarOnRight ?? this.sidebarOnRight,
      primarySidebarVisible:
          primarySidebarVisible ?? this.primarySidebarVisible,
      secondarySidebarVisible:
          secondarySidebarVisible ?? this.secondarySidebarVisible,
      statusBarVisible: statusBarVisible ?? this.statusBarVisible,
      zenMode: zenMode ?? this.zenMode,
      centeredLayout: centeredLayout ?? this.centeredLayout,
      secondarySidebarWidth:
          secondarySidebarWidth ?? this.secondarySidebarWidth,
      activeSectionId: activeSectionId ?? this.activeSectionId,
      viewPaneSizes: viewPaneSizes ?? this.viewPaneSizes,
      panelAlignment: panelAlignment ?? this.panelAlignment,
      viewPaneOrder: viewPaneOrder ?? this.viewPaneOrder,
      viewPaneExpanded: viewPaneExpanded ?? this.viewPaneExpanded,
      viewPaneVisible: viewPaneVisible ?? this.viewPaneVisible,
    );
  }
}
