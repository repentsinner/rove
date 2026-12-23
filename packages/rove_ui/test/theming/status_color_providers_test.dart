import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_domain/rove_domain.dart'
    show ActivityIdle, ActivityToolChanging, SafetyOk;
import 'package:rove_ui/src/theming/status_color_providers.dart';

void main() {
  group('StatusColorProviders.getProviderForPlugins', () {
    test('empty list returns DefaultStatusColorProvider', () {
      final provider = StatusColorProviders.getProviderForPlugins([]);
      expect(provider, isA<DefaultStatusColorProvider>());
    });

    test('grblHAL plugin returns DefaultStatusColorProvider', () {
      final provider = StatusColorProviders.getProviderForPlugins(['grblHAL']);
      expect(provider, isA<DefaultStatusColorProvider>());
    });

    test(
      'Sienci Indicator Lights plugin returns SienciStatusColorProvider',
      () {
        final provider = StatusColorProviders.getProviderForPlugins([
          'Sienci Indicator Lights v1.0',
        ]);
        expect(provider, isA<SienciStatusColorProvider>());
      },
    );

    test('case-insensitive match returns SienciStatusColorProvider', () {
      final provider = StatusColorProviders.getProviderForPlugins([
        'SIENCI INDICATOR LIGHTS',
      ]);
      expect(provider, isA<SienciStatusColorProvider>());
    });
  });

  group('SienciStatusColorProvider', () {
    test('tool color is Magenta (255, 0, 255)', () {
      final provider = SienciStatusColorProvider();
      final toolColor = provider.getColorForDecomposedState(
        const SafetyOk(),
        const ActivityToolChanging(),
      );
      expect(toolColor, equals(const Color.fromRGBO(255, 0, 255, 1.0)));
    });

    test('idle color is White', () {
      final provider = SienciStatusColorProvider();
      final idleColor = provider.getColorForDecomposedState(
        const SafetyOk(),
        const ActivityIdle(),
      );
      expect(idleColor, equals(const Color.fromRGBO(255, 255, 255, 1.0)));
    });
  });
}
