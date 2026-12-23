import 'package:flutter_test/flutter_test.dart';
import 'package:rove/main.dart';

void main() {
  test('window background is never translucent', () {
    // A translucent NSWindow background shows the desktop through the macOS
    // title bar. Leaving the color unset keeps the platform's opaque default.
    final background = windowOptions.backgroundColor;
    if (background != null) {
      expect(background.a, 1.0);
    }
  });

  test('window options leave the title bar style to the runner', () {
    // On macOS, window_manager's setTitleBarStyle resets
    // titlebarAppearsTransparent, which the runner sets so the title bar
    // takes the theme backdrop, and marks the window non-opaque.
    expect(windowOptions.titleBarStyle, isNull);
  });
}
