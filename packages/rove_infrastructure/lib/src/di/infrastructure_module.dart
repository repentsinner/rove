import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:get_it/get_it.dart';
import 'package:injectable/injectable.dart';
import 'package:rove_backend_grblhal/rove_backend_grblhal.dart';
import 'package:rove_backend_linuxcnc/rove_backend_linuxcnc.dart';
import 'package:rove_domain/rove_domain.dart';

import '../backends/controller_backend_drivers.dart';
import '../backends/link_session_holder.dart';
import '../backends/program_directory_source.dart';
import '../backends/session_hal_introspection_service.dart';
import '../backends/session_initializer.dart';
import '../backends/session_message_parser.dart';
import '../backends/session_message_plane.dart';
import '../backends/session_optional_members.dart';
import '../backends/session_protocol_service.dart';
import '../repositories/app_preferences_repository_impl.dart';
import '../repositories/build_info_cache_repository_impl.dart';
import '../repositories/communication_repository_impl.dart';
import '../repositories/file_repository_impl.dart';
import '../repositories/gcode_processor_repository_impl.dart';
import '../repositories/movement_repository_impl.dart';
import '../repositories/performance_repository_impl.dart';
import '../repositories/profile_repository_impl.dart';
import '../repositories/settings_repository_impl.dart';
import '../repositories/user_tasks_repository_impl.dart';
import '../services/communication_coordination_service.dart';
import '../services/gltf_model_bounds_reader.dart';
import '../services/logging_service.dart';
import '../services/override_service_impl.dart';
import '../services/websocket_transport_service.dart';

// ignore: unused-code
/// Module for registering infrastructure services in the DI container.
///
/// Infrastructure services include transports, protocol adapters,
/// coordination services, and repository implementations. Domain services
/// and BLoCs/Cubits are registered in their own modules.
@module
abstract class InfrastructureModule {
  // ── Transport & protocol ─────────────────────────────────────────

  @lazySingleton
  WebSocketTransportService webSocketTransportService() =>
      WebSocketTransportService();

  /// The framer the app holds (§spec:backend-detection), which frames
  /// with the framer of the open link's session.
  @lazySingleton
  SessionProtocolService sessionProtocolService(
    ControllerBackendDrivers drivers,
    LinkSessionHolder sessions,
  ) => SessionProtocolService(drivers: drivers, sessions: sessions);

  @lazySingleton
  TransportService transportService(WebSocketTransportService impl) => impl;

  @lazySingleton
  ProtocolService protocolService(SessionProtocolService impl) => impl;

  @lazySingleton
  CommunicationCoordinationService communicationCoordinationService(
    WebSocketTransportService transportService,
    SessionProtocolService protocolService,
  ) => CommunicationCoordinationService(
    transportService: transportService,
    protocolService: protocolService,
  );

  // ── Backend seam (§spec:backend-seam) ───────────────────────────
  //
  // This module is the one place that names a backend, and it names one
  // only to build its driver: the two driver registrations and
  // [backendDrivers] below. Shared code reaches a backend through the
  // session its driver builds for the open link ([linkSessionHolder]). A
  // seam only some backends implement is an optional member of that
  // session, and the port registered for it here asks the session and
  // handles its absence.
  //
  // The connection, the communication repository, and the repositories
  // built on it are themselves built from the ports that delegate to a
  // session. A driver therefore looks each one up when a session part
  // first needs it, by which time the container holds it.

  @lazySingleton
  GrblHalDriver grblHalDriver(
    TransportService transportService,
    ProfileRepository profileRepository,
  ) => GrblHalDriver(
    transport: transportService,
    link: _lookUp<ConnectionStateProvider>,
    communication: _lookUp<CommunicationRepository>,
    settings: _lookUp<SettingsRepository>,
    userTasks: _lookUp<UserTasksRepository>,
    // grblHAL owns no remote file system: the Explorer browses the active
    // profile's local `programDirectory` (§spec:program-library).
    programDirectory: LocalProgramDirectorySource(
      profileRepository: profileRepository,
    ),
  );

  /// The bridge's request and reply control channel is the coordination
  /// service's: a request goes out through it, and the reply arrives on
  /// its frame stream.
  @lazySingleton
  LinuxCncDriver linuxCncDriver(TransportService transportService) =>
      LinuxCncDriver(
        transport: transportService,
        link: _lookUp<ConnectionStateProvider>,
        communication: _lookUp<CommunicationRepository>,
        sendFrame: (frame) =>
            _lookUp<CommunicationCoordinationService>().sendCommand(frame),
        incomingFrames: () =>
            _lookUp<CommunicationCoordinationService>().messageStream,
      );

  /// The one registry of backends, in routing order
  /// (§spec:backend-detection): the first strategy to identify the peer's
  /// opening message claims the connection.
  @lazySingleton
  ControllerBackendDrivers backendDrivers(
    GrblHalDriver grblHal,
    LinuxCncDriver linuxCnc,
  ) => ControllerBackendDrivers([grblHal, linuxCnc]);

  /// The one holder of the open link's probe and session
  /// (§spec:backend-detection). It is the transport's subscriber while a
  /// link is open, and every port the layers above the seam hold
  /// delegates to it.
  @lazySingleton
  LinkSessionHolder linkSessionHolder(
    ControllerBackendDrivers drivers,
    TransportService transportService,
  ) => LinkSessionHolder(drivers: drivers, transport: transportService);

  /// The port the connection opens and closes a link through. It names no
  /// backend above the seam.
  @lazySingleton
  LinkSessions linkSessions(LinkSessionHolder holder) => holder;

  /// The jog and start rules read the jog motion and the run's unanswered
  /// lines from the record that owns them (§spec:jogging): the open
  /// link's, where its backend keeps one.
  @lazySingleton
  LinkMotionRecord linkMotionRecord(LinkSessionHolder sessions) =>
      SessionLinkMotionRecord(sessions);

  /// The message plane of the open link's session at the command seam
  /// (§spec:backend-seam).
  @lazySingleton
  MessagePlane messagePlane(LinkSessionHolder sessions) =>
      SessionMessagePlane(sessions: sessions);

  /// One initializer per backend; the application starts the one matching
  /// the connection (§spec:backend-seam). Each starts the sequence of the
  /// connected link's session.
  @lazySingleton
  List<ControllerInitializer> controllerInitializers(
    ControllerBackendDrivers drivers,
    LinkSessionHolder sessions,
  ) => [
    for (final driver in drivers.all)
      SessionInitializer(driver.backend, sessions),
  ];

  /// The parser feeding the distributor: gives each controller message to
  /// the parser of the open link's session (§spec:backend-detection
  /// in-band identification).
  @lazySingleton
  BackendMessageParser backendMessageParser(LinkSessionHolder sessions) =>
      SessionMessageParser(sessions);

  // ── Logging ─────────────────────────────────────────────────────

  @lazySingleton
  LogBuffer logBuffer() => const LoggingServiceLogBuffer();

  // ── Model files ─────────────────────────────────────────────────

  /// Reads the bounds of the models the app bundles (§spec:model-bounds).
  @lazySingleton
  ModelBoundsReader modelBoundsReader() =>
      GltfModelBoundsReader(bundledModelFileLoader(rootBundle));

  // ── Repository implementations ───────────────────────────────────

  @lazySingleton
  CommunicationRepository communicationRepository(
    CommunicationCoordinationService coordinationService,
    ConnectionStateProvider connectionStateProvider,
    MessagePlane messagePlane,
    LinkSessionHolder sessions,
  ) => CommunicationRepositoryImpl(
    coordinationService: coordinationService,
    connectionStateProvider: connectionStateProvider,
    messagePlane: messagePlane,
    sessions: sessions,
  );

  @lazySingleton
  AppPreferencesRepository appPreferencesRepository() =>
      SharedPreferencesAppPreferencesRepository();

  @lazySingleton
  BuildInfoCacheRepository buildInfoCacheRepository() =>
      SharedPreferencesBuildInfoCacheRepository();

  @lazySingleton
  UserTasksRepository userTasksRepository() => UserTasksRepositoryImpl();

  @lazySingleton
  ProfileRepository profileRepository() => ProfileRepositoryImpl();

  @lazySingleton
  PerformanceRepository performanceRepository() => PerformanceRepositoryImpl();

  @lazySingleton
  FileRepository fileRepository() => FileRepositoryImpl();

  @lazySingleton
  MovementRepository movementRepository(
    CommunicationRepository communicationRepository,
  ) => MovementRepositoryImpl(communicationRepository);

  @lazySingleton
  GCodeProcessorRepository gCodeProcessorRepository(
    GCodeProcessingService gCodeProcessingService,
  ) => GCodeProcessorRepositoryImpl(gCodeProcessingService);

  /// The code tables the open link's controller reports of itself, where
  /// its backend reports any.
  @lazySingleton
  AlarmErrorMetadataRepository alarmErrorMetadataRepository(
    LinkSessionHolder sessions,
  ) => SessionAlarmErrorMetadataRepository(sessions);

  @lazySingleton
  SettingsRepository settingsRepository(
    CommunicationRepository communicationRepository,
    MessageDistributor messageDistributor,
    ConnectionStateProvider connectionStateProvider,
  ) => SettingsRepositoryImpl(
    communicationRepository,
    messageDistributor,
    link: connectionStateProvider,
  );

  // ── Domain service implementations ──────────────────────────────

  @lazySingleton
  OverrideService overrideService(
    CommunicationRepository communicationRepository,
    MessageDistributor messageDistributor,
    ConnectionStateProvider connectionStateProvider,
  ) => OverrideServiceImpl(
    communicationRepository: communicationRepository,
    link: connectionStateProvider,
    messageDistributor: messageDistributor,
  );

  /// Controller-interpreter validation by the open link's session, where
  /// its controller has an interpreter
  /// (§spec:controller-interpreter-validation).
  @lazySingleton
  InterpreterValidationService interpreterValidationService(
    LinkSessionHolder sessions,
  ) => SessionInterpreterValidationService(sessions);

  /// Backend-neutral live introspection for the Pins & Signals section
  /// (§spec:live-introspection, §road:grblhal-pin-fill). Asks the
  /// connected link's session. The section drives this at a slow rate
  /// and only while visible, off the display-rate status stream.
  @lazySingleton
  HalIntrospectionService halIntrospectionService(LinkSessionHolder sessions) =>
      SessionHalIntrospectionService(sessions: sessions);

  // ── Command streaming ────────────────────────────────────────────

  /// The sender of the open link's session, where its controller is fed
  /// its program (§spec:program-execution).
  @lazySingleton
  CommandStreamingServiceFactory commandStreamingServiceFactory(
    LinkSessionHolder sessions,
  ) => SessionCommandStreamingServiceFactory(sessions);

  /// Check-mode validation by the open link's session, where its
  /// controller has a check mode
  /// (§spec:controller-interpreter-validation).
  @lazySingleton
  CheckModeValidationService checkModeValidationService(
    LinkSessionHolder sessions,
  ) => SessionCheckModeValidationService(sessions);

  // ── Program upload data-plane (§spec:linuxcnc-program-execution) ───────────────────────────

  /// Program upload by the open link's session, where its controller
  /// stores programs.
  @lazySingleton
  ProgramUploadClient programUploadClient(LinkSessionHolder sessions) =>
      SessionProgramUploadClient(sessions);

  // ── Program directory source (§spec:program-library, §spec:backend-seam) ──

  /// The program directory of the connected link's session. The Explorer
  /// holds one source; the backend is invisible above this seam.
  @lazySingleton
  ProgramDirectorySource programDirectorySource(LinkSessionHolder sessions) =>
      SessionProgramDirectorySource(sessions: sessions);
}

/// Looks [T] up in the container at the call, for a dependency that is
/// built from the caller's own parts.
T _lookUp<T extends Object>() => GetIt.instance<T>();
