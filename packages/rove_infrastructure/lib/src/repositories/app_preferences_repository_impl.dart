import 'dart:convert';

import 'package:rove_domain/rove_domain.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// SharedPreferences-backed implementation of [AppPreferencesRepository].
class SharedPreferencesAppPreferencesRepository
    implements AppPreferencesRepository {
  static const _keyColorTheme = 'rove.colorTheme';
  static const _keyVisualizerVariant = 'rove.visualizerVariant';
  // Brightness-paired theme keys (workbench_shell §7.5).
  static const _keyThemeMode = 'rove.themeMode';
  static const _keyPreferredLight = 'rove.preferredLight';
  static const _keyPreferredDark = 'rove.preferredDark';
  // Per-profile Status-panel pin keys (§spec:pinned-status-items). Stored as
  // a JSON object {profileName: [orderedKeys]} so the operator's manual
  // ordering survives restart.
  static const _keyPinnedItems = 'rove.pinnedItemKeys';
  // Workbench layout geometry (§spec:ui-layout, Layout geometry persistence).
  // Absent until the operator drags a sash, so load returns null → the shell
  // uses its own default.
  static const _keySidebarWidth = 'rove.sidebarWidth';
  static const _keyPanelHeight = 'rove.panelHeight';
  // Workbench layout customization (§spec:ui-layout, View menu parity). Bool
  // toggles default to the shell defaults when absent.
  static const _keySidebarOnRight = 'rove.sidebarOnRight';
  static const _keyPrimarySidebarVisible = 'rove.primarySidebarVisible';
  static const _keySecondarySidebarVisible = 'rove.secondarySidebarVisible';
  static const _keyStatusBarVisible = 'rove.statusBarVisible';
  static const _keyZenMode = 'rove.zenMode';
  static const _keyCenteredLayout = 'rove.centeredLayout';
  static const _keySecondarySidebarWidth = 'rove.secondarySidebarWidth';
  // Last-active primary section, per-container pane sash sizing, and bottom-
  // panel alignment (§spec:ui-layout). Absent until first change → shell/app
  // defaults apply.
  static const _keyActiveSection = 'rove.activeSectionId';
  static const _keyViewPaneSizes = 'rove.viewPaneSizes';
  static const _keyPanelAlignment = 'rove.panelAlignment';
  // View-stack order/expansion/visibility per container (§spec:view-stack).
  static const _keyViewPaneOrder = 'rove.viewPaneOrder';
  static const _keyViewPaneExpanded = 'rove.viewPaneExpanded';
  static const _keyViewPaneVisible = 'rove.viewPaneVisible';

  @override
  Future<AppPreferences> load() async {
    final prefs = await SharedPreferences.getInstance();
    const defaults = AppPreferences();
    return AppPreferences(
      colorThemeName:
          prefs.getString(_keyColorTheme) ?? defaults.colorThemeName,
      visualizerVariant:
          prefs.getString(_keyVisualizerVariant) ?? defaults.visualizerVariant,
      themeMode: _parseThemeMode(prefs.getString(_keyThemeMode)),
      preferredLight:
          prefs.getString(_keyPreferredLight) ?? defaults.preferredLight,
      preferredDark:
          prefs.getString(_keyPreferredDark) ?? defaults.preferredDark,
      pinnedItemKeys: _parseStringListMap(prefs.getString(_keyPinnedItems)),
      sidebarWidth: prefs.getDouble(_keySidebarWidth),
      panelHeight: prefs.getDouble(_keyPanelHeight),
      sidebarOnRight:
          prefs.getBool(_keySidebarOnRight) ?? defaults.sidebarOnRight,
      primarySidebarVisible:
          prefs.getBool(_keyPrimarySidebarVisible) ??
          defaults.primarySidebarVisible,
      secondarySidebarVisible:
          prefs.getBool(_keySecondarySidebarVisible) ??
          defaults.secondarySidebarVisible,
      statusBarVisible:
          prefs.getBool(_keyStatusBarVisible) ?? defaults.statusBarVisible,
      zenMode: prefs.getBool(_keyZenMode) ?? defaults.zenMode,
      centeredLayout:
          prefs.getBool(_keyCenteredLayout) ?? defaults.centeredLayout,
      secondarySidebarWidth: prefs.getDouble(_keySecondarySidebarWidth),
      activeSectionId: prefs.getString(_keyActiveSection),
      viewPaneSizes: _parseViewPaneSizes(prefs.getString(_keyViewPaneSizes)),
      panelAlignment:
          prefs.getString(_keyPanelAlignment) ?? defaults.panelAlignment,
      viewPaneOrder: _parseStringListMap(prefs.getString(_keyViewPaneOrder)),
      viewPaneExpanded: _parseNestedBoolMap(
        prefs.getString(_keyViewPaneExpanded),
      ),
      viewPaneVisible: _parseNestedBoolMap(
        prefs.getString(_keyViewPaneVisible),
      ),
    );
  }

  @override
  Future<void> save(AppPreferences preferences) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyColorTheme, preferences.colorThemeName);
    await prefs.setString(_keyVisualizerVariant, preferences.visualizerVariant);
    await prefs.setString(_keyThemeMode, preferences.themeMode.name);
    await prefs.setString(_keyPreferredLight, preferences.preferredLight);
    await prefs.setString(_keyPreferredDark, preferences.preferredDark);
    await prefs.setString(
      _keyPinnedItems,
      jsonEncode(preferences.pinnedItemKeys),
    );
    await _saveDoubleOrRemove(
      prefs,
      _keySidebarWidth,
      preferences.sidebarWidth,
    );
    await _saveDoubleOrRemove(prefs, _keyPanelHeight, preferences.panelHeight);
    await prefs.setBool(_keySidebarOnRight, preferences.sidebarOnRight);
    await prefs.setBool(
      _keyPrimarySidebarVisible,
      preferences.primarySidebarVisible,
    );
    await prefs.setBool(
      _keySecondarySidebarVisible,
      preferences.secondarySidebarVisible,
    );
    await prefs.setBool(_keyStatusBarVisible, preferences.statusBarVisible);
    await prefs.setBool(_keyZenMode, preferences.zenMode);
    await prefs.setBool(_keyCenteredLayout, preferences.centeredLayout);
    await _saveDoubleOrRemove(
      prefs,
      _keySecondarySidebarWidth,
      preferences.secondarySidebarWidth,
    );
    final activeSection = preferences.activeSectionId;
    if (activeSection == null) {
      await prefs.remove(_keyActiveSection);
    } else {
      await prefs.setString(_keyActiveSection, activeSection);
    }
    await prefs.setString(
      _keyViewPaneSizes,
      jsonEncode(preferences.viewPaneSizes),
    );
    await prefs.setString(_keyPanelAlignment, preferences.panelAlignment);
    await prefs.setString(
      _keyViewPaneOrder,
      jsonEncode(preferences.viewPaneOrder),
    );
    await prefs.setString(
      _keyViewPaneExpanded,
      jsonEncode(preferences.viewPaneExpanded),
    );
    await prefs.setString(
      _keyViewPaneVisible,
      jsonEncode(preferences.viewPaneVisible),
    );
  }

  /// Persist [value] under [key], or remove the key when null so a cleared
  /// geometry preference reverts to the shell default on next load.
  static Future<void> _saveDoubleOrRemove(
    SharedPreferences prefs,
    String key,
    double? value,
  ) async {
    if (value == null) {
      await prefs.remove(key);
    } else {
      await prefs.setDouble(key, value);
    }
  }

  /// Decode a persisted `{key: [strings]}` map (pinned keys, view-pane order).
  /// Returns an empty map on missing or malformed JSON so older installs (and
  /// corrupt entries) upgrade cleanly.
  static Map<String, List<String>> _parseStringListMap(String? raw) {
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      final result = <String, List<String>>{};
      for (final entry in decoded.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is String && value is List) {
          result[key] = [
            for (final k in value)
              if (k is String) k,
          ];
        }
      }
      return result;
    } on FormatException {
      return const {};
    }
  }

  /// Decode the persisted per-container pane-sizing map (container id →
  /// descriptor id → body height). Returns an empty map on missing or malformed
  /// JSON so older installs and corrupt entries upgrade cleanly.
  static Map<String, Map<String, double>> _parseViewPaneSizes(String? raw) {
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      final result = <String, Map<String, double>>{};
      for (final entry in decoded.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is String && value is Map) {
          final sizes = <String, double>{};
          for (final size in value.entries) {
            final id = size.key;
            final height = size.value;
            if (id is String && height is num) {
              sizes[id] = height.toDouble();
            }
          }
          result[key] = sizes;
        }
      }
      return result;
    } on FormatException {
      return const {};
    }
  }

  /// Decode a persisted nested bool map (container id → descriptor id → bool),
  /// used for per-view expansion and visibility. Empty map on missing/malformed
  /// JSON so older installs and corrupt entries upgrade cleanly.
  static Map<String, Map<String, bool>> _parseNestedBoolMap(String? raw) {
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      final result = <String, Map<String, bool>>{};
      for (final entry in decoded.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is String && value is Map) {
          final flags = <String, bool>{};
          for (final flag in value.entries) {
            final id = flag.key;
            final on = flag.value;
            if (id is String && on is bool) flags[id] = on;
          }
          result[key] = flags;
        }
      }
      return result;
    } on FormatException {
      return const {};
    }
  }

  /// Decode a persisted [AppThemeMode] name back to its enum value.
  /// Falls back to the default ([AppThemeMode.system]) on unknown or
  /// missing values so older installs upgrade cleanly.
  static AppThemeMode _parseThemeMode(String? raw) {
    if (raw == null) return const AppPreferences().themeMode;
    for (final mode in AppThemeMode.values) {
      if (mode.name == raw) return mode;
    }
    return const AppPreferences().themeMode;
  }
}
