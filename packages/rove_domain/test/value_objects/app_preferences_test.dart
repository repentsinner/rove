import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

void main() {
  group('AppPreferences', () {
    test('defaults expose the expected initial values', () {
      const prefs = AppPreferences();

      expect(prefs.colorThemeName, 'dark_modern.json');
      expect(prefs.visualizerVariant, 'classic');
      // Brightness-paired theme defaults (workbench_shell §7.5).
      expect(prefs.themeMode, AppThemeMode.system);
      expect(prefs.preferredLight, 'light_modern.json');
      expect(prefs.preferredDark, 'dark_modern.json');
      // Layout geometry has no default — null means "use the shell's own
      // default" (§spec:ui-layout, Layout geometry persistence).
      expect(prefs.sidebarWidth, isNull);
      expect(prefs.panelHeight, isNull);
      // View/alignment state defaults (§spec:ui-layout).
      expect(prefs.activeSectionId, isNull);
      expect(prefs.viewPaneSizes, isEmpty);
      expect(prefs.panelAlignment, 'center');
    });

    test('copyWith overrides view/alignment fields', () {
      const prefs = AppPreferences();

      final updated = prefs.copyWith(
        activeSectionId: 'runJob',
        viewPaneSizes: {
          'workpieceSetup': {'probe': 200},
        },
        panelAlignment: 'right',
      );

      expect(updated.activeSectionId, 'runJob');
      expect(updated.viewPaneSizes['workpieceSetup'], {'probe': 200});
      expect(updated.panelAlignment, 'right');
      // Unchanged fields keep their values.
      expect(updated.panelHeight, isNull);
    });

    test('copyWith overrides only the named fields', () {
      const prefs = AppPreferences();

      final updated = prefs.copyWith(
        themeMode: AppThemeMode.dark,
        preferredLight: '2026_light.json',
      );

      expect(updated.themeMode, AppThemeMode.dark);
      expect(updated.preferredLight, '2026_light.json');
      // Unchanged fields keep their original values.
      expect(updated.preferredDark, 'dark_modern.json');
      expect(updated.colorThemeName, 'dark_modern.json');
      expect(updated.visualizerVariant, 'classic');
    });

    test('copyWith with no arguments returns equivalent values', () {
      const prefs = AppPreferences(
        themeMode: AppThemeMode.light,
        preferredLight: '2026_light.json',
        preferredDark: '2026_dark.json',
      );

      final copy = prefs.copyWith();

      expect(copy.themeMode, prefs.themeMode);
      expect(copy.preferredLight, prefs.preferredLight);
      expect(copy.preferredDark, prefs.preferredDark);
    });
  });

  group('AppPreferences.pinnedItemKeys', () {
    test('defaults to an empty per-profile map', () {
      const prefs = AppPreferences();
      expect(prefs.pinnedItemKeys, isEmpty);
    });

    test('copyWith replaces the pinned-key map', () {
      const prefs = AppPreferences();
      final updated = prefs.copyWith(
        pinnedItemKeys: {
          'Shapeoko': ['Realtime Status/Position/X', 'Pins & Signals/foo'],
        },
      );

      expect(updated.pinnedItemKeys['Shapeoko'], [
        'Realtime Status/Position/X',
        'Pins & Signals/foo',
      ]);
      // Unrelated fields survive.
      expect(updated.colorThemeName, 'dark_modern.json');
    });

    test('copyWith without the map preserves existing pins', () {
      final prefs = const AppPreferences().copyWith(
        pinnedItemKeys: {
          'Shapeoko': ['Realtime Status/Position/X'],
        },
      );
      final copy = prefs.copyWith(colorThemeName: 'light_modern.json');
      expect(copy.pinnedItemKeys['Shapeoko'], ['Realtime Status/Position/X']);
    });
  });

  group('AppPreferences layout geometry', () {
    test('copyWith sets sidebar width and panel height', () {
      final updated = const AppPreferences().copyWith(
        sidebarWidth: 320,
        panelHeight: 240,
      );
      expect(updated.sidebarWidth, 320);
      expect(updated.panelHeight, 240);
      // Unrelated fields survive.
      expect(updated.colorThemeName, 'dark_modern.json');
    });

    test('copyWith without geometry preserves existing values', () {
      final prefs = const AppPreferences().copyWith(
        sidebarWidth: 320,
        panelHeight: 240,
      );
      final copy = prefs.copyWith(colorThemeName: 'light_modern.json');
      expect(copy.sidebarWidth, 320);
      expect(copy.panelHeight, 240);
    });
  });

  group('AppPreferences layout customization', () {
    test('defaults match the shell defaults, except the secondary bar', () {
      const prefs = AppPreferences();
      expect(prefs.sidebarOnRight, isFalse);
      expect(prefs.primarySidebarVisible, isTrue);
      // Rove diverges here: the secondary hosts Manual Control and is shown by
      // default (§spec:ui-layout), unlike the shell's hidden default.
      expect(prefs.secondarySidebarVisible, isTrue);
      expect(prefs.statusBarVisible, isTrue);
      expect(prefs.zenMode, isFalse);
      expect(prefs.centeredLayout, isFalse);
      expect(prefs.secondarySidebarWidth, isNull);
    });

    test('copyWith overrides each customization flag', () {
      final updated = const AppPreferences().copyWith(
        sidebarOnRight: true,
        primarySidebarVisible: false,
        secondarySidebarVisible: true,
        statusBarVisible: false,
        zenMode: true,
        centeredLayout: true,
        secondarySidebarWidth: 280,
      );
      expect(updated.sidebarOnRight, isTrue);
      expect(updated.primarySidebarVisible, isFalse);
      expect(updated.secondarySidebarVisible, isTrue);
      expect(updated.statusBarVisible, isFalse);
      expect(updated.zenMode, isTrue);
      expect(updated.centeredLayout, isTrue);
      expect(updated.secondarySidebarWidth, 280);
      // Unrelated fields survive.
      expect(updated.colorThemeName, 'dark_modern.json');
    });

    test('copyWith without flags preserves existing values', () {
      final prefs = const AppPreferences().copyWith(
        sidebarOnRight: true,
        statusBarVisible: false,
      );
      final copy = prefs.copyWith(colorThemeName: 'light_modern.json');
      expect(copy.sidebarOnRight, isTrue);
      expect(copy.statusBarVisible, isFalse);
    });
  });

  group('AppThemeMode', () {
    test('exposes system, light, and dark variants', () {
      expect(AppThemeMode.values, hasLength(3));
      expect(
        AppThemeMode.values,
        containsAll(<AppThemeMode>[
          AppThemeMode.system,
          AppThemeMode.light,
          AppThemeMode.dark,
        ]),
      );
    });
  });
}
