import 'package:bloc/bloc.dart';
import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';

final _log = Logger('AppPreferencesCubit');

/// Manages application preferences (theme selection, visualizer variant).
///
/// Loads persisted preferences on construction and emits updated state
/// when preferences change.
@lazySingleton
class AppPreferencesCubit extends Cubit<AppPreferences> {
  final AppPreferencesRepository _repository;

  AppPreferencesCubit(this._repository) : super(const AppPreferences()) {
    _loaded = _load();
  }

  /// Completes when the initial load finishes (success or failure). Awaited
  /// before `runApp` so the first build seeds the shell's layout geometry from
  /// persisted values — `WorkbenchLayout` seeds once and never re-seeds, so a
  /// late-arriving load would be ignored (§spec:ui-layout, Layout geometry
  /// persistence).
  Future<void> get loaded => _loaded;
  late final Future<void> _loaded;

  Future<void> _load() async {
    try {
      final prefs = await _repository.load();
      emit(prefs);
      _log.fine(
        'Loaded preferences: theme=${prefs.colorThemeName}, '
        'variant=${prefs.visualizerVariant}',
      );
    } on Exception catch (e) {
      _log.warning('Failed to load preferences, using defaults: $e');
    }
  }

  /// Update the active color theme.
  Future<void> setColorTheme(String themeName) async {
    final updated = state.copyWith(colorThemeName: themeName);
    emit(updated);
    await _repository.save(updated);
  }

  /// Update the visualizer theme variant.
  Future<void> setVisualizerVariant(String variant) async {
    final updated = state.copyWith(visualizerVariant: variant);
    emit(updated);
    await _repository.save(updated);
  }

  /// Update the three-mode theme preference (workbench_shell §7.5).
  Future<void> setThemeMode(AppThemeMode mode) async {
    final updated = state.copyWith(themeMode: mode);
    emit(updated);
    await _repository.save(updated);
  }

  /// Update the preferred-light theme filename.
  Future<void> setPreferredLight(String filename) async {
    final updated = state.copyWith(preferredLight: filename);
    emit(updated);
    await _repository.save(updated);
  }

  /// Update the preferred-dark theme filename.
  Future<void> setPreferredDark(String filename) async {
    final updated = state.copyWith(preferredDark: filename);
    emit(updated);
    await _repository.save(updated);
  }

  /// Persist the sidebar width after a sash drag release
  /// (§spec:ui-layout, Layout geometry persistence). The shell owns the live
  /// width during the drag and commits the final value here, so this fires
  /// once per resize — not per frame.
  Future<void> setSidebarWidth(double width) async {
    final updated = state.copyWith(sidebarWidth: width);
    emit(updated);
    await _repository.save(updated);
  }

  /// Persist the bottom-panel height after a sash drag release. Mirrors
  /// [setSidebarWidth].
  Future<void> setPanelHeight(double height) async {
    final updated = state.copyWith(panelHeight: height);
    emit(updated);
    await _repository.save(updated);
  }

  /// Move the primary side bar to the right (true) or left (false) edge
  /// (§spec:ui-layout, View menu parity). Persisted like the geometry setters.
  Future<void> setSidebarOnRight(bool onRight) =>
      _update(state.copyWith(sidebarOnRight: onRight));

  /// Show or hide the primary side bar (VS Code Cmd/Ctrl+B).
  Future<void> setPrimarySidebarVisible(bool visible) =>
      _update(state.copyWith(primarySidebarVisible: visible));

  /// Show or hide the secondary side bar (VS Code Cmd/Ctrl+Alt+B).
  Future<void> setSecondarySidebarVisible(bool visible) =>
      _update(state.copyWith(secondarySidebarVisible: visible));

  /// Show or hide the status bar.
  Future<void> setStatusBarVisible(bool visible) =>
      _update(state.copyWith(statusBarVisible: visible));

  /// Toggle Zen mode (chrome hidden around the editor).
  Future<void> setZenMode(bool enabled) =>
      _update(state.copyWith(zenMode: enabled));

  /// Toggle the centered editor layout.
  Future<void> setCenteredLayout(bool enabled) =>
      _update(state.copyWith(centeredLayout: enabled));

  /// Persist the secondary side-bar width after a sash drag release. Mirrors
  /// [setSidebarWidth].
  Future<void> setSecondarySidebarWidth(double width) =>
      _update(state.copyWith(secondarySidebarWidth: width));

  /// Persist the last-active primary activity-bar section so the app reopens
  /// there on next launch (§spec:ui-layout).
  Future<void> setActiveSectionId(String sectionId) =>
      _update(state.copyWith(activeSectionId: sectionId));

  /// Persist a container's view-pane sash sizing (descriptor id → body height)
  /// after a drag release, merging over the existing per-container map so other
  /// containers' sizing is untouched (§spec:resize-geometry).
  Future<void> setViewPaneSizes(String containerId, Map<String, double> sizes) {
    final updated = Map<String, Map<String, double>>.from(state.viewPaneSizes);
    updated[containerId] = sizes;
    return _update(state.copyWith(viewPaneSizes: updated));
  }

  /// Persist the bottom-panel alignment (`WorkbenchPanelAlignment` name).
  Future<void> setPanelAlignment(String alignment) =>
      _update(state.copyWith(panelAlignment: alignment));

  /// Persist a container's view-pane render order (descriptor ids, hidden views
  /// included). Merges over the existing per-container map (§spec:view-stack).
  Future<void> setViewPaneOrder(String containerId, List<String> order) {
    final updated = Map<String, List<String>>.from(state.viewPaneOrder);
    updated[containerId] = order;
    return _update(state.copyWith(viewPaneOrder: updated));
  }

  /// Persist a single view's expansion state within [containerId]
  /// (§spec:section-disclosure).
  Future<void> setViewExpanded(
    String containerId,
    String viewId,
    bool expanded,
  ) => _update(
    state.copyWith(
      viewPaneExpanded: _mergedNestedBool(
        state.viewPaneExpanded,
        containerId,
        viewId,
        expanded,
      ),
    ),
  );

  /// Persist a single view's visibility within [containerId]
  /// (§spec:view-container-title).
  Future<void> setViewVisible(
    String containerId,
    String viewId,
    bool visible,
  ) => _update(
    state.copyWith(
      viewPaneVisible: _mergedNestedBool(
        state.viewPaneVisible,
        containerId,
        viewId,
        visible,
      ),
    ),
  );

  /// Merge one `container → view → bool` entry into [source], copying the outer
  /// and inner maps so the emitted state shares no mutable structure with the
  /// previous one.
  static Map<String, Map<String, bool>> _mergedNestedBool(
    Map<String, Map<String, bool>> source,
    String containerId,
    String viewId,
    bool value,
  ) {
    final outer = Map<String, Map<String, bool>>.from(source);
    final inner = Map<String, bool>.from(outer[containerId] ?? const {});
    inner[viewId] = value;
    outer[containerId] = inner;
    return outer;
  }

  /// Emit [updated] and persist it. Shared by the layout-customization setters.
  Future<void> _update(AppPreferences updated) async {
    emit(updated);
    await _repository.save(updated);
  }

  /// Replace the per-profile Status-panel pin-key map
  /// (§spec:pinned-status-items). Owned by `PinnedStatusItemsCubit`, which
  /// derives the ordered keys; this cubit persists and broadcasts them.
  Future<void> setPinnedItemKeys(
    Map<String, List<String>> pinnedItemKeys,
  ) async {
    final updated = state.copyWith(pinnedItemKeys: pinnedItemKeys);
    emit(updated);
    await _repository.save(updated);
  }
}
