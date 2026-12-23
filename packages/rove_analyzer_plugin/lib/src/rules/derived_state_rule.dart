import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/file_system/file_system.dart';
import 'package:rove_lint_shapes/rove_lint_shapes.dart';

import '../location.dart';

/// The derived-state shapes (§spec:derived-state-ratchet), each counted
/// against its budget in `.count-baseline`.
///
/// A shape is a ratchet, not a ban: the tree may hold as many unmarked
/// sites as the baseline allows. A file sees only itself, so the rule
/// counts the shape across every scanned file. While the count is within
/// the budget, no site is reported. Once it is above, every unmarked site
/// of that shape is reported, because no file can tell which site is the
/// new one. The count test at the repository root checks the same sites,
/// read by the same library, for an exact match.
class DerivedStateRule extends MultiAnalysisRule {
  DerivedStateRule()
    : super(name: ruleName, description: 'A copy of state kept by events.');

  static const ruleName = 'derived_state_shape';

  /// One code per shape, so a diagnostic names its metric.
  static final codes = {
    for (final shape in DerivedStateShape.values)
      shape: LintCode(
        'derived_state_${shape.metric}',
        'Derived state kept by events: ${_describe(shape)}. The tree has '
            '{0} unmarked sites of this shape, and .count-baseline allows {1}.',
        correctionMessage:
            "Derive the value from its owner's state. If this component "
            'owns the fact, mark the site with `// owns: <fact>` on its line '
            'or the line above.',
        severity: DiagnosticSeverity.WARNING,
      ),
  };

  static String _describe(DerivedStateShape shape) => switch (shape) {
    DerivedStateShape.subscriptionFieldAssignment =>
      "a field assigned inside a stream subscription's callback",
    DerivedStateShape.foreignReset =>
      "a call that clears or resets another component's state",
    DerivedStateShape.unsubscribedBuildRead =>
      'a build method reads a provided value without subscribing to it',
    DerivedStateShape.ignoringRebuildFilter =>
      'a rebuild filter ignores the states it is given',
    DerivedStateShape.selfResetRequest =>
      'a request that returns its own component to rest',
    DerivedStateShape.outcomeField =>
      "a state field holds an operation's outcome or message",
    DerivedStateShape.sideChannelEventWrite =>
      'an event task or toast written outside the event journal',
  };

  final _tally = _TreeTally();

  @override
  List<DiagnosticCode> get diagnosticCodes => codes.values.toList();

  @override
  bool get canUseParsedResult => true;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addCompilationUnit(this, _Visitor(this, context));
  }

  void _check(RuleContext context) {
    final location = RepositoryLocation.of(context);
    final unit = context.currentUnit;
    if (location == null ||
        unit == null ||
        !isDerivedStateScanned(location.package, location.path)) {
      return;
    }
    final sites = findDerivedStateShapes(unit.content, path: unit.file.path);
    if (sites.isEmpty) return;

    final budgets = _budgets(location.root);
    final counts = _tally.count(location.root, unit.file, sites);
    for (final site in sites) {
      final count = counts[site.shape] ?? 0;
      final budget = budgets[site.shape.baselineKey] ?? 0;
      if (count > budget) {
        reportAtOffset(
          site.offset,
          site.length,
          diagnosticCode: codes[site.shape]!,
          arguments: [count, budget],
        );
      }
    }
  }

  /// The budgets in the baseline at [root]. Without a readable baseline
  /// every budget is zero, so every site is reported.
  static Map<String, int> _budgets(Folder root) {
    final file = root.getFile(countBaselineFileName);
    try {
      return parseCountBaseline(file.readAsStringSync());
    } on FileSystemException {
      return const {};
    } on FormatException {
      return const {};
    }
  }
}

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this._rule, this._context);

  final DerivedStateRule _rule;
  final RuleContext _context;

  @override
  void visitCompilationUnit(CompilationUnit node) => _rule._check(_context);
}

/// The unmarked sites of every scanned file, kept per file until it
/// changes.
class _TreeTally {
  final _cache = <String, ({int stamp, List<DerivedStateSite> sites})>{};

  /// The count of each shape in the tree at [root], with [current]'s
  /// sites taken from the unit under analysis, which may be unsaved.
  Map<DerivedStateShape, int> count(
    Folder root,
    File current,
    List<DerivedStateSite> currentSites,
  ) {
    final counts = <DerivedStateShape, int>{};
    void add(List<DerivedStateSite> sites) {
      for (final site in sites) {
        counts[site.shape] = (counts[site.shape] ?? 0) + 1;
      }
    }

    add(currentSites);
    final packages = root.getFolder(RepositoryLocation.packagesFolder);
    for (final package in derivedStateScannedPackages) {
      final packageRoot = packages.getFolder(package);
      for (final file in _dartFiles(packageRoot.getFolder('lib'))) {
        if (file.path == current.path) continue;
        final inPackage = file.provider.pathContext
            .split(
              file.provider.pathContext.relative(
                file.path,
                from: packageRoot.path,
              ),
            )
            .join('/');
        if (isDerivedStateScanned(package, inPackage)) add(_sitesOf(file));
      }
    }

    return counts;
  }

  List<DerivedStateSite> _sitesOf(File file) {
    final stamp = file.modificationStamp;
    final cached = _cache[file.path];
    if (cached != null && cached.stamp == stamp) return cached.sites;
    final sites = findDerivedStateShapes(
      file.readAsStringSync(),
      path: file.path,
    );
    _cache[file.path] = (stamp: stamp, sites: sites);

    return sites;
  }

  static Iterable<File> _dartFiles(Folder folder) sync* {
    if (!folder.exists) return;
    for (final child in folder.getChildren()) {
      if (child is Folder) {
        yield* _dartFiles(child);
      } else if (child is File && child.path.endsWith('.dart')) {
        yield child;
      }
    }
  }
}
