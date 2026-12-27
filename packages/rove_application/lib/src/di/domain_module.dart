import 'package:injectable/injectable.dart';
import 'package:rove_domain/rove_domain.dart';

import '../blocs/performance_monitoring/performance_monitoring_bloc.dart';
import '../services/camera_director_service.dart';
import '../services/file_service.dart';
import '../services/gcode_processor.dart';
import '../services/machine_status_service.dart';
import '../services/status_report_watchdog.dart';
import '../services/timer_factory.dart';
import '../use_cases/clearance_route_execution_use_case.dart';
import '../use_cases/continuous_jog_use_case.dart';
import '../use_cases/cutting_test_use_case.dart';
import '../use_cases/discrete_jog_use_case.dart';
import '../use_cases/file_management_use_case.dart';
import '../use_cases/hold_jog_use_case.dart';
import '../use_cases/homing_use_case.dart';
import '../use_cases/manage_alarm_error_metadata_use_case.dart';
import '../use_cases/manage_settings_use_case.dart';
import '../use_cases/probe_approach_use_case.dart';
import '../use_cases/profile_management_use_case.dart';
import '../use_cases/program_execution_use_case.dart';
import '../use_cases/rapid_test_use_case.dart';

/// Lends a domain service a wait: the domain creates no timer
/// (§spec:layer-purity-enforcement).
void Function() _scheduleOnce(Duration delay, void Function() callback) =>
    const DefaultTimerFactory().create(delay, callback).cancel;

// ignore: unused-code
/// Module for registering domain services and use cases in the DI container.
///
/// Domain classes carry no DI annotations — registration lives here in
/// infrastructure, keeping the domain layer framework-agnostic.
@module
abstract class DomainModule {
  // ── Domain services (singletons) ──────────────────────────────────

  @lazySingleton
  CoordinateConversionService coordinateConversionService() =>
      CoordinateConversionService();

  @lazySingleton
  SafetyValidator safetyValidator() => SafetyValidator();

  @lazySingleton
  EnvelopeViolationChecker envelopeViolationChecker() =>
      EnvelopeViolationChecker();

  /// Default clearance-route construction service. Registered as the
  /// concrete type only — the shell's composition root binds the
  /// abstract [RouteBuilder] to a concrete. See SPEC §spec:route-construction-service.
  @lazySingleton
  DefaultRouteBuilder defaultRouteBuilder() => const DefaultRouteBuilder();

  // ── Domain use cases (singletons) ─────────────────────────────────

  @lazySingleton
  ManageAlarmErrorMetadataUseCase manageAlarmErrorMetadataUseCase(
    AlarmErrorMetadataRepository repository,
  ) => ManageAlarmErrorMetadataUseCase(repository);

  @lazySingleton
  ManageSettingsUseCase manageSettingsUseCase(
    SettingsRepository settingsRepository,
  ) => ManageSettingsUseCase(settingsRepository);

  // ── Application use cases (migrated from annotations) ───────────

  @lazySingleton
  ProfileManagementUseCase profileManagementUseCase(
    ProfileRepository profileRepository,
  ) => ProfileManagementUseCase(profileRepository);

  @lazySingleton
  FileManagementUseCase fileManagementUseCase(
    FileRepository fileRepository,
    GCodeProcessorRepository gCodeProcessorRepository,
  ) => FileManagementUseCase(
    fileRepository: fileRepository,
    gCodeProcessorRepository: gCodeProcessorRepository,
  );

  @lazySingleton
  DiscreteJogUseCase discreteJogUseCase(
    MovementRepository movementRepository,
  ) => DiscreteJogUseCase(movementRepository: movementRepository);

  @lazySingleton
  ContinuousJogUseCase continuousJogUseCase(
    MovementRepository movementRepository,
    BufferManagementService bufferManagementService,
    CommandTimingService commandTimingService,
  ) => ContinuousJogUseCase(
    movementRepository: movementRepository,
    bufferManagementService: bufferManagementService,
    commandTimingService: commandTimingService,
  );

  @lazySingleton
  HoldJogUseCase holdJogUseCase(MovementRepository movementRepository) =>
      HoldJogUseCase(movementRepository: movementRepository);

  @lazySingleton
  HomingUseCase homingUseCase(
    CommunicationRepository communicationRepository,
  ) => HomingUseCase(communicationRepository: communicationRepository);

  @LazySingleton(dispose: disposeProgramExecutionUseCase)
  ProgramExecutionUseCase programExecutionUseCase(
    CommunicationRepository communicationRepository,
    FileRepository fileRepository,
    CommandStreamingServiceFactory streamingServiceFactory,
    ProgramUploadClient uploadClient,
    MessageDistributor messageDistributor,
    ConnectionStateProvider connectionStateProvider,
    LinkMotionRecord linkMotionRecord,
    StatusReportWatchdog statusReportWatchdog,
  ) => ProgramExecutionUseCase(
    communicationRepository: communicationRepository,
    fileRepository: fileRepository,
    // One runner per pacing; the use case selects by the connected
    // backend's pacing (§spec:backend-seam).
    runners: {
      ProgramPacing.sender: SenderPacedProgramRunner(
        communicationRepository: communicationRepository,
        streamingServiceFactory: streamingServiceFactory,
        bufferStatus: messageDistributor.bufferStatusUpdates,
        readLinkGeneration: () => connectionStateProvider.openLinkGeneration,
        linkMotion: linkMotionRecord,
        controllerRestarts: messageDistributor.firmwareWelcomeUpdates,
        // The watchdog publishes transport staleness; the runner holds
        // its feed by the published value (§spec:streaming-flow-hold).
        transportStaleChanges: statusReportWatchdog.staleSignalledChanges,
        readTransportStale: () => statusReportWatchdog.staleSignalled,
        schedule: _scheduleOnce,
      ),
      ProgramPacing.controller: ControllerPacedProgramRunner(
        communicationRepository: communicationRepository,
        uploadClient: uploadClient,
        readLinkGeneration: () => connectionStateProvider.openLinkGeneration,
        loadedProgram: messageDistributor.loadedProgramUpdates,
        interpreterReadLine: messageDistributor.interpreterReadLineUpdates,
        executingLine: messageDistributor.lineNumberUpdates,
        controllerErrors: messageDistributor.errorUpdates,
        readSelectedProgram: () => fileRepository.selectedFile,
        schedule: _scheduleOnce,
      ),
    },
  );

  @lazySingleton
  RapidTestUseCase rapidTestUseCase(
    CommunicationRepository communicationRepository,
  ) => RapidTestUseCase(communicationRepository: communicationRepository);

  @lazySingleton
  CuttingTestUseCase cuttingTestUseCase(
    CommunicationRepository communicationRepository,
  ) => CuttingTestUseCase(communicationRepository: communicationRepository);

  @lazySingleton
  ProbeApproachUseCase probeApproachUseCase(
    CommunicationRepository communicationRepository,
  ) => ProbeApproachUseCase(communicationRepository: communicationRepository);

  @lazySingleton
  ClearanceRouteExecutionUseCase clearanceRouteExecutionUseCase(
    CommunicationRepository communicationRepository,
  ) => ClearanceRouteExecutionUseCase(
    communicationRepository: communicationRepository,
  );

  // ── Application services (migrated from annotations) ────────────

  @lazySingleton
  CameraDirectorService cameraDirectorService() => CameraDirectorService();

  @lazySingleton
  FileService fileService(FileRepository fileRepository) =>
      FileService(fileRepository);

  // ── Domain services (relocated from infrastructure module) ──────

  /// Shares the operator's pinned HAL node names from the pinned-status
  /// view-model down to the display-rate status poll (SPEC
  /// §spec:live-introspection, Full-rate value sampling).
  @lazySingleton
  PinnedHalNamesProvider pinnedHalNamesProvider() => PinnedHalNamesProvider();

  @lazySingleton
  MachineStatusService machineStatusService(
    CommunicationRepository communicationRepository,
    ProtocolService protocolService,
    PinnedHalNamesProvider pinnedHalNamesProvider,
    PerformanceMonitoringBloc performanceMonitoringBloc,
  ) => MachineStatusService(
    communicationRepository: communicationRepository,
    protocolService: protocolService,
    pinnedHalNamesProvider: pinnedHalNamesProvider,
    performance: performanceMonitoringBloc,
  );

  @lazySingleton
  StatusPoller statusPoller(MachineStatusService service) => service;

  @lazySingleton
  BufferManagementService bufferManagementService() =>
      BufferManagementService();

  @lazySingleton
  CommandTimingService commandTimingService() => CommandTimingService();

  @lazySingleton
  GCodeProcessor gCodeProcessor() => GCodeProcessor();

  @lazySingleton
  GCodeProcessingService gCodeProcessingService(GCodeProcessor processor) =>
      processor;
}
