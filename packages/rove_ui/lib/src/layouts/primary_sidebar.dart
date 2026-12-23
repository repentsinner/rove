import 'package:workbench_shell/workbench_shell.dart';

import '../widgets/sidebars/app_settings.dart';
import '../widgets/sidebars/explorer.dart';
import '../widgets/sidebars/run_job.dart';
import '../widgets/sidebars/session_initialization.dart';
import '../widgets/sidebars/workpiece_setup.dart';
import 'vscode_layout.dart';

/// Maps a built-in [ActivitySection] to its `workbench_shell` view-stack spec
/// (§spec:workbench-shell-ui-primitives). Each sidebar declares an ordered list
/// of [WorkbenchViewDescriptor]s; the shell renders them as a collapsible,
/// height-apportioned pane stack. Single-purpose sidebars (Explorer) merge
/// their one view into the container to keep a full-body sidebar.
WorkbenchViewContainerSpec primarySidebarSpec(ActivitySection section) {
  return switch (section) {
    .sessionInitialization => sessionInitializationSpec(),
    .workpieceSetup => workpieceSetupSpec(),
    .filesAndJobs => explorerSpec(),
    .runJob => runJobSpec(),
    .appSettings => appSettingsSpec(),
  };
}
