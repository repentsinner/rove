import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/error/error.dart';

import '../location.dart';
import 'repository_rule.dart';

/// A domain package reads no clock and creates no timer
/// (§spec:layer-purity-enforcement).
class DomainClockRule extends RepositoryRule {
  DomainClockRule()
    : super(
        name: 'domain_clock',
        description: 'Domain code reads no clock and creates no timer.',
        code: const LintCode(
          'domain_clock',
          'Domain code must not read the clock or create a timer.',
          correctionMessage:
              'Take the time as an argument, or through a port the caller '
              'supplies.',
          severity: DiagnosticSeverity.WARNING,
        ),
      );

  /// The domain packages the spec names, not every pure Dart package.
  static const packages = ['cnc_machine_domain', 'rove_domain'];

  static const _names = [
    ForbiddenName('DateTime', 'now'),
    ForbiddenName('Stopwatch'),
    ForbiddenName('Timer'),
    ForbiddenName('Future', 'delayed'),
    ForbiddenName('Stream', 'periodic'),
  ];

  @override
  bool appliesTo(RepositoryLocation location) => location.inLibOf(packages);

  @override
  void check(CompilationUnit unit, RepositoryLocation location) =>
      reportForbiddenNames(this, unit, _names);
}

/// A widget resolves no dependency from the service locator
/// (§spec:layer-purity-enforcement).
class WidgetServiceLocatorRule extends RepositoryRule {
  WidgetServiceLocatorRule()
    : super(
        name: 'widget_service_locator',
        description: 'Widgets resolve no dependency from the service locator.',
        code: const LintCode(
          'widget_service_locator',
          'Widgets must not resolve from GetIt.',
          correctionMessage:
              'Read the dependency from context or take it as a constructor '
              'argument; only AppIntegrationLayer resolves from the locator.',
          severity: DiagnosticSeverity.WARNING,
        ),
      );

  /// The integration layer, the one place in the UI that resolves.
  static const integrationLayer = 'lib/src/app/app_integration_layer.dart';

  static const _names = [ForbiddenName('GetIt'), ForbiddenName('getIt')];

  @override
  bool appliesTo(RepositoryLocation location) =>
      location.inLibOf(const ['rove_ui']) && location.path != integrationLayer;

  @override
  void check(CompilationUnit unit, RepositoryLocation location) {
    for (final directive in directivesMatching(
      unit,
      (uri) => uri.startsWith('package:get_it/'),
      exports: true,
    )) {
      reportAtNode(directive.uri);
    }
    reportForbiddenNames(this, unit, _names);
  }
}

/// A component creates a `StreamController` only to publish what it owns
/// (§spec:layer-purity-enforcement).
///
/// `tools/lint-restricted-imports.sh` holds the same allowlist, and a test
/// compares the two.
class StreamControllerLayerRule extends RepositoryRule {
  StreamControllerLayerRule()
    : super(
        name: 'stream_controller_layer',
        description: 'A StreamController publishes a fact its component owns.',
        code: const LintCode(
          'stream_controller_layer',
          'Create a StreamController only to publish a fact your component '
              'owns.',
          correctionMessage:
              "If another component owns the value, read it from the owner's "
              'state or stream. If this component owns it, add the file to '
              'StreamControllerLayerRule.publishers and to '
              'tools/lint-restricted-imports.sh.',
          severity: DiagnosticSeverity.WARNING,
        ),
      );

  /// The packages whose every `lib/` file may create one.
  static const packages = {
    'rove_infrastructure',
    'rove_backend_grblhal',
    'rove_backend_linuxcnc',
    // Names the type in order to refuse it
    'rove_analyzer_plugin',
  };

  /// The files of the domain and application packages that may create one.
  static const publishers = {
    // Domain: each runner publishes the status of the run it owns
    'packages/rove_domain/lib/src/services/controller_paced_program_runner.dart',
    'packages/rove_domain/lib/src/services/sender_paced_program_runner.dart',
    // Domain test doubles: each publishes what its test sets
    'packages/cnc_machine_domain/lib/src/testing/fake_connection_state_provider.dart',
    'packages/cnc_machine_domain/lib/src/testing/stub_controller_backend_driver.dart',
    'packages/rove_domain/lib/src/testing/fake_link_motion_record.dart',
    // Application: announces a change of a value the owner derives on read
    'packages/rove_application/lib/src/blocs/jogging/jogging_bloc.dart',
    'packages/rove_application/lib/src/blocs/program_execution/program_execution_bloc.dart',
    'packages/rove_application/lib/src/blocs/route_management/route_management_cubit.dart',
    'packages/rove_application/lib/src/services/jog_activity.dart',
    // Application: publishes a record or a sequence the service owns
    'packages/rove_application/lib/src/services/console_message_service.dart',
    'packages/rove_application/lib/src/services/controller_fact_cache.dart',
    'packages/rove_application/lib/src/services/controller_fact_refresh.dart',
    'packages/rove_application/lib/src/services/gcode_processor.dart',
    'packages/rove_application/lib/src/services/status_report_watchdog.dart',
    // Application: routes each parsed message of the link to its stream
    'packages/rove_application/lib/src/services/machine_message_distributor.dart',
  };

  static const _names = [ForbiddenName('StreamController')];

  @override
  bool appliesTo(RepositoryLocation location) =>
      location.path.startsWith('lib/') &&
      !packages.contains(location.package) &&
      !publishers.contains('packages/${location.package}/${location.path}');

  @override
  void check(CompilationUnit unit, RepositoryLocation location) =>
      reportForbiddenNames(this, unit, _names);
}

/// Only the widget layer calls `setState` (§spec:layer-purity-enforcement).
class SetStateLayerRule extends RepositoryRule {
  SetStateLayerRule()
    : super(
        name: 'set_state_layer',
        description: 'Only rove_ui widgets call setState.',
        code: const LintCode(
          'set_state_layer',
          'Only rove_ui widgets may call setState.',
          correctionMessage:
              'Hold the state in a bloc or cubit in rove_application, or in a '
              'view model in rove_presentation, and rebuild the widget from '
              'it.',
          severity: DiagnosticSeverity.WARNING,
        ),
      );

  static const _names = [ForbiddenName('setState')];

  @override
  bool appliesTo(RepositoryLocation location) =>
      location.path.startsWith('lib/') && location.package != 'rove_ui';

  @override
  void check(CompilationUnit unit, RepositoryLocation location) =>
      reportForbiddenNames(this, unit, _names);
}
