/// Dart-side bridge that keeps the native window chrome in step with the
/// workbench theme.
///
/// Brightness travels over the canonical `workbench_shell/window_chrome`
/// method channel (workbench_shell SPEC §7.5); the window background
/// travels through `window_manager` (see [publishWindowBackdrop]).
///
/// The brightness contract matches the bundled example app
/// (`packages/workbench_shell/example/lib/main.dart`):
///
/// - **Channel:** `workbench_shell/window_chrome`
/// - **Method:** `setBrightness`
/// - **Argument:** `String` — `'light'` or `'dark'`
/// - **Direction:** unidirectional Dart → host.
/// - `MissingPluginException` is benign — Dart treats it as a no-op so
///   the signal degrades cleanly on platforms without a registered
///   receiver (Linux, iOS, Android).
library;

import 'dart:async';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, visibleForTesting;
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:window_manager/window_manager.dart';

final _log = Logger('WindowChrome');

/// Alpha of a fully opaque color, for [Color.withAlpha].
const int _opaqueAlpha = 0xFF;

/// Canonical method-channel name documented by workbench_shell §7.5.
@visibleForTesting
const String windowChromeChannelName = 'workbench_shell/window_chrome';

const MethodChannel _channel = MethodChannel(windowChromeChannelName);

/// Encode a [Brightness] into the canonical wire payload. Kept stable
/// so host runners can match against `'light'` / `'dark'` without
/// depending on Flutter's `Brightness.toString()` encoding.
String _brightnessPayload(Brightness brightness) =>
    brightness == Brightness.dark ? 'dark' : 'light';

/// Forward [brightness] to the host-window runner. Best-effort —
/// platforms without a receiver report `MissingPluginException`,
/// which is treated as a benign no-op.
///
/// Skipped on platforms whose runners do not ship a receiver (the
/// platform's native appearance handling already covers chrome
/// outside the Flutter view there).
Future<void> publishBrightness(Brightness brightness) async {
  switch (defaultTargetPlatform) {
    case TargetPlatform.macOS:
    case TargetPlatform.windows:
      break;
    case TargetPlatform.linux:
    case TargetPlatform.android:
    case TargetPlatform.iOS:
    case TargetPlatform.fuchsia:
      return;
  }
  try {
    await _channel.invokeMethod<void>(
      'setBrightness',
      _brightnessPayload(brightness),
    );
  } on MissingPluginException {
    // Host has not registered the receiver yet (e.g. development
    // start-up race, or platform that does not ship one). Subsequent
    // calls succeed once the runner wires up.
  } on PlatformException catch (e) {
    // Receiver rejected the payload. Log but don't crash — the chrome
    // still flips in-process.
    _log.warning('window_chrome setBrightness rejected: ${e.message}');
  }
}

/// Paint the native window background with the workbench [backdrop], so the
/// macOS title bar reads as part of the same band as the gutters and the
/// status bar.
///
/// The macOS runner sets `titlebarAppearsTransparent`, so AppKit draws the
/// title bar from the window background instead of its own material. The
/// color is forced opaque: a clear window background shows the desktop
/// through the title bar.
///
/// macOS only. Windows title bars are drawn by DWM and ignore the window
/// background; their brightness follows [publishBrightness].
Future<void> publishWindowBackdrop(Color backdrop) async {
  if (defaultTargetPlatform != TargetPlatform.macOS) return;
  try {
    await windowManager.setBackgroundColor(backdrop.withAlpha(_opaqueAlpha));
  } on MissingPluginException {
    // Runner not wired yet; the next theme change retries.
  } on PlatformException catch (e) {
    _log.warning('window_manager setBackgroundColor rejected: ${e.message}');
  }
}
