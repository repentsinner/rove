import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../slots/sidebar_zone.dart';
import '../slots/slot_registry.dart';
import '../widgets/panels/console.dart';
import '../widgets/panels/history.dart';
import '../widgets/panels/machine_state/hierarchical_machine_state_view.dart';
import '../widgets/panels/machine_state/machine_definition_view.dart';
import '../widgets/panels/output.dart';
import '../widgets/panels/user_tasks.dart';
import '../widgets/sidebars/workpiece_setup.dart';
import 'main_view.dart';
import 'primary_sidebar.dart';
import 'status_bar.dart';

/// Stable tab identifiers for Rove's bottom panel. The shell's
/// `WorkbenchPanel` API takes `Object` ids — passing this enum keeps
/// type-safety inside Rove while letting the shell stay agnostic.
enum BottomPanelTabIds {
  // Ordered by typical usage, left to right (Tasks stays first — it is
  // the default-open tab and carries the notification badge).
  tasks('Tasks'),
  history('History'),
  mdi('MDI'),
  machineState('Status'),
  configuration('Configuration'),
  output('Output');

  const BottomPanelTabIds(this.label);

  /// Natural-case label rendered uppercase by the shell.
  final String label;

  /// Whether the panel blankets its content in the editor (monospace)
  /// typography. The structured-readout panels (MDI, Status, Configuration,
  /// Output) render tabular data and read as editor-derived surfaces
  /// (§spec:editor-derived-surfaces); Tasks is chrome — interactive cards in
  /// the UI sans. The host applies this as a single panel-level default so
  /// every descendant inherits mono (dragged rows included) without each
  /// widget setting a family.
  bool get mono => switch (this) {
    tasks || history => false,
    mdi || machineState || configuration || output => true,
  };
}

/// Host-defined intent that focuses a specific bottom-panel tab.
/// `workbench_shell` intentionally publishes no tab-focus vocabulary —
/// hosts define their own. `VSCodeLayout` installs both the
/// `Action<FocusBottomPanelTabIntent>` handler and the matching
/// `Shortcuts` bindings.
class FocusBottomPanelTabIntent extends Intent {
  const FocusBottomPanelTabIntent(this.tab);
  final BottomPanelTabIds tab;
}

/// View-menu layout-customization intents (§spec:ui-layout, View menu parity).
/// Each toggles one `WorkbenchLayout` controlled property; the host owns the
/// state in `AppPreferences` so the choice persists across restart. The shell
/// publishes no layout vocabulary — hosts define their own intents.
class ToggleZenModeIntent extends Intent {
  const ToggleZenModeIntent();
}

class ToggleCenteredLayoutIntent extends Intent {
  const ToggleCenteredLayoutIntent();
}

class ToggleSidebarPositionIntent extends Intent {
  const ToggleSidebarPositionIntent();
}

class TogglePrimarySidebarIntent extends Intent {
  const TogglePrimarySidebarIntent();
}

class ToggleSecondarySidebarIntent extends Intent {
  const ToggleSecondarySidebarIntent();
}

class ToggleStatusBarIntent extends Intent {
  const ToggleStatusBarIntent();
}

/// Sets the bottom-panel alignment (§spec:ui-layout). Carries the target
/// alignment so one intent type serves all four Align Panel radio entries.
class SetPanelAlignmentIntent extends Intent {
  const SetPanelAlignmentIntent(this.alignment);
  final WorkbenchPanelAlignment alignment;
}

/// Reconcile a persisted [saved] view order against the live [ids]: keep saved
/// ids that still exist (in saved order), then append any ids not in [saved] (in
/// declaration order). Drops ids no longer present. Null [saved] returns [ids]
/// unchanged. Top-level and `@visibleForTesting` so the reconciliation is unit-
/// testable without a widget (§spec:view-stack).
@visibleForTesting
List<String> reconcileOrder(List<String> ids, List<String>? saved) {
  if (saved == null) return List.of(ids);
  final present = ids.toSet();
  final result = [
    for (final id in saved)
      if (present.contains(id)) id,
  ];
  final seen = result.toSet();
  for (final id in ids) {
    if (seen.add(id)) result.add(id);
  }
  return result;
}

/// Apply the shell's reorder callback to a full [order]. The shell reports
/// [from]/[to] as indices into the *visible* sublist ([to] already adjusted for
/// the removal); hidden ids keep their absolute slots. Permutes the visible
/// sublist and splices it back over [order]'s visible positions, mirroring the
/// shell's own uncontrolled splice (§spec:view-stack).
@visibleForTesting
List<String> applyReorder(
  List<String> order,
  Set<String> visibleIds,
  int from,
  int to,
) {
  final visible = [
    for (final id in order)
      if (visibleIds.contains(id)) id,
  ];
  if (from < 0 || from >= visible.length) return List.of(order);
  final moved = List<String>.from(visible)..removeAt(from);
  moved.insert(to.clamp(0, moved.length), visible[from]);
  var vi = 0;
  return [
    for (final id in order)
      if (visibleIds.contains(id)) moved[vi++] else id,
  ];
}

/// Main VS Code-like layout container.
///
/// Thin adapter over [WorkbenchLayout] from `workbench_shell`. Maps
/// Rove-specific types (activity sections, slot registry, color theme)
/// to the shell's generic APIs. Bottom-panel composition is owned by
/// [WorkbenchPanelHost] — this widget declares the panel list (id,
/// label, content, shortcut, focus intent) and wires the
/// `Action<FocusBottomPanelTabIntent>` handler.
class VSCodeLayout extends StatefulWidget {
  final Widget visualizerRenderer;

  const VSCodeLayout({super.key, required this.visualizerRenderer});

  @override
  State<VSCodeLayout> createState() => _VSCodeLayoutState();
}

class _VSCodeLayoutState extends State<VSCodeLayout> {
  bool _panelVisible = true;
  late String _activeSectionId;

  /// Mirrors the bottom panel's currently focused tab so the View
  /// menu can implement focus-or-hide selection semantics.
  BottomPanelTabIds _activeTab = BottomPanelTabIds.values.first;

  /// Registered bottom-panel tabs. Flipping a tab out of this set
  /// unrenders it in the tab strip AND (via the
  /// `FocusBottomPanelTabIntent` action's `isActionEnabled`) grays
  /// out the matching View menu entry without restarting the app.
  final ValueNotifier<Set<BottomPanelTabIds>> _registeredTabs =
      ValueNotifier(const {
        BottomPanelTabIds.tasks,
        BottomPanelTabIds.history,
        BottomPanelTabIds.machineState,
        BottomPanelTabIds.configuration,
        BottomPanelTabIds.mdi,
        BottomPanelTabIds.output,
      });

  late final _FocusBottomPanelTabAction _focusTabAction;

  /// Closure registered by [WorkbenchPanelHost] that focuses any
  /// panel by its id. Captured via `onRegisterFocus`; null until the
  /// host's first build cycle completes.
  void Function(Object id)? _focusPanelById;

  late final SlotRegistry _slotRegistry;
  late final AppPreferencesCubit _prefsCubit;

  @override
  void initState() {
    super.initState();
    _slotRegistry = context.read<SlotRegistry>();
    _prefsCubit = context.read<AppPreferencesCubit>();
    // Restore the last-active section (§spec:ui-layout). Guard a stale id — a
    // slot removed since last launch — from opening a blank container.
    final persisted = _prefsCubit.state.activeSectionId;
    _activeSectionId = _isSelectableContainer(persisted)
        ? persisted!
        : ActivitySection.sessionInitialization.name;
    _focusTabAction = _FocusBottomPanelTabAction(
      registeredTabs: _registeredTabs,
      onInvoke: _selectTab,
    );
  }

  @override
  void dispose() {
    _focusTabAction.dispose();
    _registeredTabs.dispose();
    super.dispose();
  }

  void _setActiveSection(String sectionId) {
    setState(() => _activeSectionId = sectionId);
    _prefsCubit.setActiveSectionId(sectionId);
  }

  /// Whether [id] names a container the activity bar can select — a built-in
  /// section or a registered extension slot. Used to reject a stale persisted
  /// active-section id at startup.
  bool _isSelectableContainer(String? id) {
    if (id == null) return false;
    if (ActivitySection.values.any((s) => s.name == id)) return true;
    if (id.startsWith('slot_')) {
      final slotId = id.substring(5);
      return _slotRegistry.sidebarSlots.any((s) => s.id == slotId);
    }
    return false;
  }

  static String _panelAlignmentLabel(WorkbenchPanelAlignment a) => switch (a) {
    WorkbenchPanelAlignment.center => 'Center',
    WorkbenchPanelAlignment.justify => 'Justify',
    WorkbenchPanelAlignment.left => 'Left',
    WorkbenchPanelAlignment.right => 'Right',
  };

  /// Parse a persisted alignment name, falling back to center on an unknown
  /// value so a corrupt or renamed preference upgrades cleanly.
  static WorkbenchPanelAlignment _parsePanelAlignment(String name) {
    for (final a in WorkbenchPanelAlignment.values) {
      if (a.name == name) return a;
    }
    return WorkbenchPanelAlignment.center;
  }

  void _togglePanel() {
    setState(() {
      _panelVisible = !_panelVisible;
    });
  }

  /// Focus-or-hide selection: show the panel and focus [tab] if the
  /// panel is hidden; focus the tab if it isn't already focused;
  /// hide the panel if the tab is already focused.
  void _selectTab(BottomPanelTabIds tab) {
    if (!_panelVisible) {
      setState(() {
        _activeTab = tab;
        _panelVisible = true;
      });
      return;
    }
    if (_activeTab == tab) {
      setState(() => _panelVisible = false);
      return;
    }
    _focusPanelById?.call(tab);
  }

  /// User Tasks status-bar click — show panel + focus tasks tab.
  void _handleUserTasksClick() => _selectTab(BottomPanelTabIds.tasks);

  void _handleActiveTabChanged(Object id) {
    if (id is! BottomPanelTabIds || _activeTab == id) return;
    setState(() => _activeTab = id);
  }

  String? _sectionIdForAction(String actionId) {
    return switch (actionId) {
      'open_files_and_jobs' => ActivitySection.filesAndJobs.name,
      'open_settings' || 'select_profile' => ActivitySection.appSettings.name,
      _ => null,
    };
  }

  List<ActivityBarItem> _buildActivityBarItems() {
    final builtIn = [
      ActivityBarItem(
        id: ActivitySection.sessionInitialization.name,
        label: ActivitySection.sessionInitialization.displayName,
        icon: Symbols.power_settings_new_rounded,
        sortOrder: 100,
      ),
      ActivityBarItem(
        id: ActivitySection.workpieceSetup.name,
        label: ActivitySection.workpieceSetup.displayName,
        icon: Symbols.center_focus_strong_rounded,
        sortOrder: 200,
      ),
      ActivityBarItem(
        id: ActivitySection.filesAndJobs.name,
        label: ActivitySection.filesAndJobs.displayName,
        icon: Symbols.folder_rounded,
        sortOrder: 300,
      ),
      ActivityBarItem(
        id: ActivitySection.runJob.name,
        label: ActivitySection.runJob.displayName,
        icon: Symbols.rocket_launch_rounded,
        sortOrder: 400,
      ),
      ActivityBarItem(
        id: ActivitySection.appSettings.name,
        label: ActivitySection.appSettings.displayName,
        icon: Symbols.settings_rounded,
        zone: ActivityBarZone.bottom,
        sortOrder: 900,
      ),
    ];

    final slotItems = _slotRegistry.sidebarSlots.map(
      (slot) => ActivityBarItem(
        id: 'slot_${slot.id}',
        label: slot.label,
        icon: slot.icon,
        zone: switch (slot.zone) {
          SidebarZone.main => ActivityBarZone.main,
          SidebarZone.bottom => ActivityBarZone.bottom,
        },
        sortOrder: slot.sortOrder,
      ),
    );

    return [...builtIn, ...slotItems];
  }

  /// Builds the view-stack spec for the active activity-bar container
  /// (§spec:workbench-shell-ui-primitives). Built-in sections delegate to
  /// [primarySidebarSpec]; extension slots render as a single merged view
  /// (their body is an opaque host widget). An unknown id yields an empty
  /// container.
  /// Container id assigned to the secondary side bar. Not an activity section —
  /// the secondary has no activity bar, so the host names its container
  /// (§spec:ui-layout, View menu parity).
  static const _secondaryContainerId = 'secondary-manual-control';

  WorkbenchViewContainerSpec _buildContainerSpec(String containerId) {
    if (containerId == _secondaryContainerId) {
      return _withPersistedState(containerId, manualControlSpec());
    }

    for (final section in ActivitySection.values) {
      if (section.name == containerId) {
        return _withPersistedState(containerId, primarySidebarSpec(section));
      }
    }

    if (containerId.startsWith('slot_')) {
      final slotId = containerId.substring(5);
      for (final slot in _slotRegistry.sidebarSlots) {
        if (slot.id == slotId) {
          return _withPersistedState(
            containerId,
            WorkbenchViewContainerSpec(
              views: [
                WorkbenchViewDescriptor(
                  id: slot.id,
                  title: slot.label,
                  bodyBuilder: slot.contentBuilder,
                ),
              ],
              mergeSingleView: true,
            ),
          );
        }
      }
    }

    return const WorkbenchViewContainerSpec(views: []);
  }

  /// Layer all persisted view-stack state onto [base] (§spec:view-stack): sash
  /// sizing always, plus — for multi-view stacks — render order, per-view
  /// expansion, and per-view visibility, each on the shell's controlled seam so
  /// the host owns and persists the value. copyWith keeps future spec fields the
  /// sidebar helpers set from being dropped. Single-view merged containers have
  /// no header or Views overflow, so only sizing (inert there) is layered.
  WorkbenchViewContainerSpec _withPersistedState(
    String containerId,
    WorkbenchViewContainerSpec base,
  ) {
    final sized = base.copyWith(
      initialSizes: _prefsCubit.state.viewPaneSizes[containerId],
      onSizesChangeEnd: (sizes) =>
          _prefsCubit.setViewPaneSizes(containerId, sizes),
    );
    if (base.views.length <= 1) return sized;

    final expanded =
        _prefsCubit.state.viewPaneExpanded[containerId] ?? const {};
    final visible = _prefsCubit.state.viewPaneVisible[containerId] ?? const {};

    // Controlled expansion + visibility per view (§spec:section-disclosure,
    // §spec:view-container-title): pass the persisted value (or the descriptor
    // default) and route toggles to the cubit. onVisibleChanged non-null also
    // surfaces the shell's Views overflow menu.
    final views = [
      for (final v in base.views)
        v.copyWith(
          expanded: expanded[v.id] ?? v.initiallyExpanded,
          onExpandedChanged: (e) =>
              _prefsCubit.setViewExpanded(containerId, v.id, e),
          visible: visible[v.id] ?? v.visible,
          onVisibleChanged: (vis) =>
              _prefsCubit.setViewVisible(containerId, v.id, vis),
        ),
    ];

    // Controlled render order, reconciled so a stale persisted list survives a
    // view added/removed since it was written.
    final order = reconcileOrder([
      for (final v in base.views) v.id,
    ], _prefsCubit.state.viewPaneOrder[containerId]);
    final visibleIds = {
      for (final v in views)
        if (v.visible) v.id,
    };

    return sized.copyWith(
      views: views,
      order: order,
      onReorder: (from, to) => _prefsCubit.setViewPaneOrder(
        containerId,
        applyReorder(order, visibleIds, from, to),
      ),
    );
  }

  /// Per-tab keyboard shortcut hint shown beside each View menu entry.
  /// MDI uses Ctrl+` on every platform (matches VS Code Terminal).
  /// Shift+Cmd+M / Y / U mirror VS Code's Problems / Debug Console /
  /// Output bindings; the host installs the parallel control-key
  /// variants alongside the meta variants the host derives from these
  /// shortcuts so Linux and Windows operators hit the same intents.
  static MenuSerializableShortcut? _shortcutFor(BottomPanelTabIds tab) =>
      switch (tab) {
        BottomPanelTabIds.mdi => const SingleActivator(
          LogicalKeyboardKey.backquote,
          control: true,
        ),
        BottomPanelTabIds.tasks => const SingleActivator(
          LogicalKeyboardKey.keyM,
          meta: true,
          shift: true,
        ),
        BottomPanelTabIds.machineState => const SingleActivator(
          LogicalKeyboardKey.keyY,
          meta: true,
          shift: true,
        ),
        BottomPanelTabIds.configuration => const SingleActivator(
          LogicalKeyboardKey.keyP,
          meta: true,
          shift: true,
        ),
        BottomPanelTabIds.history => null,
        BottomPanelTabIds.output => const SingleActivator(
          LogicalKeyboardKey.keyU,
          meta: true,
          shift: true,
        ),
      };

  /// Parallel control-key tab-focus bindings the shell-derived
  /// shortcut map cannot infer. Each panel descriptor carries one
  /// shortcut hint that the macOS system menu bar renders with the
  /// Cmd glyph; the meta variants come from the host, the control
  /// variants are layered in here so Linux and Windows operators hit
  /// the same intents.
  static const _ctrlVariantShortcuts = <ShortcutActivator, Intent>{
    SingleActivator(LogicalKeyboardKey.keyM, control: true, shift: true):
        FocusBottomPanelTabIntent(BottomPanelTabIds.tasks),
    SingleActivator(LogicalKeyboardKey.keyY, control: true, shift: true):
        FocusBottomPanelTabIntent(BottomPanelTabIds.machineState),
    SingleActivator(LogicalKeyboardKey.keyP, control: true, shift: true):
        FocusBottomPanelTabIntent(BottomPanelTabIds.configuration),
    SingleActivator(LogicalKeyboardKey.keyU, control: true, shift: true):
        FocusBottomPanelTabIntent(BottomPanelTabIds.output),
  };

  /// VS Code side-bar toggles: primary on Cmd/Ctrl+B, secondary on
  /// Cmd/Ctrl+Alt+B (§spec:ui-layout, View menu parity). Both platform
  /// variants live in the map so the binding fires regardless of platform.
  static const _sidebarShortcuts = <ShortcutActivator, Intent>{
    SingleActivator(LogicalKeyboardKey.keyB, meta: true):
        TogglePrimarySidebarIntent(),
    SingleActivator(LogicalKeyboardKey.keyB, control: true):
        TogglePrimarySidebarIntent(),
    SingleActivator(LogicalKeyboardKey.keyB, meta: true, alt: true):
        ToggleSecondarySidebarIntent(),
    SingleActivator(LogicalKeyboardKey.keyB, control: true, alt: true):
        ToggleSecondarySidebarIntent(),
  };

  /// Tasks-tab badge. The pill surfaces the count only — `PanelTabBadge`
  /// no longer carries severity since with three Rove severity levels
  /// there is no obvious "summary severity" to project (highest? most
  /// populous?). The shell paints the pill in the panel-active accent
  /// colour, matching VS Code. Returns null when empty so the shell
  /// skips the pill entirely.
  PanelTabBadge? _tasksBadge(int taskCount) {
    if (taskCount == 0) return null;
    return PanelTabBadge(count: taskCount);
  }

  Widget _contentFor(
    BuildContext context,
    BottomPanelTabIds tab,
    PanelLifecycle lifecycle,
  ) {
    return switch (tab) {
      BottomPanelTabIds.tasks => UserTasks(
        communicationService: context.read<CommunicationService>(),
        onNavigateToSection: (actionId) {
          final target = _sectionIdForAction(actionId);
          if (target != null) _setActiveSection(target);
        },
      ),
      BottomPanelTabIds.machineState => HierarchicalMachineStateView(
        lifecycle: lifecycle,
      ),
      BottomPanelTabIds.configuration => const MachineDefinitionView(),
      BottomPanelTabIds.mdi => Console(isActiveTab: lifecycle.isFocused),
      BottomPanelTabIds.history => const History(),
      BottomPanelTabIds.output => const Output(),
    };
  }

  List<WorkbenchPanel> _buildPanels(
    Set<BottomPanelTabIds> enabled,
    int taskCount,
  ) {
    return [
      for (final tab in BottomPanelTabIds.values)
        if (enabled.contains(tab))
          WorkbenchPanel(
            id: tab,
            label: tab.label,
            shortcut: _shortcutFor(tab),
            focusIntent: FocusBottomPanelTabIntent(tab),
            badge: tab == BottomPanelTabIds.tasks
                ? _tasksBadge(taskCount)
                : null,
            contentBuilder: (ctx, lifecycle) {
              final content = _contentFor(ctx, tab, lifecycle);
              // Panel-level mono policy: editor-derived panels blanket their
              // whole subtree in the editor font so labels, values, and any
              // stray text inherit it uniformly (§spec:editor-derived-surfaces).
              return tab.mono
                  ? DefaultTextStyle.merge(
                      style: ctx.workbenchTheme.editorStyle,
                      child: content,
                    )
                  : content;
            },
          ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Set<BottomPanelTabIds>>(
      valueListenable: _registeredTabs,
      builder: (context, enabled, _) {
        // The layout renders only the task count, on the Tasks badge, so it
        // rebuilds when the count changes rather than with every task-list
        // emit (§spec:widget-rebuild-scope).
        return BlocSelector<UserTasksCubit, List<UserTask>, int>(
          selector: (tasks) => tasks.length,
          builder: (context, taskCount) {
            return WorkbenchPanelHost(
              panels: _buildPanels(enabled, taskCount),
              panelVisible: _panelVisible,
              initialActiveId: _activeTab,
              onTogglePanel: _togglePanel,
              onRegisterFocus: (focusById) => _focusPanelById = focusById,
              onActiveTabChanged: _handleActiveTabChanged,
              builder: (ctx, scope) {
                // Read (not watch) the persisted geometry: WorkbenchLayout
                // seeds it once, so rebuilding on later emits would have no
                // effect and would churn the whole layout on every drag commit.
                final cubit = context.read<AppPreferencesCubit>();
                return Shortcuts(
                  shortcuts: {
                    ...scope.shortcuts,
                    ..._ctrlVariantShortcuts,
                    ..._sidebarShortcuts,
                  },
                  child: WorkbenchShortcuts(
                    child: Actions(
                      actions: <Type, Action<Intent>>{
                        ToggleBottomPanelIntent:
                            CallbackAction<ToggleBottomPanelIntent>(
                              onInvoke: (_) {
                                _togglePanel();
                                return null;
                              },
                            ),
                        FocusBottomPanelTabIntent: _focusTabAction,
                        // Layout-customization toggles (§spec:ui-layout, View
                        // menu parity). Each flips the persisted flag; the
                        // cubit emit rebuilds the BlocBuilder below, which
                        // feeds the new value back into the controlled shell.
                        ToggleZenModeIntent:
                            CallbackAction<ToggleZenModeIntent>(
                              onInvoke: (_) {
                                cubit.setZenMode(!cubit.state.zenMode);
                                return null;
                              },
                            ),
                        ToggleCenteredLayoutIntent:
                            CallbackAction<ToggleCenteredLayoutIntent>(
                              onInvoke: (_) {
                                cubit.setCenteredLayout(
                                  !cubit.state.centeredLayout,
                                );
                                return null;
                              },
                            ),
                        ToggleSidebarPositionIntent:
                            CallbackAction<ToggleSidebarPositionIntent>(
                              onInvoke: (_) {
                                cubit.setSidebarOnRight(
                                  !cubit.state.sidebarOnRight,
                                );
                                return null;
                              },
                            ),
                        TogglePrimarySidebarIntent:
                            CallbackAction<TogglePrimarySidebarIntent>(
                              onInvoke: (_) {
                                cubit.setPrimarySidebarVisible(
                                  !cubit.state.primarySidebarVisible,
                                );
                                return null;
                              },
                            ),
                        ToggleSecondarySidebarIntent:
                            CallbackAction<ToggleSecondarySidebarIntent>(
                              onInvoke: (_) {
                                cubit.setSecondarySidebarVisible(
                                  !cubit.state.secondarySidebarVisible,
                                );
                                return null;
                              },
                            ),
                        ToggleStatusBarIntent:
                            CallbackAction<ToggleStatusBarIntent>(
                              onInvoke: (_) {
                                cubit.setStatusBarVisible(
                                  !cubit.state.statusBarVisible,
                                );
                                return null;
                              },
                            ),
                        SetPanelAlignmentIntent:
                            CallbackAction<SetPanelAlignmentIntent>(
                              onInvoke: (intent) {
                                cubit.setPanelAlignment(intent.alignment.name);
                                return null;
                              },
                            ),
                      },
                      child: BlocBuilder<AppPreferencesCubit, AppPreferences>(
                        builder: (context, prefs) {
                          final sidebarPosition = prefs.sidebarOnRight
                              ? WorkbenchSidebarPosition.right
                              : WorkbenchSidebarPosition.left;
                          return WorkbenchMenuBar(
                            applicationMenuLabel: 'Rove',
                            // Canon View menu (§spec:ui-layout,
                            // workbench_shell §menu-model): appearance toggles
                            // nested in an Appearance submenu as real
                            // checkables/radios; the shell's panel-focus
                            // commands stay at top level. State rides
                            // `checked`/`selected`, not label swaps.
                            entries: [
                              WorkbenchMenuSubmenu(
                                label: 'Appearance',
                                children: [
                                  WorkbenchMenuCheckbox(
                                    intent: const ToggleZenModeIntent(),
                                    label: 'Zen Mode',
                                    checked: prefs.zenMode,
                                  ),
                                  WorkbenchMenuCheckbox(
                                    intent: const ToggleCenteredLayoutIntent(),
                                    label: 'Centered Layout',
                                    checked: prefs.centeredLayout,
                                  ),
                                  const WorkbenchMenuSeparator(),
                                  WorkbenchMenuCheckbox(
                                    intent: const TogglePrimarySidebarIntent(),
                                    label: 'Primary Side Bar',
                                    checked: prefs.primarySidebarVisible,
                                    shortcut: const SingleActivator(
                                      LogicalKeyboardKey.keyB,
                                      meta: true,
                                    ),
                                  ),
                                  WorkbenchMenuCheckbox(
                                    intent:
                                        const ToggleSecondarySidebarIntent(),
                                    label: 'Secondary Side Bar',
                                    checked: prefs.secondarySidebarVisible,
                                    shortcut: const SingleActivator(
                                      LogicalKeyboardKey.keyB,
                                      meta: true,
                                      alt: true,
                                    ),
                                  ),
                                  WorkbenchMenuCheckbox(
                                    intent: const ToggleStatusBarIntent(),
                                    label: 'Status Bar',
                                    checked: prefs.statusBarVisible,
                                  ),
                                  WorkbenchMenuCheckbox(
                                    intent: const ToggleBottomPanelIntent(),
                                    label: 'Panel',
                                    checked: _panelVisible,
                                    shortcut: const SingleActivator(
                                      LogicalKeyboardKey.keyJ,
                                      meta: true,
                                    ),
                                  ),
                                  const WorkbenchMenuSeparator(),
                                  WorkbenchViewMenuTab(
                                    intent: const ToggleSidebarPositionIntent(),
                                    label: prefs.sidebarOnRight
                                        ? 'Move Primary Side Bar Left'
                                        : 'Move Primary Side Bar Right',
                                  ),
                                  WorkbenchMenuSubmenu(
                                    label: 'Align Panel',
                                    children: [
                                      for (final a
                                          in WorkbenchPanelAlignment.values)
                                        WorkbenchMenuRadio(
                                          intent: SetPanelAlignmentIntent(a),
                                          label: _panelAlignmentLabel(a),
                                          selected:
                                              _parsePanelAlignment(
                                                prefs.panelAlignment,
                                              ) ==
                                              a,
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                              const WorkbenchMenuSeparator(),
                              ...scope.viewMenuTabs,
                            ],
                            // NotificationHost overlays the workbench so
                            // toast cards render bottom-right inside the
                            // app frame, above every workbench surface but
                            // below platform modals (SPEC §spec:notification-center,
                            // workbench_shell §10).
                            child: NotificationHost(
                              service: context.read<NotificationService>(),
                              bottomInset:
                                  WorkbenchLayoutConstants.statusBarHeight,
                              child: WorkbenchLayout(
                                activityBarItems: _buildActivityBarItems(),
                                editor: MainView(
                                  child: widget.visualizerRenderer,
                                ),
                                containerBuilder: _buildContainerSpec,
                                bottomPanel: scope.tabbedPanel,
                                statusBar: StatusBar(
                                  onUserTasksClick: _handleUserTasksClick,
                                ),
                                showBottomPanel: _panelVisible,
                                activeViewContainerId: _activeSectionId,
                                onViewContainerChanged: _setActiveSection,
                                // Seed-plus-commit geometry (§spec:ui-layout):
                                // the shell owns the live drag; seed once from
                                // disk and persist the committed value. Prefs
                                // load before runApp so the seed is persisted,
                                // not the default (the shell never re-seeds).
                                initialSidebarWidth: prefs.sidebarWidth,
                                onSidebarWidthChangeEnd: cubit.setSidebarWidth,
                                initialPanelHeight: prefs.panelHeight,
                                onPanelHeightChangeEnd: cubit.setPanelHeight,
                                // Controlled layout customization
                                // (§spec:ui-layout, View menu parity): the
                                // cubit owns and persists each flag; the View
                                // menu and VS Code shortcuts toggle it.
                                sidebarPosition: sidebarPosition,
                                onSidebarPositionChanged: (next) =>
                                    cubit.setSidebarOnRight(
                                      next == WorkbenchSidebarPosition.right,
                                    ),
                                sidebarVisible: prefs.primarySidebarVisible,
                                onSidebarVisibilityChanged:
                                    cubit.setPrimarySidebarVisible,
                                statusBarVisible: prefs.statusBarVisible,
                                onStatusBarVisibilityChanged:
                                    cubit.setStatusBarVisible,
                                zenMode: prefs.zenMode,
                                onZenModeChanged: cubit.setZenMode,
                                centeredLayout: prefs.centeredLayout,
                                onCenteredLayoutChanged:
                                    cubit.setCenteredLayout,
                                // Bottom-panel alignment (§spec:ui-layout):
                                // controlled + persisted like the other
                                // layout toggles; set via the Align Panel
                                // radio submenu.
                                panelAlignment: _parsePanelAlignment(
                                  prefs.panelAlignment,
                                ),
                                onPanelAlignmentChanged: (a) =>
                                    cubit.setPanelAlignment(a.name),
                                // Secondary side bar shows the Manual Control
                                // pane for now (§spec:ui-layout). It has no
                                // activity bar, so the host assigns the
                                // membership directly. One member, so the
                                // active id is pinned and the change callback
                                // has nothing to switch to.
                                secondaryViewContainerIds: const [
                                  _secondaryContainerId,
                                ],
                                secondaryActiveViewContainerId:
                                    _secondaryContainerId,
                                onSecondaryActiveViewContainerChanged: (_) {},
                                secondarySideBarVisible:
                                    prefs.secondarySidebarVisible,
                                onSecondarySideBarVisibilityChanged:
                                    cubit.setSecondarySidebarVisible,
                                initialSecondarySideBarWidth:
                                    prefs.secondarySidebarWidth,
                                onSecondarySideBarWidthChangeEnd:
                                    cubit.setSecondarySidebarWidth,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}

/// Host action for [FocusBottomPanelTabIntent]. Reports availability
/// by consulting a `ValueListenable<Set<BottomPanelTabIds>>` supplied
/// by the surrounding widget. The action forwards notifier changes via
/// [notifyActionListeners] so `WorkbenchMenuBar` re-renders each menu
/// entry's enabled state without a full rebuild.
class _FocusBottomPanelTabAction extends Action<FocusBottomPanelTabIntent> {
  _FocusBottomPanelTabAction({
    required ValueListenable<Set<BottomPanelTabIds>> registeredTabs,
    required ValueChanged<BottomPanelTabIds> onInvoke,
  }) : _registeredTabs = registeredTabs,
       _onInvoke = onInvoke {
    _registeredTabs.addListener(_handleRegisteredChanged);
  }

  final ValueListenable<Set<BottomPanelTabIds>> _registeredTabs;
  final ValueChanged<BottomPanelTabIds> _onInvoke;

  void _handleRegisteredChanged() => notifyActionListeners();

  @override
  bool isEnabled(FocusBottomPanelTabIntent intent) =>
      _registeredTabs.value.contains(intent.tab);

  @override
  Object? invoke(FocusBottomPanelTabIntent intent) {
    if (!isEnabled(intent)) return null;
    _onInvoke(intent.tab);
    return null;
  }

  void dispose() {
    _registeredTabs.removeListener(_handleRegisteredChanged);
  }
}

/// Activity bar sections
enum ActivitySection {
  sessionInitialization('Session Initialization'),
  workpieceSetup('Workpiece Setup'),
  filesAndJobs('Job Explorer'),
  runJob('Run Job'),
  appSettings('Settings');

  const ActivitySection(this.displayName);
  final String displayName;
}
