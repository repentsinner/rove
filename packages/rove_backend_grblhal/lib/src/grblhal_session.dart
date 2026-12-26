import 'dart:async';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart'
    show GrblMessageParser, GrblRealtimeReportParser;

import 'character_counting_streaming_service.dart';
import 'check_mode_streaming_service.dart';
import 'grbl_message_plane.dart';
import 'grbl_origin_router.dart';
import 'grbl_protocol_service.dart';
import 'grblhal_alarm_error_metadata_repository.dart';
import 'grblhal_backend_parser.dart';
import 'grblhal_command_translator.dart';
import 'grblhal_handshake.dart';
import 'grblhal_initializer.dart';
import 'grblhal_introspection_service.dart';
import 'grblhal_link_traits.dart';

/// grblHAL's objects for one link (§spec:backend-detection).
///
/// The shared services a part depends on are built from the ports that
/// delegate to this session, so the session takes them as lookups and
/// builds each such part when it is first read.
final class GrblHalSession implements BackendSession {
  /// [transport] is the link the handshake writes its probe on. [link],
  /// [communication], [settings] and [userTasks] return services that
  /// outlive the link, and each is called when a part that needs it is
  /// first read. [programDirectory] is where this controller's programs
  /// are.
  GrblHalSession({
    required TransportService transport,
    required ConnectionStateProvider Function() link,
    required CommunicationRepository Function() communication,
    required SettingsRepository Function() settings,
    required UserTasksRepository Function() userTasks,
    required this.programDirectory,
  }) : _transport = transport,
       _link = link,
       _communication = communication,
       _settings = settings,
       _userTasks = userTasks,
       originRouter = GrblOriginRouter(
         openLinkGeneration: () => link().openLinkGeneration,
       );

  final TransportService _transport;
  final ConnectionStateProvider Function() _link;
  final CommunicationRepository Function() _communication;
  final SettingsRepository Function() _settings;
  final UserTasksRepository Function() _userTasks;

  /// The record of what was sent on this link
  /// (§spec:grblhal-message-routing). The message plane, the handshake,
  /// and the senders share this one record, so a reply is attributed by
  /// the same in-flight queue whoever sent its line.
  final GrblOriginRouter originRouter;

  GrblHalBackendParser? _messageParser;
  GrblHalInitializer? _initializer;
  GrblHalIntrospectionService? _introspection;
  GrblHalAlarmErrorMetadataRepository? _alarmErrorMetadata;

  @override
  ControllerBackend get backend => ControllerBackend.grblHal;

  @override
  final GrblProtocolService protocolService = GrblProtocolService();

  @override
  late final GrblMessagePlane messagePlane = GrblMessagePlane(originRouter);

  /// Owns the console stream it contributes to, including its `$EE` error
  /// enrichment (§spec:mdi-console), and the alarm code the controller
  /// last reported.
  @override
  BackendMessageParser get messageParser =>
      _messageParser ??= GrblHalBackendParser(
        GrblMessageParser(GrblRealtimeReportParser()),
        alarmErrorMetadata,
        link: _link(),
        pendantMode: () => originRouter.pendantMode,
      );

  @override
  BackendCommandTranslator get commandTranslator =>
      const GrblCommandTranslator();

  @override
  BackendLinkTraits get linkTraits => const GrblLinkTraits();

  @override
  ControllerInitializer get initializer => _initializer ??= GrblHalInitializer(
    userTasksRepository: _userTasks(),
    communicationRepository: _communication(),
    settingsRepository: _settings(),
    alarmErrorRepository: alarmErrorMetadata,
    messageParser: GrblMessageParser(GrblRealtimeReportParser()),
  );

  /// Fills the signal model from the status report's triggered-input
  /// field (§road:grblhal-pin-fill).
  @override
  HalIntrospectionService get introspection =>
      _introspection ??= GrblHalIntrospectionService(
        link: _link(),
        messageStream: _communication().messageStream,
        send: _communication().sendCommand,
      );

  @override
  final ProgramDirectorySource programDirectory;

  // ── What a sender-paced controller supplies ────────────────────────

  /// The jog motion and the run's unanswered lines, read from the record
  /// that owns them (§spec:jogging).
  @override
  LinkMotionRecord get linkMotionRecord => originRouter;

  /// The alarm and error descriptions the controller reports about
  /// itself. The parser and the initializer read the same tables.
  @override
  AlarmErrorMetadataRepository get alarmErrorMetadata => _alarmErrorMetadata ??=
      GrblHalAlarmErrorMetadataRepository(_communication(), link: _link());

  /// Streams a program through [originRouter]'s record of outbound lines,
  /// so the run shares the link with every other subsystem's lines
  /// (§spec:program-execution).
  @override
  late final CommandStreamingServiceFactory commandStreaming =
      CharacterCountingStreamingServiceFactory(
        communicationRepository: _communication(),
        lineRecord: originRouter,
      );

  /// Check-mode validation (§spec:controller-interpreter-validation). It
  /// streams through the record of outbound lines, as a run does, and
  /// reads the replies after the message plane has attributed them. A
  /// validation is keyed by the record's epoch, which the end of this
  /// session advances, so it ends with the link it started on.
  @override
  late final CheckModeValidationService checkModeValidation =
      CheckModeStreamingService(
        communicationRepository: _communication(),
        messageStream: _communication().messageStream,
        lineRecord: originRouter,
      );

  /// grblHAL has no interpreter apart from its parser, which check mode
  /// exercises.
  @override
  InterpreterValidationService? get interpreterValidation => null;

  /// grblHAL holds no program: the app feeds it line by line.
  @override
  ProgramUploadClient? get programUpload => null;

  /// The handshake's `$I` probe is recorded in the origin record, so its
  /// reply is attributed as every other line's is.
  @override
  Future<BackendHandshakeResult> performHandshake({
    required Duration timeout,
  }) => GrblHalHandshake(
    transportService: _transport,
    protocolService: protocolService,
    originSink: originRouter,
  ).perform(protocolService.messageStream, timeout: timeout);

  @override
  String? deviceInfoFrom(String message) =>
      GrblHalHandshake.deviceInfoFrom(message);

  /// The lines in flight are discarded with the link: their replies will
  /// never arrive. Discarding them starts a new epoch of the record,
  /// which ends a run or a validation that was feeding through it.
  @override
  void dispose() {
    protocolService.dispose();
    messagePlane.reset();
    _messageParser?.dispose();
    unawaited(_introspection?.dispose());
    unawaited(_alarmErrorMetadata?.dispose());
  }
}
