import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

void main() {
  group('CachedBuildInfo', () {
    test('round-trips through JSON serialization', () {
      const original = CachedBuildInfo(
        controllerUrl: 'ws://192.168.5.1:81',
        plugins: {'Bootloader Entry': 'v0.01', 'FS macro plugin': 'v0.05'},
        systemInfo: {'Board': 'BTT SKR 2'},
        cachedAt: '2025-01-15T10:30:00.000Z',
      );

      final json = original.toJson();
      final restored = CachedBuildInfo.fromJson(json);

      expect(restored, equals(original));
    });

    test('fromJson returns null for malformed data', () {
      expect(CachedBuildInfo.fromJson({'garbage': 42}), isNull);
    });

    test('fromJson handles missing plugins/systemInfo gracefully', () {
      final result = CachedBuildInfo.fromJson({
        'controllerUrl': 'ws://host',
        'cachedAt': '2025-01-01T00:00:00Z',
      });

      expect(result, isNotNull);
      expect(result!.plugins, isEmpty);
      expect(result.systemInfo, isEmpty);
    });

    test('hasData returns true when plugins are present', () {
      const info = CachedBuildInfo(
        controllerUrl: 'ws://host',
        plugins: {'p': 'v1'},
        systemInfo: {},
        cachedAt: '2025-01-01T00:00:00Z',
      );
      expect(info.hasData, isTrue);
    });

    test('hasData returns true when systemInfo is present', () {
      const info = CachedBuildInfo(
        controllerUrl: 'ws://host',
        plugins: {},
        systemInfo: {'Board': 'x'},
        cachedAt: '2025-01-01T00:00:00Z',
      );
      expect(info.hasData, isTrue);
    });

    test('hasData returns false when both are empty', () {
      const info = CachedBuildInfo(
        controllerUrl: 'ws://host',
        plugins: {},
        systemInfo: {},
        cachedAt: '2025-01-01T00:00:00Z',
      );
      expect(info.hasData, isFalse);
    });

    test('equality holds for identical data', () {
      const a = CachedBuildInfo(
        controllerUrl: 'ws://host',
        plugins: {'p': 'v1'},
        systemInfo: {'k': 'v'},
        cachedAt: '2025-01-01T00:00:00Z',
      );
      const b = CachedBuildInfo(
        controllerUrl: 'ws://host',
        plugins: {'p': 'v1'},
        systemInfo: {'k': 'v'},
        cachedAt: '2025-01-01T00:00:00Z',
      );
      expect(a, equals(b));
    });
  });
}
