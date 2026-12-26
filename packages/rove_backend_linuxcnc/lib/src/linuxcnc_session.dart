import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';

import 'bridge_hal_introspection_service.dart';
import 'bridge_interpreter_validation_service.dart';
import 'http_program_directory_source.dart';
import 'http_program_upload_client.dart';
import 'linuxcnc_backend_parser.dart';
import 'linuxcnc_command_translator.dart';
import 'linuxcnc_handshake.dart';
import 'linuxcnc_initializer.dart';
import 'linuxcnc_link_traits.dart';
import 'linuxcnc_message_plane.dart';
import 'linuxcnc_protocol_service.dart';

/// LinuxCNC's objects for one link (§spec:backend-detection).
///
/// The shared services a part depends on are built from the ports that
/// delegate to this session, so the session takes them as lookups and
/// builds each such part when it is first read.
final class LinuxCncSession implements BackendSession {
  /// [transport] is the link the handshake writes its requests on.
  /// [link] and [communication] return services that outlive the link,
  /// and each is called when a part that needs it is first read.
  /// [sendFrame] sends one frame on the bridge's control channel, and
  /// [incomingFrames] returns the frames that arrive on it. [httpGet]
  /// and [httpPut] reach the bridge's HTTP data-plane
  /// (§spec:linuxcnc-program-execution).
  LinuxCncSession({
    required TransportService transport,
    required ConnectionStateProvider Function() link,
    required CommunicationRepository Function() communication,
    required void Function(String frame) sendFrame,
    required Stream<String> Function() incomingFrames,
    required HttpGet httpGet,
    required HttpPut httpPut,
  }) : _transport = transport,
       _link = link,
       _communication = communication,
       _sendFrame = sendFrame,
       _incomingFrames = incomingFrames,
       _httpGet = httpGet,
       _httpPut = httpPut;

  final TransportService _transport;
  final ConnectionStateProvider Function() _link;
  final CommunicationRepository Function() _communication;
  final void Function(String frame) _sendFrame;
  final Stream<String> Function() _incomingFrames;
  final HttpGet _httpGet;
  final HttpPut _httpPut;

  LinuxCncBackendParser? _messageParser;

  @override
  ControllerBackend get backend => ControllerBackend.linuxCnc;

  @override
  final ProtocolService protocolService = LinuxCncProtocolService();

  @override
  late final MessagePlane messagePlane = LinuxCncMessagePlane(
    openLinkGeneration: () => _link().openLinkGeneration,
  );

  @override
  BackendMessageParser get messageParser =>
      _messageParser ??= LinuxCncBackendParser(link: _link());

  @override
  BackendCommandTranslator get commandTranslator =>
      const LinuxCncCommandTranslator();

  @override
  BackendLinkTraits get linkTraits => const LinuxCncLinkTraits();

  @override
  ControllerInitializer get initializer => const LinuxCncInitializer();

  /// Enumerates over the bridge's `hal_introspect` request and reply.
  @override
  late final HalIntrospectionService introspection =
      BridgeHalIntrospectionService(
        send: _sendFrame,
        incomingFrames: _incomingFrames(),
      );

  /// Lists and fetches over the bridge's HTTP data-plane.
  @override
  late final ProgramDirectorySource programDirectory =
      HttpProgramDirectorySource(
        communicationRepository: _communication(),
        httpGet: _httpGet,
      );

  // ── What a controller-paced controller supplies ────────────────────

  /// Validation by the controller's own interpreter, over the bridge's
  /// `validate` command (§spec:controller-interpreter-validation).
  @override
  late final InterpreterValidationService interpreterValidation =
      BridgeInterpreterValidationService(
        send: _sendFrame,
        incomingFrames: _incomingFrames(),
        link: _link(),
      );

  /// Uploads a program to the controller, which runs it from its own
  /// file system (§spec:linuxcnc-program-execution).
  @override
  late final ProgramUploadClient programUpload = HttpProgramUploadClient(
    communicationRepository: _communication(),
    httpPut: _httpPut,
  );

  /// The bridge answers each request in its own frame, so the link keeps
  /// no record of unanswered lines.
  @override
  LinkMotionRecord? get linkMotionRecord => null;

  /// The bridge reports each error as text, so it has no table of codes
  /// to ask for.
  @override
  AlarmErrorMetadataRepository? get alarmErrorMetadata => null;

  /// LinuxCNC holds and paces its own program, so no sender feeds it.
  @override
  CommandStreamingServiceFactory? get commandStreaming => null;

  /// LinuxCNC validates with its interpreter, and has no check mode.
  @override
  CheckModeValidationService? get checkModeValidation => null;

  @override
  Future<BackendHandshakeResult> performHandshake({
    required Duration timeout,
  }) => LinuxCncHandshake(
    transportService: _transport,
  ).perform(protocolService.messageStream, timeout: timeout);

  @override
  String? deviceInfoFrom(String message) =>
      LinuxCncHandshake.deviceInfoFrom(message);

  @override
  void dispose() {
    protocolService.dispose();
    _messageParser?.dispose();
  }
}
