import 'dart:async';
import 'dart:io';

import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_infrastructure/rove_infrastructure.dart';
import 'package:window_manager/window_manager.dart';

import './app.dart';
import 'di/injection.dart';

/// Native window options applied before the first frame.
@visibleForTesting
const WindowOptions windowOptions = WindowOptions(
  size: Size(1400, 900),
  center: true,
  minimumSize: Size(800, 600),
  skipTaskbar: false,
  title: 'Rove',
);

void main() async {
  final startupStopwatch = Stopwatch()..start();
  // ignore: avoid-ignoring-return-values
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize logging system
  LoggingService.initialize();

  // Initialize dependency injection
  await configureOpenDependencies();

  // Load persisted preferences before the first frame so WorkbenchLayout
  // seeds its sidebar width / panel height from disk (it seeds once and never
  // re-seeds — §spec:ui-layout, Layout geometry persistence).
  await getIt<AppPreferencesCubit>().loaded;

  // Configure window manager for desktop platforms only
  if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
    await windowManager.ensureInitialized();

    // Note: waitUntilReadyToShow expects VoidCallback but should really accept
    // AsyncCallback since the callback almost always needs to call other async
    // window_manager methods. This is a design flaw in the window_manager API.
    // We work around it by wrapping our async operations with unawaited().
    await windowManager.waitUntilReadyToShow(windowOptions, () {
      unawaited(
        (() async {
          await windowManager.show();
          await windowManager.focus();
        })(),
      );
    });
  }

  // fonts are loaded from local assets
  GoogleFonts.config.allowRuntimeFetching = false;

  runApp(App(startupStopwatch: startupStopwatch));
}
