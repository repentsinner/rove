// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint
// coverage:ignore-file

// ignore_for_file: no_leading_underscores_for_library_prefixes

import 'dart:async' as _i687;

import 'package:injectable/injectable.dart' as _i526;
import 'package:rove_application/src/blocs/alarm_error_metadata/alarm_error_metadata_cubit.dart'
    as _i1035;
import 'package:rove_application/src/blocs/app_preferences_cubit.dart' as _i623;
import 'package:rove_application/src/blocs/connection/connection_bloc.dart'
    as _i1061;
import 'package:rove_application/src/blocs/event_journal/event_journal.dart'
    as _i292;
import 'package:rove_application/src/blocs/file_management/file_management_bloc.dart'
    as _i376;
import 'package:rove_application/src/blocs/fixture_table_cubit.dart' as _i1057;
import 'package:rove_application/src/blocs/guidance/guidance_cubit.dart'
    as _i438;
import 'package:rove_application/src/blocs/homing/homing_bloc.dart' as _i910;
import 'package:rove_application/src/blocs/jogging/jogging_bloc.dart' as _i139;
import 'package:rove_application/src/blocs/machine_configuration_cubit.dart'
    as _i261;
import 'package:rove_application/src/blocs/machine_coordinates_cubit.dart'
    as _i527;
import 'package:rove_application/src/blocs/machine_performance_cubit.dart'
    as _i53;
import 'package:rove_application/src/blocs/machine_power/machine_power_cubit.dart'
    as _i440;
import 'package:rove_application/src/blocs/machine_safety_cubit.dart' as _i587;
import 'package:rove_application/src/blocs/machine_state_cubit.dart' as _i467;
import 'package:rove_application/src/blocs/machine_system_info_cubit.dart'
    as _i50;
import 'package:rove_application/src/blocs/performance_monitoring/performance_monitoring_bloc.dart'
    as _i590;
import 'package:rove_application/src/blocs/pinned_status_items_cubit.dart'
    as _i18;
import 'package:rove_application/src/blocs/pins_signals_cubit.dart' as _i477;
import 'package:rove_application/src/blocs/pre_run_validation/pre_run_validation_cubit.dart'
    as _i468;
import 'package:rove_application/src/blocs/profile_management/profile_management_bloc.dart'
    as _i842;
import 'package:rove_application/src/blocs/program_execution/program_execution_bloc.dart'
    as _i454;
import 'package:rove_application/src/blocs/route_management/route_management_cubit.dart'
    as _i969;
import 'package:rove_application/src/blocs/settings_management/settings_management_cubit.dart'
    as _i375;
import 'package:rove_application/src/blocs/system_lifecycle/system_lifecycle_cubit.dart'
    as _i937;
import 'package:rove_application/src/blocs/z_reference_chain_cubit.dart'
    as _i891;
import 'package:rove_application/src/di/bloc_module.dart' as _i64;
import 'package:rove_application/src/di/domain_module.dart' as _i802;
import 'package:rove_application/src/services/camera_director_service.dart'
    as _i252;
import 'package:rove_application/src/services/communication_service.dart'
    as _i559;
import 'package:rove_application/src/services/console_message_service.dart'
    as _i863;
import 'package:rove_application/src/services/controller_fact_cache.dart'
    as _i619;
import 'package:rove_application/src/services/file_service.dart' as _i645;
import 'package:rove_application/src/services/gcode_processor.dart' as _i204;
import 'package:rove_application/src/services/jog_activity.dart' as _i589;
import 'package:rove_application/src/services/machine_initialization_service.dart'
    as _i550;
import 'package:rove_application/src/services/machine_message_distributor.dart'
    as _i1065;
import 'package:rove_application/src/services/machine_setup_task_reporter.dart'
    as _i1005;
import 'package:rove_application/src/services/machine_status_service.dart'
    as _i135;
import 'package:rove_application/src/services/pre_run_validation_gate.dart'
    as _i108;
import 'package:rove_application/src/services/profile_document_saver.dart'
    as _i250;
import 'package:rove_application/src/services/report_freshness.dart' as _i6;
import 'package:rove_application/src/services/scene_manager.dart' as _i13;
import 'package:rove_application/src/services/status_report_watchdog.dart'
    as _i656;
import 'package:rove_application/src/use_cases/clearance_route_execution_use_case.dart'
    as _i635;
import 'package:rove_application/src/use_cases/configuration_management_use_case.dart'
    as _i99;
import 'package:rove_application/src/use_cases/continuous_jog_use_case.dart'
    as _i1041;
import 'package:rove_application/src/use_cases/cutting_test_use_case.dart'
    as _i98;
import 'package:rove_application/src/use_cases/discrete_jog_use_case.dart'
    as _i226;
import 'package:rove_application/src/use_cases/file_management_use_case.dart'
    as _i655;
import 'package:rove_application/src/use_cases/hold_jog_use_case.dart' as _i579;
import 'package:rove_application/src/use_cases/homing_use_case.dart' as _i824;
import 'package:rove_application/src/use_cases/manage_alarm_error_metadata_use_case.dart'
    as _i138;
import 'package:rove_application/src/use_cases/manage_settings_use_case.dart'
    as _i484;
import 'package:rove_application/src/use_cases/probe_approach_use_case.dart'
    as _i228;
import 'package:rove_application/src/use_cases/profile_management_use_case.dart'
    as _i173;
import 'package:rove_application/src/use_cases/program_execution_use_case.dart'
    as _i476;
import 'package:rove_application/src/use_cases/rapid_test_use_case.dart' as _i4;
import 'package:rove_domain/rove_domain.dart' as _i201;

class RoveApplicationPackageModule extends _i526.MicroPackageModule {
  // initializes the registration of main-scope dependencies inside of GetIt
  @override
  _i687.FutureOr<void> init(_i526.GetItHelper gh) {
    final blocModule = _$BlocModule();
    final domainModule = _$DomainModule();
    gh.lazySingleton<_i292.EventJournal>(() => blocModule.eventJournal());
    gh.lazySingleton<_i108.PreRunValidationGate>(
      () => blocModule.preRunValidationGate(),
    );
    gh.lazySingleton<_i201.CoordinateConversionService>(
      () => domainModule.coordinateConversionService(),
    );
    gh.lazySingleton<_i201.SafetyValidator>(
      () => domainModule.safetyValidator(),
    );
    gh.lazySingleton<_i201.EnvelopeViolationChecker>(
      () => domainModule.envelopeViolationChecker(),
    );
    gh.lazySingleton<_i201.DefaultRouteBuilder>(
      () => domainModule.defaultRouteBuilder(),
    );
    gh.lazySingleton<_i252.CameraDirectorService>(
      () => domainModule.cameraDirectorService(),
    );
    gh.lazySingleton<_i201.PinnedHalNamesProvider>(
      () => domainModule.pinnedHalNamesProvider(),
    );
    gh.lazySingleton<_i201.BufferManagementService>(
      () => domainModule.bufferManagementService(),
    );
    gh.lazySingleton<_i201.CommandTimingService>(
      () => domainModule.commandTimingService(),
    );
    gh.lazySingleton<_i204.GCodeProcessor>(() => domainModule.gCodeProcessor());
    gh.lazySingleton<_i1061.ConnectionBloc>(
      () => blocModule.connectionBloc(
        gh<_i201.TransportService>(),
        gh<_i201.LinkSessions>(),
        gh<_i292.EventJournal>(),
      ),
    );
    gh.lazySingleton<_i645.FileService>(
      () => domainModule.fileService(gh<_i201.FileRepository>()),
    );
    gh.lazySingleton<_i589.JogActivity>(
      () => blocModule.jogActivity(gh<_i201.LinkMotionRecord>()),
    );
    gh.lazySingleton<_i623.AppPreferencesCubit>(
      () => _i623.AppPreferencesCubit(gh<_i201.AppPreferencesRepository>()),
    );
    gh.lazySingleton<_i655.FileManagementUseCase>(
      () => domainModule.fileManagementUseCase(
        gh<_i201.FileRepository>(),
        gh<_i201.GCodeProcessorRepository>(),
      ),
    );
    gh.lazySingleton<_i135.MachineStatusService>(
      () => domainModule.machineStatusService(
        gh<_i201.CommunicationRepository>(),
        gh<_i201.ProtocolService>(),
        gh<_i201.PinnedHalNamesProvider>(),
      ),
    );
    gh.lazySingleton<_i138.ManageAlarmErrorMetadataUseCase>(
      () => domainModule.manageAlarmErrorMetadataUseCase(
        gh<_i201.AlarmErrorMetadataRepository>(),
      ),
    );
    gh.lazySingleton<_i201.GCodeProcessingService>(
      () => domainModule.gCodeProcessingService(gh<_i204.GCodeProcessor>()),
    );
    gh.lazySingleton<_i824.HomingUseCase>(
      () => domainModule.homingUseCase(gh<_i201.CommunicationRepository>()),
    );
    gh.lazySingleton<_i4.RapidTestUseCase>(
      () => domainModule.rapidTestUseCase(gh<_i201.CommunicationRepository>()),
    );
    gh.lazySingleton<_i98.CuttingTestUseCase>(
      () =>
          domainModule.cuttingTestUseCase(gh<_i201.CommunicationRepository>()),
    );
    gh.lazySingleton<_i228.ProbeApproachUseCase>(
      () => domainModule.probeApproachUseCase(
        gh<_i201.CommunicationRepository>(),
      ),
    );
    gh.lazySingleton<_i635.ClearanceRouteExecutionUseCase>(
      () => domainModule.clearanceRouteExecutionUseCase(
        gh<_i201.CommunicationRepository>(),
      ),
    );
    gh.lazySingleton<_i1041.ContinuousJogUseCase>(
      () => domainModule.continuousJogUseCase(
        gh<_i201.MovementRepository>(),
        gh<_i201.BufferManagementService>(),
        gh<_i201.CommandTimingService>(),
      ),
    );
    gh.lazySingleton<_i550.MachineInitializationService>(
      () => blocModule.machineInitializationService(
        gh<_i1061.ConnectionBloc>(),
        gh<List<_i201.ControllerInitializer>>(),
        gh<_i135.MachineStatusService>(),
      ),
    );
    gh.lazySingleton<_i201.StatusPoller>(
      () => domainModule.statusPoller(gh<_i135.MachineStatusService>()),
    );
    gh.lazySingleton<_i226.DiscreteJogUseCase>(
      () => domainModule.discreteJogUseCase(gh<_i201.MovementRepository>()),
    );
    gh.lazySingleton<_i579.HoldJogUseCase>(
      () => domainModule.holdJogUseCase(gh<_i201.MovementRepository>()),
    );
    gh.lazySingleton<_i18.PinnedStatusItemsCubit>(
      () => _i18.PinnedStatusItemsCubit(
        preferencesCubit: gh<_i623.AppPreferencesCubit>(),
        halNamesProvider: gh<_i201.PinnedHalNamesProvider>(),
        profileRepository: gh<_i201.ProfileRepository>(),
      ),
    );
    gh.lazySingleton<_i201.ConnectionStateProvider>(
      () => blocModule.connectionStateProvider(gh<_i1061.ConnectionBloc>()),
    );
    gh.lazySingleton<_i484.ManageSettingsUseCase>(
      () => domainModule.manageSettingsUseCase(gh<_i201.SettingsRepository>()),
    );
    gh.lazySingleton<_i559.CommunicationService>(
      () => blocModule.communicationService(
        gh<_i201.CommunicationRepository>(),
        gh<_i201.BackendMessageParser>(),
      ),
    );
    gh.lazySingleton<_i1035.AlarmErrorMetadataCubit>(
      () => blocModule.alarmErrorMetadataCubit(
        gh<_i138.ManageAlarmErrorMetadataUseCase>(),
        gh<_i201.ConnectionStateProvider>(),
        gh<_i292.EventJournal>(),
      ),
    );
    gh.lazySingleton<_i173.ProfileManagementUseCase>(
      () =>
          domainModule.profileManagementUseCase(gh<_i201.ProfileRepository>()),
    );
    gh.lazySingleton<_i477.PinsSignalsCubit>(
      () => blocModule.pinsSignalsCubit(
        gh<_i201.HalIntrospectionService>(),
        gh<_i201.ConnectionStateProvider>(),
        gh<_i292.EventJournal>(),
      ),
    );
    gh.lazySingleton<_i656.StatusReportWatchdog>(
      () =>
          blocModule.statusReportWatchdog(gh<_i201.ConnectionStateProvider>()),
      dispose: _i656.disposeStatusReportWatchdog,
    );
    gh.lazySingleton<_i590.PerformanceMonitoringBloc>(
      () => blocModule.performanceMonitoringBloc(
        gh<_i201.ConnectionStateProvider>(),
      ),
    );
    gh.lazySingleton<_i375.SettingsManagementCubit>(
      () => blocModule.settingsManagementCubit(
        gh<_i484.ManageSettingsUseCase>(),
        gh<_i201.ConnectionStateProvider>(),
        gh<_i292.EventJournal>(),
      ),
    );
    gh.lazySingleton<_i1065.MachineMessageDistributor>(
      () => blocModule.machineMessageDistributor(
        gh<_i201.BackendMessageParser>(),
        gh<_i201.CommunicationRepository>(),
        gh<_i590.PerformanceMonitoringBloc>(),
      ),
    );
    gh.lazySingleton<_i6.ReportFreshness>(
      () => blocModule.reportFreshness(gh<_i656.StatusReportWatchdog>()),
    );
    gh.lazySingleton<_i467.MachineStateCubit>(
      () => blocModule.machineStateCubit(
        gh<_i1065.MachineMessageDistributor>(),
        gh<_i201.ConnectionStateProvider>(),
        gh<_i656.StatusReportWatchdog>(),
      ),
    );
    gh.lazySingleton<_i527.MachineCoordinatesCubit>(
      () => blocModule.machineCoordinatesCubit(
        gh<_i1065.MachineMessageDistributor>(),
        gh<_i201.ConnectionStateProvider>(),
      ),
    );
    gh.lazySingleton<_i53.MachinePerformanceCubit>(
      () => blocModule.machinePerformanceCubit(
        gh<_i1065.MachineMessageDistributor>(),
        gh<_i201.ConnectionStateProvider>(),
      ),
    );
    gh.lazySingleton<_i261.MachineConfigurationCubit>(
      () => blocModule.machineConfigurationCubit(
        gh<_i1065.MachineMessageDistributor>(),
        gh<_i201.ConnectionStateProvider>(),
      ),
    );
    gh.lazySingleton<_i50.MachineSystemInfoCubit>(
      () => blocModule.machineSystemInfoCubit(
        gh<_i1065.MachineMessageDistributor>(),
        gh<_i201.BuildInfoCacheRepository>(),
        gh<_i201.ConnectionStateProvider>(),
      ),
    );
    gh.lazySingleton<_i587.MachineSafetyCubit>(
      () => blocModule.machineSafetyCubit(
        gh<_i1065.MachineMessageDistributor>(),
        gh<_i261.MachineConfigurationCubit>(),
        gh<_i201.ConnectionStateProvider>(),
      ),
    );
    gh.lazySingleton<_i201.MessageDistributor>(
      () =>
          blocModule.messageDistributor(gh<_i1065.MachineMessageDistributor>()),
    );
    gh.lazySingleton<_i937.SystemLifecycleCubit>(
      () => blocModule.systemLifecycleCubit(
        gh<_i1061.ConnectionBloc>(),
        gh<_i467.MachineStateCubit>(),
        gh<_i550.MachineInitializationService>(),
        gh<_i201.UserTasksRepository>(),
        gh<_i201.CommunicationRepository>(),
        gh<_i261.MachineConfigurationCubit>(),
        gh<_i201.ProfileRepository>(),
        gh<_i1065.MachineMessageDistributor>(),
      ),
    );
    gh.lazySingleton<_i1057.FixtureTableCubit>(
      () => blocModule.fixtureTableCubit(
        gh<_i1065.MachineMessageDistributor>(),
        gh<_i201.CommunicationRepository>(),
        gh<_i201.ProfileRepository>(),
        gh<_i201.ConnectionStateProvider>(),
      ),
    );
    gh.lazySingleton<_i891.ZReferenceChainCubit>(
      () => blocModule.zReferenceChainCubit(
        gh<_i527.MachineCoordinatesCubit>(),
        gh<_i261.MachineConfigurationCubit>(),
        gh<_i937.SystemLifecycleCubit>(),
      ),
    );
    gh.lazySingleton<_i910.HomingBloc>(
      () => blocModule.homingBloc(
        gh<_i824.HomingUseCase>(),
        gh<_i937.SystemLifecycleCubit>(),
        gh<_i1065.MachineMessageDistributor>(),
        gh<_i201.UserTasksRepository>(),
        gh<_i292.EventJournal>(),
      ),
    );
    gh.lazySingleton<_i619.ControllerFactCache>(
      () => blocModule.controllerFactCache(
        gh<_i1065.MachineMessageDistributor>(),
        gh<_i937.SystemLifecycleCubit>(),
        gh<_i201.ConnectionStateProvider>(),
        gh<_i201.CommunicationRepository>(),
      ),
      dispose: _i619.disposeControllerFactCache,
    );
    gh.factory<_i99.ConfigurationManagementUseCase>(
      () => blocModule.configurationManagementUseCase(
        gh<_i201.CommunicationRepository>(),
        gh<_i937.SystemLifecycleCubit>(),
      ),
    );
    gh.lazySingleton<_i440.MachinePowerCubit>(
      () => blocModule.machinePowerCubit(
        gh<_i937.SystemLifecycleCubit>(),
        gh<_i201.CommunicationRepository>(),
      ),
    );
    gh.lazySingleton<_i476.ProgramExecutionUseCase>(
      () => domainModule.programExecutionUseCase(
        gh<_i201.CommunicationRepository>(),
        gh<_i201.FileRepository>(),
        gh<_i201.CommandStreamingServiceFactory>(),
        gh<_i201.ProgramUploadClient>(),
        gh<_i201.MessageDistributor>(),
        gh<_i201.ConnectionStateProvider>(),
        gh<_i201.LinkMotionRecord>(),
        gh<_i656.StatusReportWatchdog>(),
      ),
      dispose: _i476.disposeProgramExecutionUseCase,
    );
    gh.lazySingleton<_i842.ProfileManagementBloc>(
      () => blocModule.profileManagementBloc(
        gh<_i173.ProfileManagementUseCase>(),
        gh<_i292.EventJournal>(),
        gh<_i937.SystemLifecycleCubit>(),
        gh<_i250.ProfileDocumentSaver>(),
      ),
    );
    gh.lazySingleton<_i454.ProgramExecutionBloc>(
      () => blocModule.programExecutionBloc(
        gh<_i476.ProgramExecutionUseCase>(),
        gh<_i201.UserTasksRepository>(),
        gh<_i292.EventJournal>(),
        gh<_i53.MachinePerformanceCubit>(),
        gh<_i937.SystemLifecycleCubit>(),
        gh<_i1035.AlarmErrorMetadataCubit>(),
        gh<_i261.MachineConfigurationCubit>(),
        gh<_i656.StatusReportWatchdog>(),
        gh<_i108.PreRunValidationGate>(),
        gh<_i589.JogActivity>(),
        gh<_i527.MachineCoordinatesCubit>(),
      ),
    );
    gh.lazySingleton<_i139.JoggingBloc>(
      () => blocModule.joggingBloc(
        gh<_i226.DiscreteJogUseCase>(),
        gh<_i1041.ContinuousJogUseCase>(),
        gh<_i579.HoldJogUseCase>(),
        gh<_i937.SystemLifecycleCubit>(),
        gh<_i261.MachineConfigurationCubit>(),
        gh<_i527.MachineCoordinatesCubit>(),
        gh<_i292.EventJournal>(),
        gh<_i454.ProgramExecutionBloc>(),
        gh<_i589.JogActivity>(),
      ),
    );
    gh.lazySingleton<_i1005.MachineSetupTaskReporter>(
      () => blocModule.machineSetupTaskReporter(
        gh<_i201.UserTasksRepository>(),
        gh<_i937.SystemLifecycleCubit>(),
        gh<_i261.MachineConfigurationCubit>(),
        gh<_i842.ProfileManagementBloc>(),
        gh<_i1057.FixtureTableCubit>(),
        gh<_i619.ControllerFactCache>(),
      ),
      dispose: _i1005.disposeMachineSetupTaskReporter,
    );
    gh.lazySingleton<_i468.PreRunValidationCubit>(
      () => blocModule.preRunValidationCubit(
        gh<_i201.GCodeProcessingService>(),
        gh<_i937.SystemLifecycleCubit>(),
        gh<_i261.MachineConfigurationCubit>(),
        gh<_i527.MachineCoordinatesCubit>(),
        gh<_i454.ProgramExecutionBloc>(),
        gh<_i201.EnvelopeViolationChecker>(),
        gh<_i201.InterpreterValidationService>(),
        gh<_i201.CheckModeValidationService>(),
        gh<_i201.CommunicationRepository>(),
        gh<_i201.UserTasksRepository>(),
        gh<_i619.ControllerFactCache>(),
        gh<_i108.PreRunValidationGate>(),
        gh<_i589.JogActivity>(),
        gh<_i201.ConnectionStateProvider>(),
      ),
    );
    gh.lazySingleton<_i969.RouteManagementCubit>(
      () => blocModule.routeManagementCubit(
        gh<_i527.MachineCoordinatesCubit>(),
        gh<_i261.MachineConfigurationCubit>(),
        gh<_i201.ProfileRepository>(),
        gh<_i1057.FixtureTableCubit>(),
        gh<_i937.SystemLifecycleCubit>(),
        gh<_i139.JoggingBloc>(),
        gh<_i201.RouteBuilder>(),
        gh<_i292.EventJournal>(),
      ),
    );
    gh.lazySingleton<_i13.SceneManager>(
      () => blocModule.sceneManager(
        gh<_i969.RouteManagementCubit>(),
        gh<_i261.MachineConfigurationCubit>(),
        gh<_i527.MachineCoordinatesCubit>(),
        gh<_i937.SystemLifecycleCubit>(),
        gh<_i252.CameraDirectorService>(),
        gh<_i201.GCodeProcessingService>(),
        gh<_i454.ProgramExecutionBloc>(),
        gh<_i468.PreRunValidationCubit>(),
        gh<_i891.ZReferenceChainCubit>(),
        gh<_i13.LabelTextResolver>(),
        gh<_i201.ModelBoundsReader>(),
        gh<_i201.ProfileRepository>(),
        gh<_i53.MachinePerformanceCubit>(),
        gh<_i587.MachineSafetyCubit>(),
        gh<_i6.ReportFreshness>(),
      ),
    );
    gh.lazySingleton<_i863.ConsoleMessageService>(
      () => blocModule.consoleUIService(
        gh<_i559.CommunicationService>(),
        gh<_i139.JoggingBloc>(),
        gh<_i937.SystemLifecycleCubit>(),
      ),
    );
    gh.lazySingleton<_i376.FileManagementBloc>(
      () => blocModule.fileManagementBloc(
        gh<_i201.ProgramDirectorySource>(),
        gh<_i655.FileManagementUseCase>(),
        gh<_i201.UserTasksRepository>(),
        gh<_i292.EventJournal>(),
        gh<_i201.ProfileRepository>(),
        gh<_i937.SystemLifecycleCubit>(),
        gh<_i1065.MachineMessageDistributor>(),
        gh<_i201.ConnectionStateProvider>(),
        gh<_i201.CommunicationRepository>(),
        gh<_i454.ProgramExecutionBloc>(),
      ),
    );
    gh.lazySingleton<_i438.GuidanceCubit>(
      () => blocModule.sessionReadinessCubit(
        gh<_i201.ProfileRepository>(),
        gh<_i937.SystemLifecycleCubit>(),
        gh<_i376.FileManagementBloc>(),
        gh<_i468.PreRunValidationCubit>(),
        gh<_i201.UserTasksRepository>(),
      ),
    );
  }
}

class _$BlocModule extends _i64.BlocModule {}

class _$DomainModule extends _i802.DomainModule {}
