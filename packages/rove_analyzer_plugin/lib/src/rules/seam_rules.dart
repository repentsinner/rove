import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/error/error.dart';

import '../location.dart';
import 'repository_rule.dart';

/// The places the backend seam (§spec:backend-seam) keeps
/// controller-specific knowledge out of.
abstract final class Seam {
  /// The backend-neutral packages above the seam.
  static const neutralPackages = [
    'cnc_machine_domain',
    'rove_domain',
    'rove_application',
    'rove_presentation',
    'rove_ui',
  ];

  /// The domain package that defines the backend-facing contracts.
  static const contractPackage = 'cnc_machine_domain';

  /// Whether [location] is backend-neutral library code: a neutral
  /// package's `lib/`, or the app's.
  static bool isNeutral(RepositoryLocation location) =>
      location.inLibOf([...neutralPackages, RepositoryLocation.app]);

  /// Whether [location] is infrastructure every backend shares: all of
  /// `rove_infrastructure` but its DI module and test support, and the
  /// rendering package.
  static bool isSharedInfrastructure(RepositoryLocation location) =>
      location.isUnder('rove_infrastructure', 'lib/src/services') ||
      location.isUnder('rove_infrastructure', 'lib/src/repositories') ||
      location.isUnder('rove_infrastructure', 'lib/src/backends') ||
      location.inLibOf(const ['rove_rendering']);

  /// Whether [location] is test support a package ships, which builds
  /// links and drivers for a named backend.
  static bool isTestSupport(RepositoryLocation location) =>
      location.path.startsWith('lib/src/testing/');
}

/// A protocol package is imported only below the seam.
class SeamProtocolImportRule extends RepositoryRule {
  SeamProtocolImportRule()
    : super(
        name: 'seam_protocol_import',
        description: 'Protocol packages are imported only below the seam.',
        code: const LintCode(
          'seam_protocol_import',
          'Protocol package import above the backend seam.',
          correctionMessage:
              'Use a backend-neutral domain type instead '
              '(§spec:residual-grblhal-leakage).',
          severity: DiagnosticSeverity.WARNING,
        ),
      );

  static const _protocols = ['grblhal_protocol', 'linuxcnc_protocol'];

  @override
  bool appliesTo(RepositoryLocation location) =>
      Seam.isNeutral(location) || Seam.isSharedInfrastructure(location);

  @override
  void check(CompilationUnit unit, RepositoryLocation location) {
    for (final directive in directivesMatching(
      unit,
      (uri) => _protocols.any((name) => uri.startsWith('package:$name/')),
    )) {
      reportAtNode(directive.uri);
    }
  }
}

/// No grbl `$`-command wire string is built above the seam.
class SeamWireStringRule extends RepositoryRule {
  SeamWireStringRule()
    : super(
        name: 'seam_wire_string',
        description: r'No grbl $-command wire string above the seam.',
        code: const LintCode(
          'seam_wire_string',
          r'grbl $-literal wire string above the backend seam.',
          correctionMessage:
              'Add a typed domain command translated per backend '
              '(§spec:linuxcnc-jog-control).',
          severity: DiagnosticSeverity.WARNING,
        ),
      );

  /// A string that opens with a literal `$` and wire syntax: `r'$#'`,
  /// `'\$J='`, `'\$110'`. Interpolation (`'$name'`, `'${expr}'`) has no
  /// escape, so it does not match.
  static final _wireString = RegExp(r"^(r'\$|'\\\$)[A-Za-z0-9#$={]");

  @override
  bool appliesTo(RepositoryLocation location) => Seam.isNeutral(location);

  @override
  void check(CompilationUnit unit, RepositoryLocation location) {
    for (final token in tokensOf(unit)) {
      if (token.type == TokenType.STRING &&
          _wireString.hasMatch(token.lexeme)) {
        reportAtToken(token);
      }
    }
  }
}

/// Shared infrastructure imports no backend package.
class SeamBackendImportRule extends RepositoryRule {
  SeamBackendImportRule()
    : super(
        name: 'seam_backend_import',
        description: 'Shared infrastructure imports no backend package.',
        code: const LintCode(
          'seam_backend_import',
          'Shared infrastructure imports a backend package.',
          correctionMessage:
              "Ask the backend through the open link's session "
              '(§spec:backend-seam).',
          severity: DiagnosticSeverity.WARNING,
        ),
      );

  static const _backends = ['rove_backend_grblhal', 'rove_backend_linuxcnc'];

  @override
  bool appliesTo(RepositoryLocation location) =>
      Seam.isSharedInfrastructure(location);

  @override
  void check(CompilationUnit unit, RepositoryLocation location) {
    for (final directive in directivesMatching(
      unit,
      (uri) => _backends.any((name) => uri.startsWith('package:$name/')),
    )) {
      reportAtNode(directive.uri);
    }
  }
}

/// The backend-facing contracts stay below the seam.
class SeamContractImportRule extends RepositoryRule {
  SeamContractImportRule()
    : super(
        name: 'seam_contract_import',
        description: 'The backend-facing contracts stay below the seam.',
        code: const LintCode(
          'seam_contract_import',
          'Backend-facing contract imported above the backend seam.',
          correctionMessage:
              'Send a domain command through CommunicationRepository instead.',
          severity: DiagnosticSeverity.WARNING,
        ),
      );

  static const _contracts = 'package:cnc_machine_domain/backend_seam.dart';

  @override
  bool appliesTo(RepositoryLocation location) =>
      Seam.isNeutral(location) && location.package != Seam.contractPackage;

  @override
  void check(CompilationUnit unit, RepositoryLocation location) {
    for (final directive in directivesMatching(
      unit,
      (uri) => uri == _contracts,
      exports: true,
    )) {
      reportAtNode(directive.uri);
    }
  }
}

/// Code above the seam and shared infrastructure name no backend.
class SeamBackendNamedRule extends RepositoryRule {
  SeamBackendNamedRule()
    : super(
        name: 'seam_backend_named',
        description: 'A backend is named only in the backends and DI module.',
        code: const LintCode(
          'seam_backend_named',
          'A backend is named outside the backend packages and the DI module.',
          correctionMessage:
              "Read the backend from the connection and ask the open link's "
              'session (§spec:backend-seam).',
          severity: DiagnosticSeverity.WARNING,
        ),
      );

  static const _names = [
    ForbiddenName('ControllerBackend', 'grblHal'),
    ForbiddenName('ControllerBackend', 'linuxCnc'),
  ];

  @override
  bool appliesTo(RepositoryLocation location) =>
      (Seam.isNeutral(location) || Seam.isSharedInfrastructure(location)) &&
      !Seam.isTestSupport(location);

  @override
  void check(CompilationUnit unit, RepositoryLocation location) =>
      reportForbiddenNames(this, unit, _names);
}
