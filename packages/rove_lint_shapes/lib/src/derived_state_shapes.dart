import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/source/line_info.dart';

/// A code shape that keeps a copy of state current by events
/// (§spec:derived-state-ratchet).
///
/// The count matches shapes in syntax alone, without resolving types, so it
/// misses a copy written another way and names a component by its
/// identifier. Review checks what the count cannot.
enum DerivedStateShape {
  /// A field assigned inside a stream subscription's callback.
  subscriptionFieldAssignment('subscription_field_assignment'),

  /// A call that clears or resets another component's state.
  foreignReset('foreign_reset'),

  /// A build method that reads a provided value without subscribing to it.
  unsubscribedBuildRead('unsubscribed_build_read'),

  /// A rebuild filter that ignores the states it is given.
  ignoringRebuildFilter('ignoring_rebuild_filter'),

  /// A request a component handles by returning its own state to rest.
  selfResetRequest('self_reset_request'),

  /// A state field that holds an operation's outcome or message.
  outcomeField('outcome_field'),

  /// A write of an event task or a toast by a path other than the event
  /// journal.
  sideChannelEventWrite('side_channel_event_write');

  const DerivedStateShape(this.metric);

  /// The shape's name in `.count-baseline`, after the `derived_state.`
  /// prefix.
  final String metric;

  /// The shape's full metric name in `.count-baseline`.
  String get baselineKey => 'derived_state.$metric';
}

/// One matched site.
class DerivedStateSite {
  const DerivedStateSite(
    this.shape,
    this.path,
    this.line, {
    required this.offset,
    required this.length,
  });

  final DerivedStateShape shape;
  final String path;

  /// The one-based line of the site's first token.
  final int line;

  /// The site's source range, from its first token, for a diagnostic.
  final int offset;
  final int length;

  @override
  String toString() => '$path:$line ${shape.metric}';
}

/// The packages whose code holds state for the operator: the application,
/// the infrastructure behind it, and the presentation and UI that show it.
const derivedStateScannedPackages = [
  'rove_application',
  'rove_infrastructure',
  'rove_presentation',
  'rove_ui',
];

/// Generated sources, which no one edits by hand.
final _generated = RegExp(r'\.(g|freezed|module|config|pb\w*)\.dart$');

/// Whether the count covers the file at [pathInPackage] of [package]: a
/// hand-written Dart source under `lib/` of a scanned package.
bool isDerivedStateScanned(String package, String pathInPackage) =>
    derivedStateScannedPackages.contains(package) &&
    pathInPackage.startsWith('lib/') &&
    pathInPackage.endsWith('.dart') &&
    !_generated.hasMatch(pathInPackage);

/// A comment that marks a site as a fact its component owns. The mark sits
/// on the site's line or the line above it, and states the fact.
final _ownsMark = RegExp(r'//\s*owns:\s*\S');

/// A component that holds state of its own: its reset is another
/// component's state when called from outside.
final _componentName = RegExp(
  r'(cubit|bloc|repository|service|manager|reporter|tracker|store)$',
  caseSensitive: false,
);

/// A request word as a whole camel-case word: `ProgramExecutionReset`,
/// `FileManagementClearSelection`, not `Clearance` or `Cleared`.
final _requestWord = RegExp(r'(^|[a-z])(Reset|Clear|Acknowledge)(?=[A-Z]|$)');

/// A method name that asks a component to return to rest.
final _requestMethod = RegExp(r'^(reset|clear|acknowledge)(?=[A-Z]|$)');

/// A field named for an outcome or a message, or for the last attempt.
final _outcomeFieldName = RegExp(
  r'((^|[a-z])(error|message|result|outcome|failure)$)|(^(last|previous)[A-Z])',
  caseSensitive: false,
);

final _notificationTarget = RegExp('notification', caseSensitive: false);

/// The shapes in one Dart source file, with [path] recorded on each site.
List<DerivedStateSite> findDerivedStateShapes(
  String source, {
  required String path,
}) {
  final result = parseString(content: source, throwIfDiagnostics: false);
  final visitor = _ShapeVisitor(path, source.split('\n'), result.lineInfo);
  result.unit.accept(visitor);

  return visitor.sites;
}

class _ShapeVisitor extends RecursiveAstVisitor<void> {
  _ShapeVisitor(this._path, this._lines, this._lineInfo);

  final String _path;
  final List<String> _lines;
  final LineInfo _lineInfo;
  final sites = <DerivedStateSite>[];

  void _record(DerivedStateShape shape, AstNode node) {
    // A declaration starts at its doc comment; the site is its first token.
    final offset = node is AnnotatedNode
        ? node.firstTokenAfterCommentAndMetadata.offset
        : node.offset;
    final line = _lineInfo.getLocation(offset).lineNumber;
    final marked =
        _ownsMark.hasMatch(_lines[line - 1]) ||
        (line >= 2 && _ownsMark.hasMatch(_lines[line - 2]));
    if (!marked) {
      sites.add(
        DerivedStateSite(
          shape,
          _path,
          line,
          offset: offset,
          length: node.end - offset,
        ),
      );
    }
  }

  // ── subscription field assignment ──────────────────────────────

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    final enclosingClass = node.thisOrAncestorOfType<ClassDeclaration>();
    if (enclosingClass != null &&
        _assignsField(node.leftHandSide, _fieldNames(enclosingClass)) &&
        _inSubscriptionCallback(node, enclosingClass)) {
      _record(DerivedStateShape.subscriptionFieldAssignment, node);
    }
    super.visitAssignmentExpression(node);
  }

  bool _assignsField(Expression target, Set<String> fields) => switch (target) {
    SimpleIdentifier(:final name) => fields.contains(name),
    PropertyAccess(target: ThisExpression()) => true,
    IndexExpression(:final realTarget) => _assignsField(realTarget, fields),
    _ => false,
  };

  /// Whether [node] runs in a callback passed to `listen`, written inline or
  /// as a method of [enclosingClass] torn off into `listen`.
  bool _inSubscriptionCallback(AstNode node, ClassDeclaration enclosingClass) {
    for (AstNode? at = node.parent; at != null; at = at.parent) {
      if (at is FunctionExpression && _isListenArgument(at)) return true;
      if (at is MethodDeclaration) {
        return _tornOffIntoListen(enclosingClass).contains(at.name.lexeme);
      }
    }

    return false;
  }

  bool _isListenArgument(Expression expression) {
    var argument = expression.parent;
    if (argument is NamedArgument) argument = argument.parent;
    final invocation = argument?.parent;

    return argument is ArgumentList &&
        invocation is MethodInvocation &&
        invocation.methodName.name == 'listen';
  }

  final _tornOff = <ClassDeclaration, Set<String>>{};

  Set<String> _tornOffIntoListen(ClassDeclaration enclosingClass) =>
      _tornOff.putIfAbsent(enclosingClass, () {
        final names = <String>{};
        enclosingClass.accept(_ListenTearOffCollector(names));

        return names;
      });

  final _fields = <ClassDeclaration, Set<String>>{};

  Set<String> _fieldNames(ClassDeclaration enclosingClass) =>
      _fields.putIfAbsent(enclosingClass, () {
        final names = <String>{};
        for (final member in _members(enclosingClass)) {
          if (member is FieldDeclaration) {
            names.addAll(member.fields.variables.map((v) => v.name.lexeme));
          }
        }

        return names;
      });

  // ── invocations: foreign reset, build read, side-channel write ──

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final name = node.methodName.name;
    final target = node.realTarget;
    final targetName = target == null ? null : _componentOf(target);

    if (target != null && target is! ThisExpression && targetName != null) {
      final resetsComponent =
          _requestMethod.hasMatch(name) && _componentName.hasMatch(targetName);
      final addsResetRequest =
          name == 'add' &&
          _componentName.hasMatch(targetName) &&
          node.argumentList.arguments.any(
            (argument) => _isRequest(argument.argumentExpression),
          );
      if (resetsComponent || addsResetRequest) {
        _record(DerivedStateShape.foreignReset, node);
      }
    }

    if (_isUnsubscribedRead(node) && _inBuildOutsideCallback(node)) {
      _record(DerivedStateShape.unsubscribedBuildRead, node);
    }

    if (name == 'reportUserTask' ||
        (name == 'show' &&
            targetName != null &&
            _notificationTarget.hasMatch(targetName))) {
      _record(DerivedStateShape.sideChannelEventWrite, node);
    }

    super.visitMethodInvocation(node);
  }

  /// The name that identifies the component [target] refers to: the last
  /// identifier, or the type a provider lookup such as
  /// `context.read<RunCubit>()` names.
  String? _componentOf(Expression target) => switch (target) {
    SimpleIdentifier(:final name) => name,
    PrefixedIdentifier(:final identifier) => identifier.name,
    PropertyAccess(:final propertyName) => propertyName.name,
    MethodInvocation(:final typeArguments?) =>
      switch (typeArguments.arguments.firstOrNull) {
        NamedType(:final name) => name.lexeme,
        _ => null,
      },
    _ => null,
  };

  /// Whether [expression] constructs a reset or clear request. Unresolved,
  /// `FooReset()` parses as an invocation of `FooReset`.
  bool _isRequest(Expression expression) => switch (expression) {
    MethodInvocation(target: null, :final methodName) => _requestWord.hasMatch(
      methodName.name,
    ),
    InstanceCreationExpression(:final constructorName) => _requestWord.hasMatch(
      constructorName.type.name.lexeme,
    ),
    _ => false,
  };

  bool _isUnsubscribedRead(MethodInvocation node) {
    final name = node.methodName.name;
    // A read that takes the instance, to subscribe to it or send to it,
    // holds nothing; a read of its state in build holds a value no
    // rebuild follows.
    if (name == 'read' && node.typeArguments != null) {
      final parent = node.parent;
      return parent is PropertyAccess && parent.propertyName.name == 'state';
    }
    if (name != 'of') return false;
    final target = node.realTarget;
    if (target is! SimpleIdentifier || !target.name.endsWith('Provider')) {
      return false;
    }

    return !node.argumentList.arguments.any(
      (argument) =>
          argument is NamedArgument &&
          argument.name.lexeme == 'listen' &&
          argument.argumentExpression is BooleanLiteral &&
          (argument.argumentExpression as BooleanLiteral).value,
    );
  }

  bool _inBuildOutsideCallback(AstNode node) {
    for (AstNode? at = node.parent; at != null; at = at.parent) {
      if (at is FunctionExpression) return false;
      if (at is MethodDeclaration) return at.name.lexeme == 'build';
    }

    return false;
  }

  // ── ignoring rebuild filter ────────────────────────────────────

  @override
  void visitNamedArgument(NamedArgument node) {
    final filter = node.argumentExpression;
    final name = node.name.lexeme;
    if ((name == 'buildWhen' || name == 'listenWhen') &&
        filter is FunctionExpression) {
      final parameters = {
        for (final parameter
            in filter.parameters?.parameters ?? <FormalParameter>[])
          ?parameter.name?.lexeme,
      };
      final read = <String>{};
      filter.body.accept(_IdentifierCollector(read));
      if (parameters.intersection(read).isEmpty) {
        _record(DerivedStateShape.ignoringRebuildFilter, node);
      }
    }
    super.visitNamedArgument(node);
  }

  // ── declarations: self-reset request, outcome field ────────────

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    final name = node.namePart.typeName.lexeme;
    final supertypes = [
      ?node.extendsClause?.superclass.name.lexeme,
      ...?node.implementsClause?.interfaces.map((type) => type.name.lexeme),
    ];
    final isEvent =
        supertypes.any((type) => type.endsWith('Event')) ||
        _path.endsWith('_event.dart');
    if (isEvent && _requestWord.hasMatch(name)) {
      _record(DerivedStateShape.selfResetRequest, node);
    }

    final isHolder = name.endsWith('Cubit') || name.endsWith('Bloc');
    // A sealed state's variants carry the fields: `SettingsLoaded extends
    // SettingsState`.
    final isState =
        name.endsWith('State') ||
        supertypes.any((type) => type.endsWith('State'));
    for (final member in _members(node)) {
      if (isHolder &&
          member is MethodDeclaration &&
          !member.isStatic &&
          !member.name.lexeme.startsWith('_') &&
          _requestMethod.hasMatch(member.name.lexeme)) {
        _record(DerivedStateShape.selfResetRequest, member);
      }
      if (isState && member is FieldDeclaration && !member.isStatic) {
        for (final variable in member.fields.variables) {
          if (_outcomeFieldName.hasMatch(variable.name.lexeme)) {
            _record(DerivedStateShape.outcomeField, variable);
          }
        }
      }
    }
    super.visitClassDeclaration(node);
  }

  Iterable<ClassMember> _members(ClassDeclaration node) => switch (node.body) {
    BlockClassBody(:final members) => members,
    _ => const [],
  };
}

/// Collects the names of methods torn off into `listen`: `s.listen(_onX)`.
class _ListenTearOffCollector extends RecursiveAstVisitor<void> {
  _ListenTearOffCollector(this._names);

  final Set<String> _names;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name == 'listen') {
      for (final argument in node.argumentList.arguments) {
        final expression = argument.argumentExpression;
        if (expression is SimpleIdentifier) _names.add(expression.name);
      }
    }
    super.visitMethodInvocation(node);
  }
}

class _IdentifierCollector extends RecursiveAstVisitor<void> {
  _IdentifierCollector(this._names);

  final Set<String> _names;

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) => _names.add(node.name);
}
