// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint
// coverage:ignore-file

// ignore_for_file: no_leading_underscores_for_library_prefixes

import 'dart:async' as _i687;

import 'package:cnc_machine_domain/backend_seam.dart' as _i1053;
import 'package:injectable/injectable.dart' as _i526;
import 'package:rove_backend_grblhal/rove_backend_grblhal.dart' as _i184;
import 'package:rove_backend_linuxcnc/rove_backend_linuxcnc.dart' as _i537;
import 'package:rove_domain/rove_domain.dart' as _i201;
import 'package:rove_infrastructure/src/backends/controller_backend_drivers.dart'
    as _i986;
import 'package:rove_infrastructure/src/backends/link_session_holder.dart'
    as _i353;
import 'package:rove_infrastructure/src/backends/session_protocol_service.dart'
    as _i561;
import 'package:rove_infrastructure/src/di/infrastructure_module.dart' as _i70;
import 'package:rove_infrastructure/src/services/communication_coordination_service.dart'
    as _i780;
import 'package:rove_infrastructure/src/services/websocket_transport_service.dart'
    as _i746;

class RoveInfrastructurePackageModule extends _i526.MicroPackageModule {
  // initializes the registration of main-scope dependencies inside of GetIt
  @override
  _i687.FutureOr<void> init(_i526.GetItHelper gh) {
    final infrastructureModule = _$InfrastructureModule();
    gh.lazySingleton<_i746.WebSocketTransportService>(
      () => infrastructureModule.webSocketTransportService(),
    );
    gh.lazySingleton<_i201.LogBuffer>(() => infrastructureModule.logBuffer());
    gh.lazySingleton<_i201.ModelBoundsReader>(
      () => infrastructureModule.modelBoundsReader(),
    );
    gh.lazySingleton<_i201.AppPreferencesRepository>(
      () => infrastructureModule.appPreferencesRepository(),
    );
    gh.lazySingleton<_i201.BuildInfoCacheRepository>(
      () => infrastructureModule.buildInfoCacheRepository(),
    );
    gh.lazySingleton<_i201.UserTasksRepository>(
      () => infrastructureModule.userTasksRepository(),
    );
    gh.lazySingleton<_i201.ProfileRepository>(
      () => infrastructureModule.profileRepository(),
    );
    gh.lazySingleton<_i201.PerformanceRepository>(
      () => infrastructureModule.performanceRepository(),
    );
    gh.lazySingleton<_i201.FileRepository>(
      () => infrastructureModule.fileRepository(),
    );
    gh.lazySingleton<_i201.GCodeProcessorRepository>(
      () => infrastructureModule.gCodeProcessorRepository(
        gh<_i201.GCodeProcessingService>(),
      ),
    );
    gh.lazySingleton<_i201.TransportService>(
      () => infrastructureModule.transportService(
        gh<_i746.WebSocketTransportService>(),
      ),
    );
    gh.lazySingleton<_i184.GrblHalDriver>(
      () => infrastructureModule.grblHalDriver(
        gh<_i201.TransportService>(),
        gh<_i201.ProfileRepository>(),
      ),
    );
    gh.lazySingleton<_i537.LinuxCncDriver>(
      () => infrastructureModule.linuxCncDriver(gh<_i201.TransportService>()),
    );
    gh.lazySingleton<_i986.ControllerBackendDrivers>(
      () => infrastructureModule.backendDrivers(
        gh<_i184.GrblHalDriver>(),
        gh<_i537.LinuxCncDriver>(),
      ),
    );
    gh.lazySingleton<_i353.LinkSessionHolder>(
      () => infrastructureModule.linkSessionHolder(
        gh<_i986.ControllerBackendDrivers>(),
        gh<_i201.TransportService>(),
      ),
    );
    gh.lazySingleton<_i561.SessionProtocolService>(
      () => infrastructureModule.sessionProtocolService(
        gh<_i986.ControllerBackendDrivers>(),
        gh<_i353.LinkSessionHolder>(),
      ),
    );
    gh.lazySingleton<List<_i201.ControllerInitializer>>(
      () => infrastructureModule.controllerInitializers(
        gh<_i986.ControllerBackendDrivers>(),
        gh<_i353.LinkSessionHolder>(),
      ),
    );
    gh.lazySingleton<_i201.LinkSessions>(
      () => infrastructureModule.linkSessions(gh<_i353.LinkSessionHolder>()),
    );
    gh.lazySingleton<_i780.CommunicationCoordinationService>(
      () => infrastructureModule.communicationCoordinationService(
        gh<_i746.WebSocketTransportService>(),
        gh<_i561.SessionProtocolService>(),
      ),
    );
    gh.lazySingleton<_i201.LinkMotionRecord>(
      () =>
          infrastructureModule.linkMotionRecord(gh<_i353.LinkSessionHolder>()),
    );
    gh.lazySingleton<_i1053.MessagePlane>(
      () => infrastructureModule.messagePlane(gh<_i353.LinkSessionHolder>()),
    );
    gh.lazySingleton<_i201.BackendMessageParser>(
      () => infrastructureModule.backendMessageParser(
        gh<_i353.LinkSessionHolder>(),
      ),
    );
    gh.lazySingleton<_i201.AlarmErrorMetadataRepository>(
      () => infrastructureModule.alarmErrorMetadataRepository(
        gh<_i353.LinkSessionHolder>(),
      ),
    );
    gh.lazySingleton<_i201.InterpreterValidationService>(
      () => infrastructureModule.interpreterValidationService(
        gh<_i353.LinkSessionHolder>(),
      ),
    );
    gh.lazySingleton<_i201.HalIntrospectionService>(
      () => infrastructureModule.halIntrospectionService(
        gh<_i353.LinkSessionHolder>(),
      ),
    );
    gh.lazySingleton<_i201.CommandStreamingServiceFactory>(
      () => infrastructureModule.commandStreamingServiceFactory(
        gh<_i353.LinkSessionHolder>(),
      ),
    );
    gh.lazySingleton<_i201.CheckModeValidationService>(
      () => infrastructureModule.checkModeValidationService(
        gh<_i353.LinkSessionHolder>(),
      ),
    );
    gh.lazySingleton<_i201.ProgramUploadClient>(
      () => infrastructureModule.programUploadClient(
        gh<_i353.LinkSessionHolder>(),
      ),
    );
    gh.lazySingleton<_i201.ProgramDirectorySource>(
      () => infrastructureModule.programDirectorySource(
        gh<_i353.LinkSessionHolder>(),
      ),
    );
    gh.lazySingleton<_i201.ProtocolService>(
      () => infrastructureModule.protocolService(
        gh<_i561.SessionProtocolService>(),
      ),
    );
    gh.lazySingleton<_i201.CommunicationRepository>(
      () => infrastructureModule.communicationRepository(
        gh<_i780.CommunicationCoordinationService>(),
        gh<_i201.ConnectionStateProvider>(),
        gh<_i1053.MessagePlane>(),
        gh<_i353.LinkSessionHolder>(),
      ),
    );
    gh.lazySingleton<_i201.MovementRepository>(
      () => infrastructureModule.movementRepository(
        gh<_i201.CommunicationRepository>(),
      ),
    );
    gh.lazySingleton<_i201.SettingsRepository>(
      () => infrastructureModule.settingsRepository(
        gh<_i201.CommunicationRepository>(),
        gh<_i201.MessageDistributor>(),
        gh<_i201.ConnectionStateProvider>(),
      ),
    );
    gh.lazySingleton<_i201.OverrideService>(
      () => infrastructureModule.overrideService(
        gh<_i201.CommunicationRepository>(),
        gh<_i201.MessageDistributor>(),
        gh<_i201.ConnectionStateProvider>(),
      ),
    );
  }
}

class _$InfrastructureModule extends _i70.InfrastructureModule {}
