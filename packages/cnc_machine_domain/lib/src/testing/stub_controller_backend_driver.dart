import 'dart:async';

import '../entities/connection_state.dart';
import '../entities/machine_status.dart';
import '../repositories/alarm_error_metadata_repository.dart';
import '../services/backend_command_translator.dart';
import '../services/backend_fingerprint.dart';
import '../services/backend_handshake.dart';
import '../services/backend_link_traits.dart';
import '../services/backend_message_parser.dart';
import '../services/backend_session.dart';
import '../services/check_mode_validation_service.dart';
import '../services/command_streaming_service.dart';
import '../services/controller_backend_driver.dart';
import '../services/controller_initializer.dart';
import '../services/hal_introspection_service.dart';
import '../services/interpreter_validation_service.dart';
import '../services/link_motion_record.dart';
import '../services/message_plane.dart';
import '../services/program_directory_source.dart';
import '../services/program_upload_client.dart';
import '../services/protocol_service.dart';

/// A driver a test assembles from the parts it exercises.
///
/// Each session it builds is a [StubBackendSession] over the parts the
/// test gave. Reading a part the test did not give throws, so a test that
/// routes to a part it left out fails at the read.
class StubControllerBackendDriver implements ControllerBackendDriver {
  /// [identifies] says whether a frame is this backend's identifying
  /// message. It defaults to none, so the stub never takes a link.
  /// [handshake] completes the handshake of each session the driver
  /// builds, and defaults to one that connects at once, idle.
  StubControllerBackendDriver(
    this.backend, {
    this.identificationPrompt,
    bool Function(String frame)? identifies,
    this.statusPollingIntervalMs = defaultStatusPollingIntervalMs,
    Future<BackendHandshakeResult> Function(Duration timeout)? handshake,
    String? Function(String message)? deviceInfoFrom,
    ProtocolService? protocolService,
    MessagePlane? messagePlane,
    BackendMessageParser? messageParser,
    BackendCommandTranslator? commandTranslator,
    BackendLinkTraits? linkTraits,
    ControllerInitializer? initializer,
    HalIntrospectionService? introspection,
    ProgramDirectorySource? programDirectory,
    this.linkMotionRecord,
    this.alarmErrorMetadata,
    this.commandStreaming,
    this.checkModeValidation,
    this.interpreterValidation,
    this.programUpload,
  }) : _identifies = identifies ?? _identifiesNothing,
       _handshake = handshake,
       _deviceInfoFrom = deviceInfoFrom,
       _protocolService = protocolService,
       _messagePlane = messagePlane,
       _messageParser = messageParser,
       _commandTranslator = commandTranslator,
       _linkTraits = linkTraits,
       _initializer = initializer,
       _introspection = introspection,
       _programDirectory = programDirectory;

  /// The interval a stub polls at when a test names none.
  static const int defaultStatusPollingIntervalMs = 8;

  static bool _identifiesNothing(String frame) => false;

  @override
  final ControllerBackend backend;

  @override
  final BackendWireCommand? identificationPrompt;

  @override
  final int statusPollingIntervalMs;

  final bool Function(String frame) _identifies;
  final Future<BackendHandshakeResult> Function(Duration timeout)? _handshake;
  final String? Function(String message)? _deviceInfoFrom;
  final ProtocolService? _protocolService;
  final MessagePlane? _messagePlane;
  final BackendMessageParser? _messageParser;
  final BackendCommandTranslator? _commandTranslator;
  final BackendLinkTraits? _linkTraits;
  final ControllerInitializer? _initializer;
  final HalIntrospectionService? _introspection;
  final ProgramDirectorySource? _programDirectory;

  /// The optional members each session this driver builds has. One the
  /// test left out is absent from the session, as it is from the session
  /// of a backend without that seam.
  final LinkMotionRecord? linkMotionRecord;
  final AlarmErrorMetadataRepository? alarmErrorMetadata;
  final CommandStreamingServiceFactory? commandStreaming;
  final CheckModeValidationService? checkModeValidation;
  final InterpreterValidationService? interpreterValidation;
  final ProgramUploadClient? programUpload;

  /// Every session this driver built, in the order it built them.
  final List<StubBackendSession> sessions = [];

  /// Every frame a fingerprint of this driver read, in order, over all
  /// the fingerprints it built.
  final List<String> fingerprinted = [];

  /// How many fingerprints this driver built.
  int fingerprints = 0;

  /// A fingerprint that identifies the frames [identifies] accepts, and
  /// carries the identifying frame as it came.
  @override
  BackendFingerprint fingerprint() {
    fingerprints++;

    return _StubFingerprint((frame) {
      fingerprinted.add(frame);
      return _identifies(frame);
    });
  }

  @override
  StubBackendSession openSession() {
    final session = StubBackendSession(
      backend,
      handshake: _handshake,
      deviceInfoFrom: _deviceInfoFrom,
      protocolService: _protocolService,
      messagePlane: _messagePlane,
      messageParser: _messageParser,
      commandTranslator: _commandTranslator,
      linkTraits: _linkTraits,
      initializer: _initializer,
      introspection: _introspection,
      programDirectory: _programDirectory,
      linkMotionRecord: linkMotionRecord,
      alarmErrorMetadata: alarmErrorMetadata,
      commandStreaming: commandStreaming,
      checkModeValidation: checkModeValidation,
      interpreterValidation: interpreterValidation,
      programUpload: programUpload,
    );
    sessions.add(session);

    return session;
  }
}

final class _StubFingerprint implements BackendFingerprint {
  const _StubFingerprint(this._identifies);

  final bool Function(String frame) _identifies;

  @override
  BackendIdentification? read(String frame) =>
      _identifies(frame) ? BackendIdentification(carried: frame) : null;
}

/// A session over the parts a test gave its [StubControllerBackendDriver].
/// It disposes none of them, so one part can serve several sessions.
///
/// Its framer, when the test gave none, passes each frame through as one
/// message.
class StubBackendSession implements BackendSession {
  StubBackendSession(
    this.backend, {
    Future<BackendHandshakeResult> Function(Duration timeout)? handshake,
    String? Function(String message)? deviceInfoFrom,
    ProtocolService? protocolService,
    MessagePlane? messagePlane,
    BackendMessageParser? messageParser,
    BackendCommandTranslator? commandTranslator,
    BackendLinkTraits? linkTraits,
    ControllerInitializer? initializer,
    HalIntrospectionService? introspection,
    ProgramDirectorySource? programDirectory,
    this.linkMotionRecord,
    this.alarmErrorMetadata,
    this.commandStreaming,
    this.checkModeValidation,
    this.interpreterValidation,
    this.programUpload,
  }) : _handshake = handshake,
       _deviceInfoFrom = deviceInfoFrom,
       _ownsFramer = protocolService == null,
       protocolService = protocolService ?? PassThroughFramer(),
       _messagePlane = messagePlane,
       _messageParser = messageParser,
       _commandTranslator = commandTranslator,
       _linkTraits = linkTraits,
       _initializer = initializer,
       _introspection = introspection,
       _programDirectory = programDirectory;

  @override
  final ControllerBackend backend;

  final Future<BackendHandshakeResult> Function(Duration timeout)? _handshake;
  final String? Function(String message)? _deviceInfoFrom;
  final MessagePlane? _messagePlane;
  final BackendMessageParser? _messageParser;
  final BackendCommandTranslator? _commandTranslator;
  final BackendLinkTraits? _linkTraits;
  final ControllerInitializer? _initializer;
  final HalIntrospectionService? _introspection;
  final ProgramDirectorySource? _programDirectory;

  @override
  final LinkMotionRecord? linkMotionRecord;

  @override
  final AlarmErrorMetadataRepository? alarmErrorMetadata;

  @override
  final CommandStreamingServiceFactory? commandStreaming;

  @override
  final CheckModeValidationService? checkModeValidation;

  @override
  final InterpreterValidationService? interpreterValidation;

  @override
  final ProgramUploadClient? programUpload;

  /// Whether the framer is this session's own, to end with it.
  final bool _ownsFramer;

  /// Whether [dispose] has been called.
  bool disposed = false;

  /// The timeout of each handshake this session was asked for.
  final List<Duration> handshakes = [];

  @override
  final ProtocolService protocolService;

  @override
  MessagePlane get messagePlane =>
      _given(_messagePlane, backend, 'messagePlane');

  @override
  BackendMessageParser get messageParser =>
      _given(_messageParser, backend, 'messageParser');

  @override
  BackendCommandTranslator get commandTranslator =>
      _given(_commandTranslator, backend, 'commandTranslator');

  @override
  BackendLinkTraits get linkTraits =>
      _given(_linkTraits, backend, 'linkTraits');

  @override
  ControllerInitializer get initializer =>
      _given(_initializer, backend, 'initializer');

  @override
  HalIntrospectionService get introspection =>
      _given(_introspection, backend, 'introspection');

  @override
  ProgramDirectorySource get programDirectory =>
      _given(_programDirectory, backend, 'programDirectory');

  @override
  Future<BackendHandshakeResult> performHandshake({required Duration timeout}) {
    handshakes.add(timeout);

    return _handshake?.call(timeout) ??
        Future.value(
          const BackendHandshakeConnected(
            MachineStatus.idle,
            commandAccessVerified: true,
          ),
        );
  }

  @override
  String? deviceInfoFrom(String message) => _deviceInfoFrom?.call(message);

  @override
  void dispose() {
    disposed = true;
    if (_ownsFramer) protocolService.dispose();
  }
}

/// A framer that hands each frame up as one message, and frames a command
/// as it came.
class PassThroughFramer implements ProtocolService {
  final StreamController<String> _messages = StreamController<String>.broadcast(
    sync: true,
  );

  /// Every frame the framer was given.
  final List<String> received = [];

  @override
  Stream<String> get messageStream => _messages.stream;

  @override
  int get defaultPollingIntervalMs =>
      StubControllerBackendDriver.defaultStatusPollingIntervalMs;

  @override
  String? processRawMessage(String rawMessage) {
    received.add(rawMessage);
    _messages.add(rawMessage);

    return null;
  }

  @override
  String formatCommand(String command) => command;

  @override
  List<int> formatRawBytesCommand(List<int> bytes) => bytes;

  @override
  void start() {}

  @override
  void stop() {}

  @override
  void reset() {}

  @override
  void dispose() => unawaited(_messages.close());
}

T _given<T extends Object>(T? part, ControllerBackend backend, String name) =>
    part ?? (throw StateError('the test gave ${backend.name} no $name'));
