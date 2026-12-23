/// Composes the native desktop window title from the loaded program
/// (§spec:window-title).
///
/// Pure logic only — no `dart:io`, no Flutter, no `window_manager`. The
/// platform is passed in as [WindowTitlePlatform] so the composer is
/// unit-testable without mocking `Platform`. The runtime side-effect
/// (`windowManager.setTitle`) and the Explorer-selection listener live in
/// `app.dart`, which supplies the platform via [windowTitlePlatformFor].
library;

import 'package:path/path.dart' as p;
import 'package:rove/window_title_platform.dart';

export 'package:rove/window_title_platform.dart' show WindowTitlePlatform;

/// Brand name shown when no program is loaded (§spec:brand-identity).
const String _brand = 'Rove';

/// Composes the window title for [platform] given the loaded program's
/// [filename].
///
/// With no program loaded ([filename] null or empty) the title is the brand
/// name on every platform. With a program loaded the title carries the file's
/// **base name** (not its path within the program tree): macOS and Linux show
/// the base name alone; Windows appends the brand (`<name> - Rove`). See the
/// per-platform rationale in §spec:window-title.
String composeWindowTitle({
  required WindowTitlePlatform platform,
  required String? filename,
}) {
  if (filename == null || filename.isEmpty) return _brand;

  // Accept both POSIX and Windows separators — a program's stored filename
  // may use either depending on the controller backend (§spec:program-library).
  final base = p.basename(filename.replaceAll(r'\', '/'));
  if (base.isEmpty) return _brand;

  return switch (platform) {
    WindowTitlePlatform.macOS || WindowTitlePlatform.linux => base,
    WindowTitlePlatform.windows => '$base - $_brand',
  };
}

/// Maps the running OS to a [WindowTitlePlatform], or null on mobile.
///
/// Defaults match `Platform.isMacOS` / `isWindows` / `isLinux`; the caller
/// passes those at the app root. A null result means "no window title" — the
/// listener treats it as a no-op (§spec:platform-scope).
WindowTitlePlatform? windowTitlePlatformFor({
  bool isMacOS = false,
  bool isWindows = false,
  bool isLinux = false,
}) {
  if (isMacOS) return WindowTitlePlatform.macOS;
  if (isWindows) return WindowTitlePlatform.windows;
  if (isLinux) return WindowTitlePlatform.linux;

  return null;
}
