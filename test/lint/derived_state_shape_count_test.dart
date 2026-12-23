@Tags(['count-budget'])
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:rove_lint_shapes/rove_lint_shapes.dart';
import 'package:test/test.dart';

import '../utils/count_baseline.dart';

/// The sites in every file the count covers, read from disk.
///
/// The analyzer plugin reports the same sites from the same library
/// (packages/rove_analyzer_plugin), so the count and the editor agree.
List<DerivedStateSite> _scan() => [
  for (final package in derivedStateScannedPackages)
    for (final file in Directory(
      'packages/$package/lib',
    ).listSync(recursive: true))
      if (file is File &&
          isDerivedStateScanned(
            package,
            p.posix.joinAll(
              p.split(p.relative(file.path, from: 'packages/$package')),
            ),
          ))
        ...findDerivedStateShapes(file.readAsStringSync(), path: file.path),
];

void main() {
  /// @spec §spec:derived-state-ratchet — the count of each shape matches its baseline
  group('Derived-state shape count', () {
    late CountBaseline baseline;
    late List<DerivedStateSite> sites;

    setUpAll(() {
      baseline = CountBaseline.load();
      sites = _scan();
    });

    for (final shape in DerivedStateShape.values) {
      test(shape.metric, () {
        final found = sites.where((site) => site.shape == shape).toList();
        // The sites go to the output, so a failing count names the change.
        printOnFailure(found.join('\n'));
        baseline.check(shape.baselineKey, found.length);
      });
    }
  });
}
