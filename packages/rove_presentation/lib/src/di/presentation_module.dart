import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    show UserTasksRepository;
import 'package:injectable/injectable.dart';
import 'package:rove_application/rove_application.dart';

import '../dro_view/dro_view_cubit.dart';
import '../gcode_overlay_view/gcode_overlay_view_cubit.dart';
import '../history/history_view_cubit.dart';
import '../inlay_hint_settings/inlay_hint_settings_cubit.dart';
import '../machine_state_panel/machine_state_panel_cubit.dart';
import '../run_job_view/run_job_view_cubit.dart';
import '../status_bar_view/status_bar_view_cubit.dart';
import '../user_tasks/user_tasks_cubit.dart';

/// Registers the view-model cubits. Each reads application cubits the
/// application module registers.
@module
abstract class PresentationModule {
  @lazySingleton
  DROViewCubit droViewCubit(
    MachineCoordinatesCubit machineCoordinatesCubit,
    MachinePerformanceCubit machinePerformanceCubit,
    SystemLifecycleCubit systemLifecycleCubit,
    FixtureTableCubit fixtureTableCubit,
    ReportFreshness reportFreshness,
  ) => DROViewCubit(
    coordinatesCubit: machineCoordinatesCubit,
    performanceCubit: machinePerformanceCubit,
    lifecycleCubit: systemLifecycleCubit,
    fixtureTableCubit: fixtureTableCubit,
    freshness: reportFreshness,
  );

  @lazySingleton
  StatusBarViewCubit statusBarViewCubit(
    SystemLifecycleCubit systemLifecycleCubit,
    PerformanceMonitoringBloc performanceMonitoringBloc,
    MachinePerformanceCubit machinePerformanceCubit,
    MachineSystemInfoCubit machineSystemInfoCubit,
  ) => StatusBarViewCubit(
    systemLifecycleCubit: systemLifecycleCubit,
    performanceMonitoringBloc: performanceMonitoringBloc,
    machinePerformanceCubit: machinePerformanceCubit,
    machineSystemInfoCubit: machineSystemInfoCubit,
  );

  @lazySingleton
  InlayHintSettingsCubit inlayHintSettingsCubit() => InlayHintSettingsCubit();

  @lazySingleton
  GCodeOverlayViewCubit gCodeOverlayViewCubit(
    FileManagementBloc fileManagementBloc,
    ProgramExecutionBloc programExecutionBloc,
    InlayHintSettingsCubit inlayHintSettingsCubit,
  ) => GCodeOverlayViewCubit(
    fileManagementBloc: fileManagementBloc,
    programExecutionBloc: programExecutionBloc,
    inlayHintSettingsCubit: inlayHintSettingsCubit,
  );

  @lazySingleton
  RunJobPanelCubit runJobPanelCubit(
    FileManagementBloc fileManagementBloc,
    ProgramExecutionBloc programExecutionBloc,
    SystemLifecycleCubit systemLifecycleCubit,
    MachineConfigurationCubit machineConfigurationCubit,
    SceneManager sceneManager,
  ) => RunJobPanelCubit(
    fileManagementBloc: fileManagementBloc,
    programExecutionBloc: programExecutionBloc,
    systemLifecycleCubit: systemLifecycleCubit,
    machineConfigurationCubit: machineConfigurationCubit,
    sceneManager: sceneManager,
  );

  /// The History panel's view model (§spec:event-journal).
  @lazySingleton
  HistoryViewCubit historyViewCubit(EventJournal eventJournal) =>
      HistoryViewCubit(eventJournal);

  @lazySingleton
  UserTasksCubit userTasksCubit(
    UserTasksRepository userTasksRepository,
    EventJournal eventJournal,
  ) => UserTasksCubit(userTasksRepository, eventJournal);

  @lazySingleton
  MachineStatePanelCubit machineStatePanelCubit(
    SystemLifecycleCubit systemLifecycleCubit,
    MachineCoordinatesCubit machineCoordinatesCubit,
    MachinePerformanceCubit machinePerformanceCubit,
    MachineSafetyCubit machineSafetyCubit,
    SettingsManagementCubit settingsManagementCubit,
    MachineConfigurationCubit machineConfigurationCubit,
    MachineSystemInfoCubit machineSystemInfoCubit,
    PinsSignalsCubit pinsSignalsCubit,
    ReportFreshness reportFreshness,
  ) => MachineStatePanelCubit(
    lifecycleCubit: systemLifecycleCubit,
    coordinatesCubit: machineCoordinatesCubit,
    performanceCubit: machinePerformanceCubit,
    safetyCubit: machineSafetyCubit,
    settingsCubit: settingsManagementCubit,
    configurationCubit: machineConfigurationCubit,
    systemInfoCubit: machineSystemInfoCubit,
    pinsSignalsCubit: pinsSignalsCubit,
    freshness: reportFreshness,
  );
}
