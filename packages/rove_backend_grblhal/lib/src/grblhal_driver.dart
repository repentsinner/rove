import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';

import 'grbl_protocol_service.dart';
import 'grblhal_fingerprint.dart';
import 'grblhal_handshake.dart';
import 'grblhal_session.dart';

/// grblHAL's driver (§spec:backend-seam): what the app holds of grblHAL
/// before a link exists, and the builder of grblHAL's session for a link.
///
/// The shared services a part depends on are themselves built from the
/// ports that delegate to a session, so the driver takes them as lookups
/// and calls each when a part that needs it is first read.
final class GrblHalDriver implements ControllerBackendDriver {
  /// [link], [communication], [settings] and [userTasks] return shared
  /// services that exist only after the ports they are built from, so
  /// each is called when a part that needs it is first read.
  ///
  /// [programDirectory] is where this controller's programs are: grblHAL
  /// owns no file system the app can reach, so the app supplies a source
  /// of its own.
  GrblHalDriver({
    required TransportService transport,
    required ConnectionStateProvider Function() link,
    required CommunicationRepository Function() communication,
    required SettingsRepository Function() settings,
    required UserTasksRepository Function() userTasks,
    required ProgramDirectorySource programDirectory,
  }) : _transport = transport,
       _link = link,
       _communication = communication,
       _settings = settings,
       _userTasks = userTasks,
       _programDirectory = programDirectory;

  final TransportService _transport;
  final ConnectionStateProvider Function() _link;
  final CommunicationRepository Function() _communication;
  final SettingsRepository Function() _settings;
  final UserTasksRepository Function() _userTasks;
  final ProgramDirectorySource _programDirectory;

  @override
  ControllerBackend get backend => ControllerBackend.grblHal;

  /// grblHAL sends its banner only after a reset, so a controller that
  /// is already running stays silent. A real-time complete-report request
  /// makes it answer with a status report, which identifies it. The
  /// LinuxCNC bridge ignores binary frames.
  @override
  BackendWireCommand get identificationPrompt =>
      const BinaryWireCommand([GrblHalHandshake.completeReportRequest]);

  @override
  BackendFingerprint fingerprint() => GrblHalFingerprint();

  @override
  int get statusPollingIntervalMs =>
      GrblProtocolService.defaultPollingIntervalMsValue;

  @override
  GrblHalSession openSession() => GrblHalSession(
    transport: _transport,
    link: _link,
    communication: _communication,
    settings: _settings,
    userTasks: _userTasks,
    programDirectory: _programDirectory,
  );
}
