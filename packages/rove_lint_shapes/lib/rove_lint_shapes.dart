/// The code shapes the repository's ratchets count, matched in syntax.
///
/// The analyzer plugin (`packages/rove_analyzer_plugin`) reports each site,
/// and the count tests at the repository root check the totals against
/// `.count-baseline`. Both read the sites from this library, so the editor
/// and the count never disagree.
library;

export 'src/count_baseline.dart';
export 'src/derived_state_shapes.dart';
