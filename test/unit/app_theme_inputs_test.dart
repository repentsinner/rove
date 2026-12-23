import 'package:rove/app.dart';
import 'package:rove_domain/rove_domain.dart' show AppPreferences, AppThemeMode;
import 'package:test/test.dart';

void main() {
  // @spec §spec:widget-rebuild-scope — the app root rebuilds only when the
  // preferences it renders change.
  group('appThemeInputsChanged', () {
    const base = AppPreferences();

    test('ignores preferences the app root does not render', () {
      expect(
        appThemeInputsChanged(
          base,
          base.copyWith(sidebarWidth: 320, zenMode: true, panelHeight: 200),
        ),
        isFalse,
      );
    });

    test('reports a theme mode change', () {
      expect(
        appThemeInputsChanged(
          base,
          base.copyWith(themeMode: AppThemeMode.light),
        ),
        isTrue,
      );
    });

    test('reports a preferred light or dark theme change', () {
      expect(
        appThemeInputsChanged(
          base,
          base.copyWith(preferredLight: 'other_light.json'),
        ),
        isTrue,
      );
      expect(
        appThemeInputsChanged(
          base,
          base.copyWith(preferredDark: 'other_dark.json'),
        ),
        isTrue,
      );
    });

    test('reports a visualizer variant change', () {
      expect(
        appThemeInputsChanged(
          base,
          base.copyWith(visualizerVariant: 'highContrast'),
        ),
        isTrue,
      );
    });
  });
}
