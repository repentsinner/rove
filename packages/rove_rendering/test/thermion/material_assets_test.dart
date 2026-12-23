import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tech_lines/tech_lines.dart'
    show expectedFilamatVersion, readFilamatVersion;
import 'package:tech_vis_thermion/tech_vis_thermion.dart'
    show GroundFadeParameters, GroundFillMaterialService;
import 'package:vector_math/vector_math_64.dart' as vm;

final _fade = GroundFadeParameters(
  center: vm.Vector3(1, 2, 3),
  u: vm.Vector3(1, 0, 0),
  v: vm.Vector3(0, 0, -1),
  radius: 80,
);

/// The parameter names a material source declares.
Set<String> _declared(String source) => {
  for (final m in RegExp(r'name\s*:\s*(\w+)').allMatches(source)) m.group(1)!,
};

void main() {
  group('committed material assets', () {
    // Ties the constant to what actually ships. tools/ci/materials.sh
    // separately proves those blobs came from the matc matching thermion's
    // Filament, so the two checks together keep the constant honest without
    // anyone maintaining it by hand.
    test('every committed .filamat is at the expected version', () {
      // The app's own materials, and the billboard material
      // tech_vis_thermion ships as a package asset.
      final dirs = [
        Directory('../../assets/materials'),
        Directory('../tech_vis_thermion/assets/materials'),
      ];
      final materials = <File>[];
      for (final dir in dirs) {
        expect(
          dir.existsSync(),
          isTrue,
          reason: 'expected ${dir.absolute.path} to exist',
        );
        final found = dir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.filamat'))
            .toList();
        expect(found, isNotEmpty, reason: 'no .filamat assets in ${dir.path}');
        materials.addAll(found);
      }

      for (final file in materials) {
        final version = readFilamatVersion(file.readAsBytesSync());
        expect(
          version,
          expectedFilamatVersion,
          reason:
              '${file.uri.pathSegments.last} is version $version; recompile '
              'with ./tools/build.sh compile-materials',
        );
      }
    });
  });

  /// @spec §spec:model-measurements — the fill fades out where the grid does
  group('ground materials', () {
    test('names its values as ground_fade.params declares them', () {
      final declared = RegExp(r'name : (\w+)')
          .allMatches(
            File('../../materials/ground_fade.params').readAsStringSync(),
          )
          .map((m) => m.group(1))
          .toSet();

      expect(_fade.values.keys.toSet(), declared);
    });

    test('the fill declares its color and every fade parameter', () {
      final declared = _declared(
        File('../../materials/ground_fill.mat').readAsStringSync(),
      );

      expect(declared, contains(GroundFillMaterialService.paramFillColor));
      expect(declared, containsAll(_fade.values.keys));
    });

    test('the fill and the grid style fade through one shared source', () {
      final fill = File('../../materials/ground_fill.mat').readAsStringSync();
      final style = File(
        '../../materials/ground_grid_style.fs',
      ).readAsStringSync();
      final build = File(
        '../../tools/compile-line-styles.sh',
      ).readAsStringSync();

      expect(fill, contains('#include "ground_fade.fs"'));
      expect(fill, contains('groundFade('));
      expect(style, contains('groundFade('));
      // compile_style.sh takes one source, so the build puts the shared
      // fade ahead of the style.
      expect(build, contains('ground_fade.fs'));
      expect(build, contains('ground_grid_style.fs'));
    });
  });
}
