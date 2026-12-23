// test_reflective_loader finds tests by their test_ prefix.
// ignore_for_file: non_constant_identifier_names

import 'package:rove_analyzer_plugin/src/rules/derived_state_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import 'repository_rule_test_base.dart';

void main() {
  /// @spec §spec:derived-state-ratchet — the plugin reports a shape's unmarked sites once its count is above the baseline
  defineReflectiveSuite(() {
    defineReflectiveTests(DerivedStateRuleTest);
    defineReflectiveTests(DerivedStateOutsideScanTest);
  });
}

const _subscriptionAssignment = '''
class Holder {
  int _value = 0;
  void start(Stream<int> s) {
    s.listen((v) {
      _value = v;
    });
  }
}
''';

const _assignment = '_value = v';

const _name = 'derived_state_subscription_field_assignment';

@reflectiveTest
class DerivedStateRuleTest extends RepositoryRuleTest {
  @override
  String get package => 'rove_ui';

  @override
  void setUp() {
    rule = DerivedStateRule();
    super.setUp();
  }

  void _writeBaseline(int subscriptionFieldAssignments) => newFile(
    '$repositoryRoot/.count-baseline',
    '# budgets\n'
        'derived_state.subscription_field_assignment '
        '$subscriptionFieldAssignments\n'
        'derived_state.foreign_reset 0\n',
  );

  Future<void> test_aboveABudgetOfZero() async {
    _writeBaseline(0);
    await assertDiagnostics(_subscriptionAssignment, [
      lint(
        offsetOf(_subscriptionAssignment, _assignment),
        _assignment.length,
        name: _name,
        messageContainsAll: ['1 unmarked sites', 'allows 0'],
      ),
    ]);
  }

  Future<void> test_withinTheBudget() async {
    _writeBaseline(1);
    await assertNoDiagnostics(_subscriptionAssignment);
  }

  Future<void> test_countsSitesInOtherPackages() async {
    _writeBaseline(1);
    newFile(
      '$repositoryRoot/packages/rove_application/lib/src/other.dart',
      _subscriptionAssignment,
    );
    // Generated sources and other packages' tests are not counted.
    newFile(
      '$repositoryRoot/packages/rove_application/lib/src/other.g.dart',
      _subscriptionAssignment,
    );
    newFile(
      '$repositoryRoot/packages/rove_application/test/other_test.dart',
      _subscriptionAssignment,
    );
    await assertDiagnostics(_subscriptionAssignment, [
      lint(
        offsetOf(_subscriptionAssignment, _assignment),
        _assignment.length,
        name: _name,
        messageContainsAll: ['2 unmarked sites', 'allows 1'],
      ),
    ]);
  }

  Future<void> test_ownsMarkExempts() async {
    _writeBaseline(0);
    await assertNoDiagnostics(
      _subscriptionAssignment.replaceFirst(
        '      _value = v;',
        '      // owns: the value this holder reports\n      _value = v;',
      ),
    );
  }

  Future<void> test_ownsMarkOnTheLine() async {
    _writeBaseline(0);
    await assertNoDiagnostics(
      _subscriptionAssignment.replaceFirst(
        '_value = v;',
        '_value = v; // owns: the value this holder reports',
      ),
    );
  }

  Future<void> test_shapeWithoutABaselineEntry() async {
    // A shape the baseline does not list has a budget of zero.
    _writeBaseline(5);
    const source = '''
class RunStore {
  void reset() {}
}
class Panel {
  final RunStore runStore = RunStore();
  void close() => runStore.reset();
}
''';
    await assertDiagnostics(source, [
      lint(
        offsetOf(source, 'runStore.reset()'),
        'runStore.reset()'.length,
        name: 'derived_state_foreign_reset',
      ),
    ]);
  }

  Future<void> test_withoutABaseline() async {
    await assertDiagnostics(_subscriptionAssignment, [
      lint(
        offsetOf(_subscriptionAssignment, _assignment),
        _assignment.length,
        name: _name,
      ),
    ]);
  }
}

@reflectiveTest
class DerivedStateOutsideScanTest extends RepositoryRuleTest {
  @override
  String get package => 'rove_domain';

  @override
  void setUp() {
    rule = DerivedStateRule();
    super.setUp();
  }

  Future<void> test_unscannedPackage() async {
    await assertNoDiagnostics(_subscriptionAssignment);
  }
}
