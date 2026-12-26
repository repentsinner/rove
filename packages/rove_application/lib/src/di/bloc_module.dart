import 'package:injectable/injectable.dart';
import 'package:rove_domain/rove_domain.dart';

import '../blocs/alarm_error_metadata/alarm_error_metadata_cubit.dart';
import '../blocs/connection/connection_bloc.dart';
import '../blocs/event_journal/event_journal.dart';
import '../blocs/file_management/file_management_bloc.dart';
import '../blocs/fixture_table_cubit.dart';
import '../blocs/guidance/guidance_cubit.dart';
import '../blocs/homing/homing_bloc.dart';
import '../blocs/jogging/jogging_bloc.dart';
import '../blocs/machine_configuration_cubit.dart';
import '../blocs/machine_coordinates_cubit.dart';
import '../blocs/machine_performance_cubit.dart';
import '../blocs/machine_power/machine_power_cubit.dart';
import '../blocs/machine_safety_cubit.dart';
import '../blocs/machine_state_cubit.dart';
import '../blocs/machine_system_info_cubit.dart';
import '../blocs/performance_monitoring/performance_monitoring_bloc.dart';
import '../blocs/pins_signals_cubit.dart';
import '../blocs/pre_run_validation/pre_run_validation_cubit.dart';
import '../blocs/profile_management/profile_management_bloc.dart';
import '../blocs/program_execution/program_execution_bloc.dart';
import '../blocs/route_management/route_management_cubit.dart';
import '../blocs/settings_management/settings_management_cubit.dart';
import '../blocs/system_lifecycle/system_lifecycle_cubit.dart';
import '../blocs/z_reference_chain_cubit.dart';
import '../services/camera_director_service.dart';
import '../services/communication_service.dart';
import '../services/console_message_service.dart';
import '../services/controller_fact_cache.dart';
import '../services/jog_activity.dart';
import '../services/machine_initialization_service.dart';
import '../services/machine_message_distributor.dart';
import '../services/machine_setup_task_reporter.dart';
import '../services/machine_status_service.dart';
import '../services/pre_run_validation_gate.dart';
import '../services/profile_document_saver.dart';
import '../services/report_freshness.dart';
import '../services/scene_input_contributors.dart';
import '../services/scene_manager.dart';
import '../services/status_report_watchdog.dart';
import '../use_cases/configuration_management_use_case.dart';
import '../use_cases/continuous_jog_use_case.dart';
import '../use_cases/discrete_jog_use_case.dart';
import '../use_cases/file_management_use_case.dart';
import '../use_cases/hold_jog_use_case.dart';
import '../use_cases/homing_use_case.dart';
import '../use_cases/manage_alarm_error_metadata_use_case.dart';
import '../use_cases/manage_settings_use_case.dart';
import '../use_cases/profile_management_use_case.dart';
import '../use_cases/program_execution_use_case.dart';

// ignore: unused-code
/// Module for registering BLoCs and Cubits in the DI container.
///
/// This module contains only presentation-layer state management classes.
/// Infrastructure services and domain services are registered in their
/// respective modules.
@module
abstract class BlocModule {
  // ── Event journal ────────────────────────────────────────────────

  /// The single entry point for operator events (§spec:event-journal).
  @lazySingleton
  EventJournal eventJournal() => EventJournal();

  // ── Machine state Cubits ─────────────────────────────────────────

  @lazySingleton
  MachineCoordinatesCubit machineCoordinatesCubit(
    MachineMessageDistributor messageDistributor,
    ConnectionStateProvider connectionStateProvider,
  ) => MachineCoordinatesCubit(
    messageDistributor,
    link: connectionStateProvider,
  );

  @lazySingleton
  FixtureTableCubit fixtureTableCubit(
    MachineMessageDistributor messageDistributor,
    CommunicationRepository communicationRepository,
    ProfileRepository profileRepository,
    ConnectionStateProvider connectionStateProvider,
  ) => FixtureTableCubit(
    messageDistributor,
    communicationRepository,
    link: connectionStateProvider,
    profileRepository: profileRepository,
  );

  /// Watches the transport for stale status reports
  /// (§spec:status-report-watchdog). One instance serves the machine-state
  /// cubit, which feeds and runs it, and every reader of the staleness it
  /// publishes.
  @LazySingleton(dispose: disposeStatusReportWatchdog)
  StatusReportWatchdog statusReportWatchdog(
    ConnectionStateProvider connectionStateProvider,
  ) => StatusReportWatchdog(
    readLinkGeneration: () => connectionStateProvider.openLinkGeneration,
  );

  /// The watchdog as the displays read it.
  @lazySingleton
  ReportFreshness reportFreshness(StatusReportWatchdog statusReportWatchdog) =>
      statusReportWatchdog;

  @lazySingleton
  MachineStateCubit machineStateCubit(
    MachineMessageDistributor messageDistributor,
    ConnectionStateProvider connectionStateProvider,
    StatusReportWatchdog statusReportWatchdog,
  ) => MachineStateCubit(
    messageDistributor,
    link: connectionStateProvider,
    watchdog: statusReportWatchdog,
  );

  @lazySingleton
  MachinePerformanceCubit machinePerformanceCubit(
    MachineMessageDistributor messageDistributor,
    ConnectionStateProvider connectionStateProvider,
  ) => MachinePerformanceCubit(
    messageDistributor,
    link: connectionStateProvider,
  );

  @lazySingleton
  MachineSafetyCubit machineSafetyCubit(
    MachineMessageDistributor messageDistributor,
    MachineConfigurationCubit machineConfigurationCubit,
    ConnectionStateProvider connectionStateProvider,
  ) => MachineSafetyCubit(
    messageDistributor,
    link: connectionStateProvider,
    configurationCubit: machineConfigurationCubit,
  );

  @lazySingleton
  MachineSystemInfoCubit machineSystemInfoCubit(
    MachineMessageDistributor messageDistributor,
    BuildInfoCacheRepository buildInfoCacheRepository,
    ConnectionStateProvider connectionStateProvider,
  ) => MachineSystemInfoCubit(
    messageDistributor,
    link: connectionStateProvider,
    buildInfoCache: buildInfoCacheRepository,
  );

  /// Pins & Signals section poller (§spec:live-introspection). Polls the
  /// live signal layer at a slow rate, only while the section is visible
  /// and only on the LinuxCNC backend — off the display-rate status
  /// stream.
  @lazySingleton
  PinsSignalsCubit pinsSignalsCubit(
    HalIntrospectionService introspectionService,
    ConnectionStateProvider connectionProvider,
    EventJournal eventJournal,
  ) => PinsSignalsCubit(
    introspectionService: introspectionService,
    connectionProvider: connectionProvider,
    eventJournal: eventJournal,
  );

  @lazySingleton
  MachineConfigurationCubit machineConfigurationCubit(
    MachineMessageDistributor messageDistributor,
    ConnectionStateProvider connectionStateProvider,
  ) => MachineConfigurationCubit(
    messageDistributor,
    link: connectionStateProvider,
  );

  @LazySingleton(dispose: disposeControllerFactCache)
  ControllerFactCache controllerFactCache(
    MachineMessageDistributor messageDistributor,
    SystemLifecycleCubit systemLifecycleCubit,
    ConnectionStateProvider connectionStateProvider,
    CommunicationRepository communicationRepository,
  ) => ControllerFactCache(
    distributor: messageDistributor,
    systemLifecycleCubit: systemLifecycleCubit,
    link: connectionStateProvider,
    communication: communicationRepository,
    factRefresh: systemLifecycleCubit.factRefresh,
  );

  @LazySingleton(dispose: disposeMachineSetupTaskReporter)
  MachineSetupTaskReporter machineSetupTaskReporter(
    UserTasksRepository userTasksRepository,
    SystemLifecycleCubit systemLifecycleCubit,
    MachineConfigurationCubit machineConfigurationCubit,
    ProfileManagementBloc profileManagementBloc,
    FixtureTableCubit fixtureTableCubit,
    ControllerFactCache controllerFactCache,
  ) => MachineSetupTaskReporter(
    userTasksRepository: userTasksRepository,
    systemLifecycleCubit: systemLifecycleCubit,
    configurationCubit: machineConfigurationCubit,
    profileManagementBloc: profileManagementBloc,
    fixtureTableCubit: fixtureTableCubit,
    factCache: controllerFactCache,
  );

  @lazySingleton
  SystemLifecycleCubit systemLifecycleCubit(
    ConnectionBloc connectionBloc,
    MachineStateCubit machineStateCubit,
    MachineInitializationService machineInitializationService,
    UserTasksRepository userTasksRepository,
    CommunicationRepository communicationRepository,
    MachineConfigurationCubit machineConfigurationCubit,
    ProfileRepository profileRepository,
    MachineMessageDistributor machineMessageDistributor,
  ) => SystemLifecycleCubit(
    connectionBloc: connectionBloc,
    machineStateCubit: machineStateCubit,
    machineInitializationService: machineInitializationService,
    userTasksRepository: userTasksRepository,
    communicationRepository: communicationRepository,
    messageDistributor: machineMessageDistributor,
    configurationCubit: machineConfigurationCubit,
    profileRepository: profileRepository,
  );

  @lazySingleton
  ConnectionBloc connectionBloc(
    TransportService transportService,
    LinkSessions linkSessions,
    EventJournal eventJournal,
  ) => ConnectionBloc(
    transportService: transportService,
    linkSessions: linkSessions,
    eventJournal: eventJournal,
  );

  @LazySingleton(as: ConnectionStateProvider)
  ConnectionBloc connectionStateProvider(ConnectionBloc connectionBloc) =>
      connectionBloc;

  // ── View-model Cubits ────────────────────────────────────────────

  // ── Feature BLoCs ────────────────────────────────────────────────

  @lazySingleton
  HomingBloc homingBloc(
    HomingUseCase homingUseCase,
    SystemLifecycleCubit systemLifecycleCubit,
    MachineMessageDistributor messageDistributor,
    UserTasksRepository userTasksRepository,
    EventJournal eventJournal,
  ) => HomingBloc(
    homingUseCase: homingUseCase,
    systemLifecycleCubit: systemLifecycleCubit,
    messageDistributor: messageDistributor,
    userTasksRepository: userTasksRepository,
    eventJournal: eventJournal,
  );

  @lazySingleton
  MachinePowerCubit machinePowerCubit(
    SystemLifecycleCubit systemLifecycleCubit,
    CommunicationRepository communicationRepository,
  ) => MachinePowerCubit(
    systemLifecycleCubit: systemLifecycleCubit,
    communicationRepository: communicationRepository,
  );

  @lazySingleton
  JoggingBloc joggingBloc(
    DiscreteJogUseCase discreteJogUseCase,
    ContinuousJogUseCase continuousJogUseCase,
    HoldJogUseCase holdJogUseCase,
    SystemLifecycleCubit systemLifecycleCubit,
    MachineConfigurationCubit configurationCubit,
    MachineCoordinatesCubit machineCoordinatesCubit,
    EventJournal eventJournal,
    ProgramExecutionBloc programExecutionBloc,
    JogActivity jogActivity,
  ) => JoggingBloc(
    discreteJogUseCase: discreteJogUseCase,
    continuousJogUseCase: continuousJogUseCase,
    holdJogUseCase: holdJogUseCase,
    systemLifecycleCubit: systemLifecycleCubit,
    configurationCubit: configurationCubit,
    machineCoordinatesCubit: machineCoordinatesCubit,
    eventJournal: eventJournal,
    programExecutionBloc: programExecutionBloc,
    jogActivity: jogActivity,
  );

  /// Writes a controller setting. Registered here because it reads the
  /// lifecycle from its cubit when it writes (§spec:state-management).
  @injectable
  ConfigurationManagementUseCase configurationManagementUseCase(
    CommunicationRepository communicationRepository,
    SystemLifecycleCubit systemLifecycleCubit,
  ) => ConfigurationManagementUseCase(
    communicationRepository,
    readLifecycle: () => systemLifecycleCubit.state.lifecycle,
  );

  /// Whether a jog is active, which the jogging bloc claims, the link's
  /// record owns, and the start rule and start controls read
  /// (§spec:jogging). Registered here so every composition root shares
  /// one instance.
  @lazySingleton
  JogActivity jogActivity(LinkMotionRecord linkMotionRecord) =>
      JogActivity(linkMotionRecord);

  /// Neutral holder bridging the validation cubit and the execution bloc.
  /// Singleton so both see the same instance (§spec:program-execution).
  @lazySingleton
  PreRunValidationGate preRunValidationGate() => PreRunValidationGate();

  @lazySingleton
  PreRunValidationCubit preRunValidationCubit(
    GCodeProcessingService gCodeProcessingService,
    SystemLifecycleCubit systemLifecycleCubit,
    MachineConfigurationCubit machineConfigurationCubit,
    MachineCoordinatesCubit machineCoordinatesCubit,
    ProgramExecutionBloc programExecutionBloc,
    EnvelopeViolationChecker envelopeViolationChecker,
    InterpreterValidationService interpreterValidationService,
    CheckModeValidationService checkModeValidationService,
    CommunicationRepository communicationRepository,
    UserTasksRepository userTasksRepository,
    ControllerFactCache controllerFactCache,
    PreRunValidationGate preRunValidationGate,
    JogActivity jogActivity,
    ConnectionStateProvider connectionStateProvider,
  ) => PreRunValidationCubit(
    gCodeProcessingService: gCodeProcessingService,
    systemLifecycleCubit: systemLifecycleCubit,
    machineConfigCubit: machineConfigurationCubit,
    machineCoordinatesCubit: machineCoordinatesCubit,
    programExecutionBloc: programExecutionBloc,
    envelopeChecker: envelopeViolationChecker,
    // One Stage 2 validator per program pacing.
    controllerValidators: {
      ProgramPacing.sender: CheckModeProgramValidator(
        checkModeValidationService,
      ),
      ProgramPacing.controller: InterpreterProgramValidator(
        interpreterValidationService,
      ),
    },
    communicationRepository: communicationRepository,
    userTasksRepository: userTasksRepository,
    factCache: controllerFactCache,
    factRefresh: systemLifecycleCubit.factRefresh,
    preRunValidationGate: preRunValidationGate,
    jogActivity: jogActivity,
    link: connectionStateProvider,
  );

  @lazySingleton
  ProgramExecutionBloc programExecutionBloc(
    ProgramExecutionUseCase programExecutionUseCase,
    UserTasksRepository userTasksRepository,
    EventJournal eventJournal,
    MachinePerformanceCubit machinePerformanceCubit,
    SystemLifecycleCubit systemLifecycleCubit,
    AlarmErrorMetadataCubit alarmErrorMetadataCubit,
    MachineConfigurationCubit machineConfigurationCubit,
    StatusReportWatchdog statusReportWatchdog,
    PreRunValidationGate preRunValidationGate,
    JogActivity jogActivity,
    MachineCoordinatesCubit machineCoordinatesCubit,
  ) {
    final bloc = ProgramExecutionBloc(
      programExecutionUseCase: programExecutionUseCase,
      userTasksRepository: userTasksRepository,
      eventJournal: eventJournal,
      machinePerformanceCubit: machinePerformanceCubit,
      systemLifecycleCubit: systemLifecycleCubit,
      alarmErrorMetadataCubit: alarmErrorMetadataCubit,
      machineConfigurationCubit: machineConfigurationCubit,
      preRunValidationGate: preRunValidationGate,
      jogActivity: jogActivity,
      machineCoordinatesCubit: machineCoordinatesCubit,
      watchdog: statusReportWatchdog,
      selectionChanges: programExecutionUseCase.selectedProgramChanges,
    );
    // No refresh query goes out while a run holds the link.
    systemLifecycleCubit.factRefresh.watchExecution(bloc, jogActivity);

    return bloc;
  }

  @lazySingleton
  FileManagementBloc fileManagementBloc(
    ProgramDirectorySource programDirectorySource,
    FileManagementUseCase fileManagementUseCase,
    UserTasksRepository userTasksRepository,
    EventJournal eventJournal,
    ProfileRepository profileRepository,
    SystemLifecycleCubit systemLifecycleCubit,
    MachineMessageDistributor messageDistributor,
    ConnectionStateProvider connectionStateProvider,
    CommunicationRepository communicationRepository,
    ProgramExecutionBloc programExecutionBloc,
  ) => FileManagementBloc(
    programDirectorySource: programDirectorySource,
    fileManagementUseCase: fileManagementUseCase,
    userTasksRepository: userTasksRepository,
    eventJournal: eventJournal,
    profileRepository: profileRepository,
    link: connectionStateProvider,
    systemLifecycleCubit: systemLifecycleCubit,
    messageDistributor: messageDistributor,
    communicationRepository: communicationRepository,
    programExecution: programExecutionBloc,
  );

  @lazySingleton
  ProfileManagementBloc profileManagementBloc(
    ProfileManagementUseCase profileManagementUseCase,
    EventJournal eventJournal,
    SystemLifecycleCubit systemLifecycleCubit,
    ProfileDocumentSaver documentSaver,
  ) => ProfileManagementBloc(
    profileManagementUseCase,
    eventJournal,
    readLifecycle: () => systemLifecycleCubit.state.lifecycle,
    documentSaver: documentSaver,
  );

  @lazySingleton
  PerformanceMonitoringBloc performanceMonitoringBloc(
    ConnectionStateProvider connectionStateProvider,
  ) => PerformanceMonitoringBloc(link: connectionStateProvider);

  // ── Settings & metadata Cubits ───────────────────────────────────

  @lazySingleton
  SettingsManagementCubit settingsManagementCubit(
    ManageSettingsUseCase manageSettingsUseCase,
    ConnectionStateProvider connectionStateProvider,
    EventJournal eventJournal,
  ) => SettingsManagementCubit(
    manageSettingsUseCase,
    link: connectionStateProvider,
    eventJournal: eventJournal,
  );

  @lazySingleton
  AlarmErrorMetadataCubit alarmErrorMetadataCubit(
    ManageAlarmErrorMetadataUseCase manageAlarmErrorMetadataUseCase,
    ConnectionStateProvider connectionStateProvider,
    EventJournal eventJournal,
  ) => AlarmErrorMetadataCubit(
    manageAlarmErrorMetadataUseCase,
    link: connectionStateProvider,
    eventJournal: eventJournal,
  );

  @lazySingleton
  GuidanceCubit sessionReadinessCubit(
    ProfileRepository profileRepository,
    SystemLifecycleCubit systemLifecycleCubit,
    FileManagementBloc fileManagementBloc,
    PreRunValidationCubit preRunValidationCubit,
    UserTasksRepository userTasksRepository,
  ) => GuidanceCubit(
    profileRepository: profileRepository,
    systemLifecycleCubit: systemLifecycleCubit,
    fileManagementBloc: fileManagementBloc,
    preRunValidationCubit: preRunValidationCubit,
    userTasksRepository: userTasksRepository,
  );

  // ── Application services/cubits (migrated from annotations) ─────

  // One cubit serves the routes panel and the scene, so the current
  // routes have one owner and one memo (§spec:memoized-derivations).
  @lazySingleton
  RouteManagementCubit routeManagementCubit(
    MachineCoordinatesCubit machineCoordinatesCubit,
    MachineConfigurationCubit machineConfigurationCubit,
    ProfileRepository profileRepository,
    FixtureTableCubit fixtureTableCubit,
    SystemLifecycleCubit systemLifecycleCubit,
    JoggingBloc joggingBloc,
    RouteBuilder routeBuilder,
    EventJournal eventJournal,
  ) => RouteManagementCubit(
    machineCoordinatesCubit: machineCoordinatesCubit,
    machineConfigurationCubit: machineConfigurationCubit,
    profileRepository: profileRepository,
    fixtureTableCubit: fixtureTableCubit,
    systemLifecycleCubit: systemLifecycleCubit,
    joggingBloc: joggingBloc,
    routeBuilder: routeBuilder,
    eventJournal: eventJournal,
  );

  @lazySingleton
  ZReferenceChainCubit zReferenceChainCubit(
    MachineCoordinatesCubit machineCoordinatesCubit,
    MachineConfigurationCubit machineConfigurationCubit,
    SystemLifecycleCubit systemLifecycleCubit,
  ) => ZReferenceChainCubit(
    coordinatesCubit: machineCoordinatesCubit,
    configurationCubit: machineConfigurationCubit,
    systemLifecycleCubit: systemLifecycleCubit,
  );

  @lazySingleton
  SceneManager sceneManager(
    RouteManagementCubit routeManagementCubit,
    MachineConfigurationCubit machineConfigurationCubit,
    MachineCoordinatesCubit machineCoordinatesCubit,
    SystemLifecycleCubit systemLifecycleCubit,
    CameraDirectorService cameraDirectorService,
    GCodeProcessingService gCodeProcessingService,
    ProgramExecutionBloc programExecutionBloc,
    PreRunValidationCubit preRunValidationCubit,
    ZReferenceChainCubit zReferenceChainCubit,
    LabelTextResolver labelTextResolver,
    ModelBoundsReader modelBoundsReader,
    ProfileRepository profileRepository,
    MachinePerformanceCubit machinePerformanceCubit,
    MachineSafetyCubit machineSafetyCubit,
    ReportFreshness reportFreshness,
  ) => SceneManager(
    // One contributor per input source; the scene manager itself holds
    // no cubit or bloc (§spec:layered-design).
    cubitSceneContributors(
      routes: routeManagementCubit,
      configuration: machineConfigurationCubit,
      coordinates: machineCoordinatesCubit,
      lifecycle: systemLifecycleCubit,
      execution: programExecutionBloc,
      validation: preRunValidationCubit,
      zReferenceChain: zReferenceChainCubit,
      profiles: profileRepository,
      safety: machineSafetyCubit,
      performance: machinePerformanceCubit,
      freshness: reportFreshness,
    ),
    CubitSceneSnapshots(
      coordinates: machineCoordinatesCubit,
      routes: routeManagementCubit,
      lifecycle: systemLifecycleCubit,
      execution: programExecutionBloc,
      performance: machinePerformanceCubit,
    ),
    cameraDirectorService,
    gCodeProcessingService,
    labelTextResolver,
    modelBounds: modelBoundsReader,
  );

  // ── Application services (BLoC-dependent, relocated from
  //    infrastructure module) ──────────────────────────────────────

  @lazySingleton
  MachineMessageDistributor machineMessageDistributor(
    BackendMessageParser backendParser,
    CommunicationRepository communicationRepository,
    PerformanceMonitoringBloc performanceBloc,
  ) => MachineMessageDistributor(
    backendParser,
    communicationRepository,
    performanceBloc,
  );

  @lazySingleton
  MessageDistributor messageDistributor(
    MachineMessageDistributor distributor,
  ) => distributor;

  @lazySingleton
  CommunicationService communicationService(
    CommunicationRepository communicationRepository,
    BackendMessageParser backendParser,
  ) => CommunicationService(communicationRepository, backendParser);

  @lazySingleton
  ConsoleMessageService consoleUIService(
    CommunicationService communicationService,
    JoggingBloc joggingBloc,
    SystemLifecycleCubit systemLifecycleCubit,
  ) => ConsoleMessageService(
    communicationService,
    joggingBloc,
    systemLifecycleCubit,
  );

  @lazySingleton
  MachineInitializationService machineInitializationService(
    ConnectionBloc connectionBloc,
    List<ControllerInitializer> initializers,
    MachineStatusService machineStatusService,
  ) => MachineInitializationService(
    connectionBloc.stream,
    initializers,
    machineStatusService,
  );
}
