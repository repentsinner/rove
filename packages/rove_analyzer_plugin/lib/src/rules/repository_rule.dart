import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';

import '../location.dart';

/// A rule that checks the files of some places in the repository, from
/// their syntax alone.
///
/// Every rule of this plugin reads syntax only, so the analysis server can
/// run the plugin on parsed units.
abstract class RepositoryRule extends AnalysisRule {
  RepositoryRule({
    required super.name,
    required super.description,
    required this.code,
  });

  final LintCode code;

  @override
  DiagnosticCode get diagnosticCode => code;

  @override
  bool get canUseParsedResult => true;

  /// Whether the rule checks the file at [location].
  bool appliesTo(RepositoryLocation location);

  /// Reports the violations in [unit].
  void check(CompilationUnit unit, RepositoryLocation location);

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    registry.addCompilationUnit(this, _UnitVisitor(this, context));
  }

  /// Reports the source range from [first] to [last].
  void reportAtTokens(Token first, Token last) =>
      reportAtOffset(first.offset, last.end - first.offset);
}

class _UnitVisitor extends SimpleAstVisitor<void> {
  _UnitVisitor(this._rule, this._context);

  final RepositoryRule _rule;
  final RuleContext _context;

  @override
  void visitCompilationUnit(CompilationUnit node) {
    final location = RepositoryLocation.of(_context);
    if (location != null && _rule.appliesTo(location)) {
      _rule.check(node, location);
    }
  }
}

/// The tokens of [unit], first to last. Comments are not tokens, and a
/// string literal is one token, so a name in either is not matched.
Iterable<Token> tokensOf(CompilationUnit unit) sync* {
  for (var token = unit.beginToken; !token.isEof; token = token.next!) {
    yield token;
  }
}

/// A name the rule refuses: an identifier, or a member of a type written
/// `Type.member`.
class ForbiddenName {
  const ForbiddenName(this.name, [this.member]);

  final String name;
  final String? member;

  /// The last token of the name when it starts at [token], or null.
  Token? matchAt(Token token) {
    if (!token.isIdentifier || token.lexeme != name) return null;
    final member = this.member;
    if (member == null) return token;
    final period = token.next;
    final memberToken = period?.next;
    if (period?.type != TokenType.PERIOD ||
        memberToken == null ||
        memberToken.lexeme != member) {
      return null;
    }

    return memberToken;
  }
}

/// Reports each use of [names] in [unit] through [rule].
void reportForbiddenNames(
  RepositoryRule rule,
  CompilationUnit unit,
  List<ForbiddenName> names,
) {
  for (final token in tokensOf(unit)) {
    for (final name in names) {
      final last = name.matchAt(token);
      if (last != null) {
        rule.reportAtTokens(token, last);
        break;
      }
    }
  }
}

/// The URI of each import, and each export too when [exports] is set, in
/// [unit] that satisfies [test].
Iterable<UriBasedDirective> directivesMatching(
  CompilationUnit unit,
  bool Function(String uri) test, {
  bool exports = false,
}) => unit.directives.whereType<UriBasedDirective>().where(
  (directive) =>
      (directive is ImportDirective ||
          (exports && directive is ExportDirective)) &&
      test(directive.uri.stringValue ?? ''),
);
