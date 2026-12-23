import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Repository-layout assertions, so they resolve paths from the test file
/// rather than the working directory — `flutter test` may be invoked from the
/// package root or the repository root.
Directory _repoRoot() {
  var dir = Directory.current;
  while (!File('${dir.path}/pubspec.yaml').existsSync() ||
      !Directory('${dir.path}/macos').existsSync()) {
    final parent = dir.parent;
    if (parent.path == dir.path) {
      fail('could not locate the repository root from ${Directory.current}');
    }
    dir = parent;
  }
  return dir;
}

void main() {
  /// @spec §spec:apple-dependency-management — Apple platforms link native
  /// plugins through Swift Package Manager, not CocoaPods
  group('Apple dependency management', () {
    final root = _repoRoot();

    test('macOS carries no Podfile', () {
      // Flutter writes a Podfile when any plugin in the graph lacks an SPM
      // manifest, and the fallback is app-wide rather than per-plugin. Its
      // presence therefore means a dependency regressed and took every Apple
      // build with it — the build itself still succeeds, so this is the
      // observable signal.
      final podfile = File('${root.path}/macos/Podfile');
      expect(
        podfile.existsSync(),
        isFalse,
        reason:
            'macos/Podfile exists — a dependency without an SPM manifest has '
            'forced the whole application back onto CocoaPods. Check recently '
            'added or upgraded plugins for a missing Package.swift.',
      );
    });

    test('macOS carries no Podfile.lock', () {
      expect(
        File('${root.path}/macos/Podfile.lock').existsSync(),
        isFalse,
        reason:
            'macos/Podfile.lock exists — CocoaPods resolved dependencies '
            'for a platform that should link through Swift Package Manager.',
      );
    });

    test('iOS carries no Podfile', () {
      expect(
        File('${root.path}/ios/Podfile').existsSync(),
        isFalse,
        reason:
            'ios/Podfile exists — a dependency without an SPM manifest has '
            'forced the whole application back onto CocoaPods. Check recently '
            'added or upgraded plugins for a missing Package.swift.',
      );
    });

    test('iOS carries no Podfile.lock', () {
      expect(
        File('${root.path}/ios/Podfile.lock').existsSync(),
        isFalse,
        reason:
            'ios/Podfile.lock exists — CocoaPods resolved dependencies '
            'for a platform that should link through Swift Package Manager.',
      );
    });
  });
}
