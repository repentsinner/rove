import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rove/window_chrome.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('publishBrightness', () {
    const channel = MethodChannel(windowChromeChannelName);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    });

    test('forwards Brightness.dark as "dark" on macOS', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await publishBrightness(Brightness.dark);
      expect(calls, hasLength(1));
      expect(calls.single.method, 'setBrightness');
      expect(calls.single.arguments, 'dark');
    });

    test('forwards Brightness.light as "light" on Windows', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      await publishBrightness(Brightness.light);
      expect(calls, hasLength(1));
      expect(calls.single.method, 'setBrightness');
      expect(calls.single.arguments, 'light');
    });

    test('does not call the channel on Linux', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      await publishBrightness(Brightness.dark);
      expect(calls, isEmpty);
    });

    test('does not call the channel on iOS', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await publishBrightness(Brightness.light);
      expect(calls, isEmpty);
    });

    test(
      'swallows MissingPluginException so first-launch races do not crash',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        messenger.setMockMethodCallHandler(channel, (_) async {
          throw MissingPluginException('no receiver yet');
        });
        // Must complete without throwing.
        await publishBrightness(Brightness.dark);
      },
    );

    test(
      'swallows PlatformException so receiver errors do not crash the app',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        messenger.setMockMethodCallHandler(channel, (_) async {
          throw PlatformException(code: 'invalid-argument');
        });
        await publishBrightness(Brightness.light);
      },
    );
  });

  group('publishWindowBackdrop', () {
    // The channel the window_manager package registers its host plugin on.
    const channel = MethodChannel('window_manager');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    });

    test('sets the window background to the backdrop on macOS', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await publishWindowBackdrop(const Color(0xFF002B36));
      expect(calls, hasLength(1));
      expect(calls.single.method, 'setBackgroundColor');
      expect(calls.single.arguments, {
        'backgroundColorA': 0xFF,
        'backgroundColorR': 0x00,
        'backgroundColorG': 0x2B,
        'backgroundColorB': 0x36,
      });
    });

    test('forces a translucent backdrop opaque', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await publishWindowBackdrop(const Color(0x80102030));
      expect((calls.single.arguments as Map)['backgroundColorA'], 0xFF);
    });

    test('never requests a clear window, which shows the desktop through the '
        'title bar', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await publishWindowBackdrop(const Color(0x00000000));
      expect(calls.single.arguments, {
        'backgroundColorA': 0xFF,
        'backgroundColorR': 0x00,
        'backgroundColorG': 0x00,
        'backgroundColorB': 0x00,
      });
    });

    for (final platform in [
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.iOS,
      TargetPlatform.android,
    ]) {
      test('does not call the channel on ${platform.name}', () async {
        debugDefaultTargetPlatformOverride = platform;
        await publishWindowBackdrop(const Color(0xFF002B36));
        expect(calls, isEmpty);
      });
    }

    test('swallows MissingPluginException', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      messenger.setMockMethodCallHandler(channel, (_) async {
        throw MissingPluginException('no receiver yet');
      });
      await publishWindowBackdrop(const Color(0xFF002B36));
    });

    test('swallows PlatformException', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      messenger.setMockMethodCallHandler(channel, (_) async {
        throw PlatformException(code: 'error');
      });
      await publishWindowBackdrop(const Color(0xFF002B36));
    });
  });
}
