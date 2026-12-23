import 'dart:io';

import 'package:rove_lint_shapes/rove_lint_shapes.dart';
import 'package:test/test.dart';

/// The committed count budgets (§spec:frame-budget-ratchet).
///
/// `.count-baseline` at the repository root holds one `<metric> <count>`
/// pair per line; `#` starts a comment. A count budget test measures a
/// metric and checks it here. Counts are exact on every machine, so the
/// check is exact too: a count above its baseline is a regression, and a
/// count below it means the change made the work cheaper and lowers the
/// baseline in the same commit.
class CountBaseline {
  /// Read the baseline from the repository root, the working directory of
  /// the root test suite.
  factory CountBaseline.load() =>
      CountBaseline._(parseCountBaseline(File(path).readAsStringSync()));

  CountBaseline._(this._counts);

  /// Path of the baseline file, relative to the repository root.
  static const path = countBaselineFileName;

  final Map<String, int> _counts;

  /// Fail unless [measured] equals the committed count for [metric].
  void check(String metric, int measured) {
    final baseline = _counts[metric];
    if (baseline == null) {
      fail('$metric measured $measured but has no entry in $path; add it.');
    }
    if (measured > baseline) {
      fail(
        '$metric measured $measured, above its baseline of $baseline. '
        'Make the work cheaper; the baseline does not rise.',
      );
    }
    if (measured < baseline) {
      fail(
        '$metric measured $measured, below its baseline of $baseline. '
        'Lower it in $path to $measured in this change.',
      );
    }
  }
}
