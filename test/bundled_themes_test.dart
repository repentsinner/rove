import 'package:flutter_test/flutter_test.dart';
import 'package:rove_ui/rove_ui.dart';

/// Verify all bundled VS Code theme JSON files parse without error.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const loader = VscodeColorThemeLoader();
  const themes = [
    '2026_dark.json',
    '2026_light.json',
    'dark_modern.json',
    'light_modern.json',
    'dark_plus.json',
    'light_plus.json',
    'monokai.json',
    'solarized_dark.json',
    'solarized_light.json',
  ];

  for (final filename in themes) {
    test('bundled theme "$filename" loads and parses', () async {
      final colorMap = await loader.loadAsset(filename);

      expect(colorMap.name, isNotEmpty);
      expect(colorMap.baseType, anyOf('vs-dark', 'vs'));
      expect(colorMap.colors, isNotEmpty);
      // Verify a common token is present (from defaults or theme)
      expect(colorMap['editor.background'], isNotNull);
    });
  }
}
