// test_reflective_loader finds tests by their test_ prefix.
// ignore_for_file: non_constant_identifier_names

import 'package:rove_analyzer_plugin/src/rules/seam_rules.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

import 'repository_rule_test_base.dart';

void main() {
  /// @spec §spec:backend-seam — the plugin keeps protocol imports, wire strings and named backends below the seam
  defineReflectiveSuite(() {
    defineReflectiveTests(SeamProtocolImportTest);
    defineReflectiveTests(SeamProtocolImportInInfrastructureTest);
    defineReflectiveTests(SeamBackendImportInInfrastructureTest);
    defineReflectiveTests(SeamProtocolImportInBackendTest);
    defineReflectiveTests(SeamWireStringTest);
    defineReflectiveTests(SeamBackendImportTest);
    defineReflectiveTests(SeamContractImportTest);
    defineReflectiveTests(SeamContractInDomainTest);
    defineReflectiveTests(SeamBackendNamedTest);
    defineReflectiveTests(SeamBackendNamedInAppTest);
  });
}

/// Declares the packages a seam test imports, so the imports resolve.
mixin _SeamPackages on RepositoryRuleTest {
  void addSeamPackages() {
    newPackage('grblhal_protocol').addFile('lib/grblhal_protocol.dart', '');
    newPackage('rove_backend_grblhal')
        .addFile('lib/rove_backend_grblhal.dart', '');
    newPackage('cnc_machine_domain').addFile('lib/backend_seam.dart', '');
  }
}

@reflectiveTest
class SeamProtocolImportTest extends RepositoryRuleTest with _SeamPackages {
  @override
  String get package => 'rove_application';

  @override
  void setUp() {
    rule = SeamProtocolImportRule();
    addSeamPackages();
    super.setUp();
  }

  Future<void> test_protocolImportAboveTheSeam() async {
    const source = '''
// ignore: unused_import
import 'package:grblhal_protocol/grblhal_protocol.dart';
''';
    const uri = "'package:grblhal_protocol/grblhal_protocol.dart'";
    await assertDiagnostics(source, [lint(offsetOf(source, uri), uri.length)]);
  }
}

/// A seam test in rove_infrastructure, which holds both the shared code
/// and the DI module that builds the drivers.
abstract class _InfrastructureTest extends RepositoryRuleTest
    with _SeamPackages {
  @override
  String get package => 'rove_infrastructure';

  static const protocolImport = """
// ignore: unused_import
import 'package:grblhal_protocol/grblhal_protocol.dart';
""";

  static const backendImport = """
// ignore: unused_import
import 'package:rove_backend_grblhal/rove_backend_grblhal.dart';
""";

  static const diModule = 'lib/src/di/infrastructure_module.dart';

  /// Reports at the import's URI.
  Future<void> assertImportReported(String path, String source) async {
    newFile(path, source);
    final uri = source.substring(source.indexOf("'"), source.indexOf(';'));
    await assertDiagnosticsInFile(path, [
      lint(offsetOf(source, uri), uri.length),
    ]);
  }
}

@reflectiveTest
class SeamProtocolImportInInfrastructureTest extends _InfrastructureTest {
  @override
  void setUp() {
    rule = SeamProtocolImportRule();
    addSeamPackages();
    super.setUp();
  }

  Future<void> test_sharedInfrastructure() => assertImportReported(
    pathOf('lib/src/services/link.dart'),
    _InfrastructureTest.protocolImport,
  );

  Future<void> test_diModule() async {
    // lint-boundary.sh refuses a protocol import anywhere in
    // rove_infrastructure; the seam rule leaves the DI module to it.
    final path = pathOf(_InfrastructureTest.diModule);
    newFile(path, _InfrastructureTest.protocolImport);
    await assertNoDiagnosticsInFile(path);
  }
}

@reflectiveTest
class SeamBackendImportInInfrastructureTest extends _InfrastructureTest {
  @override
  void setUp() {
    rule = SeamBackendImportRule();
    addSeamPackages();
    super.setUp();
  }

  Future<void> test_sharedInfrastructure() => assertImportReported(
    pathOf('lib/src/repositories/store.dart'),
    _InfrastructureTest.backendImport,
  );

  Future<void> test_diModuleBuildsTheDrivers() async {
    final path = pathOf(_InfrastructureTest.diModule);
    newFile(path, _InfrastructureTest.backendImport);
    await assertNoDiagnosticsInFile(path);
  }
}

@reflectiveTest
class SeamProtocolImportInBackendTest extends RepositoryRuleTest
    with _SeamPackages {
  @override
  String get package => 'rove_backend_grblhal';

  @override
  void setUp() {
    rule = SeamProtocolImportRule();
    addSeamPackages();
    super.setUp();
  }

  Future<void> test_backendImportsItsProtocol() async {
    await assertNoDiagnostics('''
// ignore: unused_import
import 'package:grblhal_protocol/grblhal_protocol.dart';
''');
  }
}

@reflectiveTest
class SeamWireStringTest extends RepositoryRuleTest {
  @override
  String get package => 'rove_ui';

  @override
  void setUp() {
    rule = SeamWireStringRule();
    super.setUp();
  }

  Future<void> test_wireStrings() async {
    const source = r'''
const jog = '\$J=G91 X1';
const settings = r'$$';
const offsets = '\$#';
''';
    await assertDiagnostics(source, [
      lint(offsetOf(source, r"'\$J=G91 X1'"), r"'\$J=G91 X1'".length),
      lint(offsetOf(source, r"r'$$'"), r"r'$$'".length),
      lint(offsetOf(source, r"'\$#'"), r"'\$#'".length),
    ]);
  }

  Future<void> test_interpolation() async {
    await assertNoDiagnostics(r'''
String label(String name) => '$name ${name.length}';
const price = '\$ 5';
''');
  }
}

@reflectiveTest
class SeamBackendImportTest extends RepositoryRuleTest with _SeamPackages {
  @override
  String get package => 'rove_rendering';

  @override
  void setUp() {
    rule = SeamBackendImportRule();
    addSeamPackages();
    super.setUp();
  }

  Future<void> test_sharedInfrastructureImportsABackend() async {
    const source = '''
// ignore: unused_import
import 'package:rove_backend_grblhal/rove_backend_grblhal.dart';
''';
    const uri = "'package:rove_backend_grblhal/rove_backend_grblhal.dart'";
    await assertDiagnostics(source, [lint(offsetOf(source, uri), uri.length)]);
  }
}

@reflectiveTest
class SeamContractImportTest extends RepositoryRuleTest with _SeamPackages {
  @override
  String get package => 'rove_presentation';

  @override
  void setUp() {
    rule = SeamContractImportRule();
    addSeamPackages();
    super.setUp();
  }

  Future<void> test_importAndExportAboveTheSeam() async {
    const source = '''
// ignore: unused_import
import 'package:cnc_machine_domain/backend_seam.dart';
export 'package:cnc_machine_domain/backend_seam.dart';
''';
    const uri = "'package:cnc_machine_domain/backend_seam.dart'";
    await assertDiagnostics(source, [
      lint(offsetOf(source, uri), uri.length),
      lint(offsetOf(source, uri, occurrence: 2), uri.length),
    ]);
  }
}

@reflectiveTest
class SeamContractInDomainTest extends RepositoryRuleTest with _SeamPackages {
  @override
  String get package => 'cnc_machine_domain';

  @override
  void setUp() {
    rule = SeamContractImportRule();
    addSeamPackages();
    super.setUp();
  }

  Future<void> test_theDefiningPackageExportsIt() async {
    await assertNoDiagnostics('''
export 'package:cnc_machine_domain/backend_seam.dart';
''');
  }
}

@reflectiveTest
class SeamBackendNamedTest extends RepositoryRuleTest {
  @override
  String get package => 'rove_application';

  @override
  void setUp() {
    rule = SeamBackendNamedRule();
    super.setUp();
  }

  static const _enum = 'enum ControllerBackend { grblHal, linuxCnc }\n';

  Future<void> test_namedBackend() async {
    const source =
        '''
${_enum}const preferred = ControllerBackend.grblHal;
bool isLinuxCnc(ControllerBackend b) => b == ControllerBackend.linuxCnc;
''';
    await assertDiagnostics(source, [
      lint(
        offsetOf(source, 'ControllerBackend.grblHal'),
        'ControllerBackend.grblHal'.length,
      ),
      lint(
        offsetOf(source, 'ControllerBackend.linuxCnc'),
        'ControllerBackend.linuxCnc'.length,
      ),
    ]);
  }

  Future<void> test_testSupportNamesABackend() async {
    final path = pathOf('lib/src/testing/links.dart');
    newFile(path, '${_enum}const backend = ControllerBackend.grblHal;\n');
    await assertNoDiagnosticsInFile(path);
  }

  Future<void> test_backendFromTheConnection() async {
    await assertNoDiagnostics(
      '${_enum}ControllerBackend of(ControllerBackend b) => b;\n',
    );
  }
}

@reflectiveTest
class SeamBackendNamedInAppTest extends RepositoryRuleTest {
  @override
  String get package => '';

  @override
  void setUp() {
    rule = SeamBackendNamedRule();
    super.setUp();
  }

  Future<void> test_appNamesABackend() async {
    const source = '''
enum ControllerBackend { grblHal, linuxCnc }
const preferred = ControllerBackend.grblHal;
''';
    await assertDiagnostics(source, [
      lint(
        offsetOf(source, 'ControllerBackend.grblHal'),
        'ControllerBackend.grblHal'.length,
      ),
    ]);
  }
}
