// test_reflective_loader finds tests by their test_ prefix.
// ignore_for_file: non_constant_identifier_names

import 'dart:io';

import 'package:rove_analyzer_plugin/src/rules/layer_rules.dart';
import 'package:test/test.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import 'repository_rule_test_base.dart';

void main() {
  /// @spec §spec:layer-purity-enforcement — the plugin refuses the clock in the domain, the locator in widgets, and streams and setState outside their layers
  defineReflectiveSuite(() {
    defineReflectiveTests(DomainClockTest);
    defineReflectiveTests(DomainClockOutsideDomainTest);
    defineReflectiveTests(WidgetServiceLocatorTest);
    defineReflectiveTests(WidgetServiceLocatorOutsideUiTest);
    defineReflectiveTests(StreamControllerLayerTest);
    defineReflectiveTests(StreamControllerInfrastructureTest);
    defineReflectiveTests(SetStateLayerTest);
    defineReflectiveTests(SetStateInUiTest);
  });

  /// @spec §spec:layer-purity-enforcement — the plugin and the script name the same stream publishers
  test('the stream allowlist matches the lint script', () {
    final script = File('../../tools/lint-restricted-imports.sh')
        .readAsStringSync();
    final list = RegExp(
      r'^STREAM_CONTROLLER_ALLOWLIST=\((.*?)^\)',
      multiLine: true,
      dotAll: true,
    ).firstMatch(script)!.group(1)!;
    final entries = RegExp(
      "^  '(.*)'\$",
      multiLine: true,
    ).allMatches(list).map((match) => match.group(1)).toSet();

    expect(entries, {
      for (final package in StreamControllerLayerRule.packages)
        'packages/$package/lib/*',
      ...StreamControllerLayerRule.publishers,
    });
  });
}

@reflectiveTest
class DomainClockTest extends RepositoryRuleTest {
  @override
  String get package => 'rove_domain';

  @override
  void setUp() {
    rule = DomainClockRule();
    super.setUp();
  }

  Future<void> test_clockAndTimers() async {
    const source = '''
import 'dart:async';

DateTime now() => DateTime.now();
Timer? timer;
final watch = Stopwatch();
Future<void> wait() => Future.delayed(Duration.zero);
''';
    await assertDiagnostics(source, [
      lint(offsetOf(source, 'DateTime.now'), 'DateTime.now'.length),
      lint(offsetOf(source, 'Timer'), 'Timer'.length),
      lint(offsetOf(source, 'Stopwatch'), 'Stopwatch'.length),
      lint(offsetOf(source, 'Future.delayed'), 'Future.delayed'.length),
    ]);
  }

  Future<void> test_periodicStream() async {
    // The rule reads names, not types: a local Stream stands in for the
    // one the test SDK leaves out.
    const source = '''
class Stream {
  static Stream periodic() => Stream();
}
final ticks = Stream.periodic();
''';
    await assertDiagnostics(source, [
      lint(offsetOf(source, 'Stream.periodic'), 'Stream.periodic'.length),
    ]);
  }

  Future<void> test_timeAsArgument() async {
    await assertNoDiagnostics('''
// A comment may name DateTime.now and Timer.
DateTime later(DateTime now) => now;
const label = 'Timer';
''');
  }

  Future<void> test_testsMayDriveTime() async {
    final path = pathOf('test/clock_test.dart');
    newFile(path, 'final now = DateTime.now();\n');
    await assertNoDiagnosticsInFile(path);
  }
}

@reflectiveTest
class DomainClockOutsideDomainTest extends RepositoryRuleTest {
  @override
  String get package => 'rove_application';

  @override
  void setUp() {
    rule = DomainClockRule();
    super.setUp();
  }

  Future<void> test_applicationMayReadTheClock() async {
    await assertNoDiagnostics('DateTime now() => DateTime.now();\n');
  }
}

@reflectiveTest
class WidgetServiceLocatorTest extends RepositoryRuleTest {
  @override
  String get package => 'rove_ui';

  @override
  void setUp() {
    rule = WidgetServiceLocatorRule();
    newPackage('get_it').addFile('lib/get_it.dart', '''
class GetIt {
  static final GetIt instance = GetIt();
  T call<T extends Object>() => throw UnimplementedError();
}
final getIt = GetIt.instance;
''');
    super.setUp();
  }

  Future<void> test_widgetResolves() async {
    const source = '''
import 'package:get_it/get_it.dart';

Object resolve() => GetIt.instance<Object>();
Object resolveAgain() => getIt<Object>();
''';
    await assertDiagnostics(source, [
      lint(
        offsetOf(source, "'package:get_it/get_it.dart'"),
        "'package:get_it/get_it.dart'".length,
      ),
      lint(offsetOf(source, 'GetIt.'), 'GetIt'.length),
      lint(offsetOf(source, 'getIt<'), 'getIt'.length),
    ]);
  }

  Future<void> test_integrationLayerResolves() async {
    final path = pathOf(WidgetServiceLocatorRule.integrationLayer);
    newFile(path, '''
import 'package:get_it/get_it.dart';

Object resolve() => GetIt.instance<Object>();
''');
    await assertNoDiagnosticsInFile(path);
  }

  Future<void> test_widgetReadsFromContext() async {
    await assertNoDiagnostics('Object read(Object context) => context;\n');
  }
}

@reflectiveTest
class WidgetServiceLocatorOutsideUiTest extends RepositoryRuleTest {
  @override
  String get package => 'rove_application';

  @override
  void setUp() {
    rule = WidgetServiceLocatorRule();
    super.setUp();
  }

  Future<void> test_applicationMayNameTheLocator() async {
    await assertNoDiagnostics(
      'class GetIt {}\nfinal GetIt locator = GetIt();\n',
    );
  }
}

/// The rules read names, not types: a local class stands in for the one
/// the test SDK leaves out.
const _streamSource = '''
class StreamController {}
final events = StreamController();
''';

@reflectiveTest
class StreamControllerLayerTest extends RepositoryRuleTest {
  @override
  String get package => 'rove_application';

  @override
  void setUp() {
    rule = StreamControllerLayerRule();
    super.setUp();
  }

  Future<void> test_unlistedFile() async {
    await assertDiagnostics(_streamSource, [
      for (final occurrence in [1, 2])
        lint(
          offsetOf(_streamSource, 'StreamController', occurrence: occurrence),
          'StreamController'.length,
        ),
    ]);
  }

  Future<void> test_listedPublisher() async {
    final path = pathOf('lib/src/services/jog_activity.dart');
    newFile(path, _streamSource);
    await assertNoDiagnosticsInFile(path);
  }

  Future<void> test_testsMayFeedStreams() async {
    final path = pathOf('test/stream_test.dart');
    newFile(path, _streamSource);
    await assertNoDiagnosticsInFile(path);
  }
}

@reflectiveTest
class StreamControllerInfrastructureTest extends RepositoryRuleTest {
  @override
  String get package => 'rove_infrastructure';

  @override
  void setUp() {
    rule = StreamControllerLayerRule();
    super.setUp();
  }

  Future<void> test_infrastructureMayPublish() async {
    await assertNoDiagnostics(_streamSource);
  }
}

@reflectiveTest
class SetStateLayerTest extends RepositoryRuleTest {
  @override
  String get package => '';

  @override
  void setUp() {
    rule = SetStateLayerRule();
    super.setUp();
  }

  Future<void> test_appCallsSetState() async {
    const source = 'void refresh(dynamic state) => state.setState(() {});\n';
    await assertDiagnostics(source, [
      lint(offsetOf(source, 'setState'), 'setState'.length),
    ]);
  }
}

@reflectiveTest
class SetStateInUiTest extends RepositoryRuleTest {
  @override
  String get package => 'rove_ui';

  @override
  void setUp() {
    rule = SetStateLayerRule();
    super.setUp();
  }

  Future<void> test_widgetCallsSetState() async {
    await assertNoDiagnostics(
      'void refresh(dynamic state) => state.setState(() {});\n',
    );
  }
}
