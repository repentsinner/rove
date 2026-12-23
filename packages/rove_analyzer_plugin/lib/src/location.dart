import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/file_system/file_system.dart';
import 'package:path/path.dart' as p;

/// Where a file sits in the repository: its workspace package and its path
/// inside that package.
class RepositoryLocation {
  const RepositoryLocation({
    required this.package,
    required this.path,
    required this.root,
  });

  /// The file the rule is checking, located from [context].
  ///
  /// Returns null for a file outside a pub package.
  static RepositoryLocation? of(RuleContext context) {
    final packageRoot = context.package?.root;
    if (packageRoot == null) return null;
    final file = (context.currentUnit ?? context.definingUnit).file;
    final pathContext = file.provider.pathContext;
    final inPackage = p.posix.joinAll(
      pathContext.split(
        pathContext.relative(file.path, from: packageRoot.path),
      ),
    );
    // A workspace package sits at packages/<name>; the app is the root.
    final isWorkspaceMember = packageRoot.parent.shortName == packagesFolder;

    return RepositoryLocation(
      package: isWorkspaceMember ? packageRoot.shortName : app,
      path: inPackage,
      root: isWorkspaceMember ? packageRoot.parent.parent : packageRoot,
    );
  }

  /// The folder that holds the workspace packages.
  static const packagesFolder = 'packages';

  /// The [package] of a file in the app at the repository root.
  static const app = '';

  /// The workspace package's name, or [app].
  final String package;

  /// The path inside [package], with `/` separators: `lib/src/x.dart`.
  final String path;

  /// The repository root.
  final Folder root;

  /// Whether the file is under `lib/` of one of [packages].
  bool inLibOf(Iterable<String> packages) =>
      packages.contains(package) && path.startsWith('lib/');

  /// Whether the file is under [directory] of [package].
  bool isUnder(String package, String directory) =>
      this.package == package && path.startsWith('$directory/');
}
