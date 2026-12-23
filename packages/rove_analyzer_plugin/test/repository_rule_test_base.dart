import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';

/// A rule test whose file sits in a package of a repository shaped like
/// this one: the app at `/home/repo`, the workspace packages under
/// `/home/repo/packages`.
abstract class RepositoryRuleTest extends AnalysisRuleTest {
  /// The repository root.
  String get repositoryRoot => '$workspaceRootPath/repo';

  /// The workspace package under test, or `''` for the app.
  String get package;

  @override
  String get testPackageRootPath =>
      package.isEmpty ? repositoryRoot : '$repositoryRoot/packages/$package';

  /// The path of [pathInPackage] in the package under test.
  String pathOf(String pathInPackage) => '$testPackageRootPath/$pathInPackage';
}

/// The offset of the [occurrence]th [match] in [source].
int offsetOf(String source, String match, {int occurrence = 1}) {
  var offset = -1;
  for (var i = 0; i < occurrence; i++) {
    offset = source.indexOf(match, offset + 1);
    if (offset < 0) throw ArgumentError.value(match, 'match', 'not found');
  }

  return offset;
}
