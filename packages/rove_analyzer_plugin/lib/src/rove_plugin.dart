import 'package:analysis_server_plugin/plugin.dart';
import 'package:analysis_server_plugin/registry.dart';

import 'rules/derived_state_rule.dart';
import 'rules/layer_rules.dart';
import 'rules/seam_rules.dart';

/// The repository's code rules: the layering (§spec:layer-purity-enforcement),
/// the backend seam (§spec:backend-seam) and the derived-state ratchet
/// (§spec:derived-state-ratchet).
///
/// Each rule is a warning, so it is on wherever the plugin is enabled, and
/// each decides from a file's path which files it checks.
class RovePlugin extends Plugin {
  @override
  String get name => 'rove_analyzer_plugin';

  @override
  void register(PluginRegistry registry) {
    for (final rule in [
      DerivedStateRule(),
      DomainClockRule(),
      WidgetServiceLocatorRule(),
      StreamControllerLayerRule(),
      SetStateLayerRule(),
      SeamProtocolImportRule(),
      SeamWireStringRule(),
      SeamBackendImportRule(),
      SeamContractImportRule(),
      SeamBackendNamedRule(),
    ]) {
      registry.registerWarningRule(rule);
    }
  }
}
