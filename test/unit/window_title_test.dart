import 'package:rove/window_title.dart';
import 'package:test/test.dart';

void main() {
  group('composeWindowTitle', () {
    const brand = 'Rove';

    group('no program loaded', () {
      for (final os in WindowTitlePlatform.values) {
        test('returns the brand name on ${os.name}', () {
          expect(composeWindowTitle(platform: os, filename: null), brand);
          expect(composeWindowTitle(platform: os, filename: ''), brand);
        });
      }
    });

    group('program loaded', () {
      test('macOS shows the base name alone', () {
        expect(
          composeWindowTitle(
            platform: WindowTitlePlatform.macOS,
            filename: 'job.ngc',
          ),
          'job.ngc',
        );
      });

      test('Linux shows the base name alone', () {
        expect(
          composeWindowTitle(
            platform: WindowTitlePlatform.linux,
            filename: 'job.ngc',
          ),
          'job.ngc',
        );
      });

      test('Windows appends the brand name', () {
        expect(
          composeWindowTitle(
            platform: WindowTitlePlatform.windows,
            filename: 'job.ngc',
          ),
          'job.ngc - Rove',
        );
      });
    });

    group('base name extraction', () {
      test('strips a POSIX path to its base name', () {
        expect(
          composeWindowTitle(
            platform: WindowTitlePlatform.macOS,
            filename: 'parts/bracket/job.ngc',
          ),
          'job.ngc',
        );
      });

      test('strips a Windows path to its base name', () {
        expect(
          composeWindowTitle(
            platform: WindowTitlePlatform.windows,
            filename: r'parts\bracket\job.ngc',
          ),
          'job.ngc - Rove',
        );
      });

      test('a trailing separator resolves to the last segment', () {
        expect(
          composeWindowTitle(
            platform: WindowTitlePlatform.macOS,
            filename: 'parts/job.ngc/',
          ),
          'job.ngc',
        );
      });
    });
  });

  group('windowTitlePlatformFor', () {
    test('maps desktop platforms to their enum value', () {
      expect(windowTitlePlatformFor(isMacOS: true), WindowTitlePlatform.macOS);
      expect(
        windowTitlePlatformFor(isWindows: true),
        WindowTitlePlatform.windows,
      );
      expect(windowTitlePlatformFor(isLinux: true), WindowTitlePlatform.linux);
    });

    test('returns null on non-desktop platforms', () {
      expect(windowTitlePlatformFor(), isNull);
    });
  });
}
