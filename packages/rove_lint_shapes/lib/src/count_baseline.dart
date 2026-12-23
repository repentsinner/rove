/// The format of `.count-baseline` (§spec:frame-budget-ratchet): one
/// `<metric> <count>` pair per line, and `#` starts a comment.
library;

/// The name of the baseline file at the repository root.
const countBaselineFileName = '.count-baseline';

/// The counts in a baseline file's [content], by metric.
///
/// Throws a [FormatException] on a line that is not a metric and a count.
Map<String, int> parseCountBaseline(String content) {
  final counts = <String, int>{};
  for (final raw in content.split('\n')) {
    final line = raw.split('#').first.trim();
    if (line.isEmpty) continue;
    final fields = line.split(RegExp(r'\s+'));
    final count = fields.length == 2 ? int.tryParse(fields[1]) : null;
    if (count == null) {
      throw FormatException(
        '$countBaselineFileName: expected "<metric> <count>"',
        raw,
      );
    }
    counts[fields[0]] = count;
  }

  return counts;
}
