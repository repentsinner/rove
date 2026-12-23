import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:rove/di/injection.dart' show buildRendererView, getIt;
import 'package:rove/window_chrome.dart';
import 'package:rove/window_title.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart' show AppPreferences, AppThemeMode;
import 'package:rove_rendering/rove_rendering.dart'
    show
        GroundPalette,
        ThermionLabelTextResolver,
        VisualizerTheme,
        VisualizerThemeVariant;
import 'package:rove_ui/rove_ui.dart';
import 'package:window_manager/window_manager.dart';

final _log = Logger('App');

/// Whether [current] changes a preference the app root renders: the theme
/// mode, the preferred light and dark themes, or the visualizer variant.
///
/// Every other preference, such as sidebar geometry committed on each sash
/// drag, belongs to a widget below the root, so the root skips those emits
/// (§spec:widget-rebuild-scope).
bool appThemeInputsChanged(AppPreferences previous, AppPreferences current) =>
    previous.themeMode != current.themeMode ||
    previous.preferredLight != current.preferredLight ||
    previous.preferredDark != current.preferredDark ||
    previous.visualizerVariant != current.visualizerVariant;

/// Has [labels] rasterize at [ratio] display pixels per logical pixel, and
/// [scene] draw its labels again when that changes, as when the window
/// moves to a display of another density. A label stretched across several
/// display pixels per texel draws soft beside the native UI text.
void applyLabelPixelRatio(
  double ratio, {
  required ThermionLabelTextResolver labels,
  required SceneManager scene,
}) {
  if (labels.devicePixelRatio == ratio) return;
  labels.devicePixelRatio = ratio;
  scene.redrawLabels();
}

class App extends StatefulWidget {
  final Stopwatch startupStopwatch;

  const App({super.key, required this.startupStopwatch});

  @override
  State<App> createState() => _AppState();
}

class _AppState extends State<App> {
  /// Map a variant name string to the enum value.
  static VisualizerThemeVariant _parseVariant(String name) {
    return switch (name) {
      'highContrast' => VisualizerThemeVariant.highContrast,
      'colorblindSafe' => VisualizerThemeVariant.colorblindSafe,
      _ => VisualizerThemeVariant.classic,
    };
  }

  /// Bridge the domain-layer [AppThemeMode] to Flutter's [ThemeMode]
  /// the controller consumes. Keeps `rove_domain` Flutter-free.
  static ThemeMode _toThemeMode(AppThemeMode mode) {
    switch (mode) {
      case AppThemeMode.system:
        return ThemeMode.system;
      case AppThemeMode.light:
        return ThemeMode.light;
      case AppThemeMode.dark:
        return ThemeMode.dark;
    }
  }

  // The first AppPreferences snapshot drives controller seeding. The
  // controller is created lazily inside [build] on the first BLoC
  // emit (the cubit starts with defaults, so this fires on first
  // build) — created once and re-used across rebuilds.
  WorkbenchThemeController? _workbenchThemeController;
  Brightness? _publishedBrightness;
  Color? _publishedBackdrop;

  // Drives the native window title from the Explorer's selected program
  // (§spec:window-title). The selection lives in the FileManagementBloc
  // singleton (registered in GetIt, provider-scoped inside the rove_ui
  // AppIntegrationLayer). Subscribing to the singleton's stream from the
  // root app keeps the window_manager side-effect in `lib/` — rove_ui also
  // targets mobile and must not depend on window_manager. Null on mobile,
  // where there is no window title (§spec:platform-scope).
  static final WindowTitlePlatform? _titlePlatform = windowTitlePlatformFor(
    isMacOS: Platform.isMacOS,
    isWindows: Platform.isWindows,
    isLinux: Platform.isLinux,
  );
  StreamSubscription<FileManagementState>? _fileSelectionSub;
  String? _publishedTitle;

  // The visualizer theme variant last handed to the scene manager.
  VisualizerThemeVariant? _visualizerVariant;

  // The workbench theme the visualizer theme last handed to the scene
  // manager took its ground palette from. The controller hands back the
  // instance it cached for each theme, so identity is a sufficient key.
  WorkbenchTheme? _visualizerWorkbench;

  // The visualizer theme last handed to the scene manager. The visualizer
  // reads the same theme for the overlays it paints over the 3D view.
  CncSceneTheme? _visualizerTheme;

  // Domain theme is constant across chrome themes — palettes fix
  // hue/chroma and resolve tone against WorkbenchTheme.surfaceTone at
  // read time. See SPEC §spec:workbench-theme-ownership.
  static final RoveDomainTheme _domainTheme = RoveDomainTheme.defaults();

  // The visualizer shows the bound renderer's view, which the composition
  // root supplies (§spec:renderer-interface). Built once, so a theme
  // rebuild of the root leaves the layout below it alone, as the const
  // widget did (§spec:widget-rebuild-scope).
  final _integrationLayer = const AppIntegrationLayer(
    buildRendererView: buildRendererView,
  );

  @override
  void initState() {
    super.initState();
    // Schedule startup time logging for after first frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.startupStopwatch.stop();
      final ms = widget.startupStopwatch.elapsedMilliseconds;
      _log.info('App startup completed in ${ms}ms');
    });

    _startWindowTitleTracking();
  }

  /// Track the Explorer selection and retitle the window in step
  /// (§spec:window-title). No-op on mobile, where [_titlePlatform] is null.
  void _startWindowTitleTracking() {
    final platform = _titlePlatform;
    if (platform == null) return;

    final bloc = getIt<FileManagementBloc>();
    _applyWindowTitle(bloc.state.selectedFile?.filename, platform);
    _fileSelectionSub = bloc.stream.listen((state) {
      _applyWindowTitle(state.selectedFile?.filename, platform);
    });
  }

  void _applyWindowTitle(String? filename, WindowTitlePlatform platform) {
    final title = composeWindowTitle(platform: platform, filename: filename);
    if (title == _publishedTitle) return;
    _publishedTitle = title;
    unawaited(windowManager.setTitle(title));
  }

  WorkbenchThemeController _ensureController(AppPreferences prefs) {
    final existing = _workbenchThemeController;
    if (existing != null) return existing;
    // Editor-derived surfaces (Output panel, DRO numerics, tabular
    // values) stay on Inconsolata — rove's historical monospace —
    // while chrome typography (sidebar headings, panel tabs, status
    // bar) follows the platform UI sans canon (§spec:visualization-package-structure). Passing
    // editorFontFamily on the factory routes the override through
    // theme.editorStyle to every editor-derived token (§spec:machine-aware-toolpath-visualization).
    final controller = WorkbenchThemeController(
      initialTheme: WorkbenchTheme.fromVscodeColorMap(
        const VscodeColorMap(
          name: 'Dark Modern',
          baseType: 'vs-dark',
          colors: {},
        ),
        editorFontFamily: 'Inconsolata',
      ),
      editorFontFamily: 'Inconsolata',
      themeMode: _toThemeMode(prefs.themeMode),
      preferredLight: prefs.preferredLight,
      preferredDark: prefs.preferredDark,
    );
    controller.addListener(_handleControllerChanged);
    _workbenchThemeController = controller;
    // Push the initial brightness once after the first frame so the
    // host-window runner has its method channel registered before the
    // first invocation.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _handleControllerChanged();
    });

    return controller;
  }

  /// The visualizer theme for [variant] over [workbench], handed to the
  /// scene manager when either changes. The manager passes it to the
  /// renderer and composes the toolpath's per-vertex colors from it.
  ///
  /// The ground palette steps from the workbench's editor background toward
  /// its foreground, so the grid and the lookahead glow contrast with the
  /// background in a light theme as in a dark one.
  CncSceneTheme _publishVisualizerTheme(
    VisualizerThemeVariant variant,
    WorkbenchTheme workbench,
  ) {
    final published = _visualizerTheme;
    if (published != null &&
        variant == _visualizerVariant &&
        identical(workbench, _visualizerWorkbench)) {
      return published;
    }
    _visualizerVariant = variant;
    _visualizerWorkbench = workbench;
    final theme = VisualizerTheme.createTheme(
      variant,
      ground: GroundPalette.derive(
        background: workbench.editorBackground,
        foreground: workbench.foreground,
        secondaryText: workbench.descriptionForeground,
      ),
    );
    _visualizerTheme = theme;
    // The labels take the theme's text styles before the scene recomposes
    // them in it.
    getIt<ThermionLabelTextResolver>().theme = theme;
    getIt<SceneManager>().setVisualizerTheme(theme);

    return theme;
  }

  /// Reconcile the controller's slots with the latest persisted prefs.
  /// Setters are no-ops when the value is unchanged, so this is safe
  /// to call on every BLoC emit.
  void _syncController(
    WorkbenchThemeController controller,
    AppPreferences prefs,
  ) {
    controller.themeMode = _toThemeMode(prefs.themeMode);
    controller.preferredLight = prefs.preferredLight;
    controller.preferredDark = prefs.preferredDark;
  }

  void _handleControllerChanged() {
    final controller = _workbenchThemeController;
    if (controller == null) return;
    final backdrop = controller.theme.workbenchBackdrop;
    if (backdrop != _publishedBackdrop) {
      _publishedBackdrop = backdrop;
      unawaited(publishWindowBackdrop(backdrop));
    }
    final next = controller.brightness;
    if (next == _publishedBrightness) return;
    _publishedBrightness = next;
    unawaited(publishBrightness(next));
  }

  // The last ThemeData built and its inputs. The theme controller notifies
  // on every preference change, including ones that leave the active theme
  // in place, so an unchanged theme reuses its ThemeData rather than
  // composing an equal one. The controller caches each theme it loads and
  // hands back that instance, so identity is a sufficient key and skips
  // WorkbenchTheme's field-by-field equality.
  WorkbenchTheme? _themeDataSource;
  bool? _themeDataIsDark;
  ThemeData? _themeData;

  ThemeData _themeDataFor(
    WorkbenchTheme workbenchTheme, {
    required bool isDark,
  }) {
    final cached = _themeData;
    if (cached != null &&
        identical(_themeDataSource, workbenchTheme) &&
        _themeDataIsDark == isDark) {
      return cached;
    }
    _themeDataSource = workbenchTheme;
    _themeDataIsDark = isDark;
    final built = _buildThemeData(workbenchTheme, isDark: isDark);
    _themeData = built;

    return built;
  }

  ThemeData _buildThemeData(
    WorkbenchTheme workbenchTheme, {
    required bool isDark,
  }) {
    // No global `textTheme` override and no per-button-theme
    // `textStyle` override. Chrome falls back to the platform UI
    // sans by way of [WorkbenchTheme.chromeFontFamily] = null (the
    // §spec:visualization-package-structure canon). Editor-derived surfaces (DRO, Output panel,
    // tabular numerics) stay on Inconsolata via the
    // `editorFontFamily` parameter on the workbench theme factory
    // — that override flows through `theme.editorStyle` and the
    // editor-derived tokens (`loglineMessage`, `valueText`) to
    // every surface that opts into it. Surfaces that want a
    // CNC-specific monospace look (jog UI, status indicators)
    // shall ask for it locally via `theme.editorStyle.copyWith(...)`
    // — that keeps each typography decision explicit rather than
    // smuggling Inconsolata through Material's text-theme
    // inheritance.
    // Host owns the brightness, the domain theme extension, and icon
    // defaults. The chrome's Material theming (WorkbenchTheme extension +
    // VS Code button themes) is composed on top via `applyWorkbenchChrome`
    // — see SPEC §spec:workbench-chrome-theme-application/§spec:workbench-chrome-vscode-button. The helper preserves `_domainTheme` (a
    // non-WorkbenchTheme extension), installs the chrome theme, and drives
    // the `primary`/`secondaryContainer` color-scheme roles from the VS
    // Code button accent — so rove no longer hand-wires the button themes
    // or pins a primary color here.
    final base = ThemeData(
      extensions: <ThemeExtension>[_domainTheme],
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: Colors.grey,
        brightness: isDark ? Brightness.dark : Brightness.light,
      ),
      // Material Symbols variable-font defaults — see SPEC §spec:icon-system.
      iconTheme: const IconThemeData(
        fill: 0,
        weight: 200,
        grade: 0,
        opticalSize: 24,
      ),
    );

    return applyWorkbenchChrome(base, workbenchTheme);
  }

  @override
  void dispose() {
    unawaited(_fileSelectionSub?.cancel());
    final controller = _workbenchThemeController;
    if (controller != null) {
      controller.removeListener(_handleControllerChanged);
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocProvider.value(
      value: getIt<AppPreferencesCubit>(),
      child: BlocBuilder<AppPreferencesCubit, AppPreferences>(
        builder: (context, prefs) {
          final controller = _ensureController(prefs);
          _syncController(controller, prefs);

          return ChangeNotifierProvider<WorkbenchThemeController>.value(
            value: controller,
            // The controller notifies when the light or dark theme changes,
            // so the visualizer theme is published here, where the active
            // workbench theme is current.
            child: AnimatedBuilder(
              animation: controller,
              builder: (context, _) {
                final isDark = controller.brightness == Brightness.dark;
                final visualizerTheme = _publishVisualizerTheme(
                  _parseVariant(prefs.visualizerVariant),
                  controller.theme,
                );

                return Provider<CncSceneTheme>.value(
                  value: visualizerTheme,
                  child: MaterialApp(
                    home: _integrationLayer,
                    // Below MaterialApp, the window's pixel ratio is known
                    // and rebuilds this when it changes.
                    builder: (context, child) {
                      applyLabelPixelRatio(
                        MediaQuery.devicePixelRatioOf(context),
                        labels: getIt<ThermionLabelTextResolver>(),
                        scene: getIt<SceneManager>(),
                      );

                      return child ?? const SizedBox.shrink();
                    },
                    title: 'Rove',
                    theme: _themeDataFor(controller.theme, isDark: isDark),
                  ),
                );
              },
            ),
          );
        },
        buildWhen: appThemeInputsChanged,
      ),
    );
  }
}
