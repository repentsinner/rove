import '../entities/connection_state.dart';
import '../repositories/alarm_error_metadata_repository.dart';
import 'backend_command_translator.dart';
import 'backend_handshake.dart';
import 'backend_link_traits.dart';
import 'backend_message_parser.dart';
import 'check_mode_validation_service.dart';
import 'command_streaming_service.dart';
import 'controller_initializer.dart';
import 'hal_introspection_service.dart';
import 'interpreter_validation_service.dart';
import 'link_motion_record.dart';
import 'message_plane.dart';
import 'program_directory_source.dart';
import 'program_upload_client.dart';
import 'protocol_service.dart';

/// One backend's objects for one link (§spec:backend-detection).
///
/// A session holds every object of its backend whose state belongs to one
/// link. Its driver builds it for a link its backend identified, the
/// session completes the handshake, and shared code disposes it when that
/// link closes, so the next link's session starts with nothing of this
/// one's. Shared code reaches a backend only through the session
/// of the open link (§spec:backend-seam).
///
/// A seam every backend implements is a member a session always has. A
/// seam only some backends implement is an optional member, null in the
/// session of a backend without it, so code that needs it asks the open
/// link's session and handles its absence. It cannot reach another
/// backend's implementation on this link.
abstract interface class BackendSession {
  /// The backend this session serves.
  ControllerBackend get backend;

  /// Frames the link's inbound and outbound traffic. Shared code is the
  /// transport's one subscriber and feeds the framer.
  ProtocolService get protocolService;

  /// Types and attributes each message that crosses the command seam.
  MessagePlane get messagePlane;

  /// Maps this backend's messages to domain updates.
  BackendMessageParser get messageParser;

  /// Turns domain commands into this backend's wire form.
  BackendCommandTranslator get commandTranslator;

  /// What shared code asks about this backend's link.
  BackendLinkTraits get linkTraits;

  /// Brings the connected controller to an operable state.
  ControllerInitializer get initializer;

  /// Enumerates the controller's live signals (§spec:live-introspection).
  HalIntrospectionService get introspection;

  /// Lists and reads the controller's programs (§spec:program-library).
  ProgramDirectorySource get programDirectory;

  // ── Optional members: seams only some backends implement ──────────

  /// What the link's record of unanswered lines knows of the motion a jog
  /// and a run put on the controller (§spec:jogging), or null for a
  /// backend that keeps no such record.
  LinkMotionRecord? get linkMotionRecord;

  /// The controller's own descriptions of its alarm and error codes, or
  /// null for a controller that reports none.
  AlarmErrorMetadataRepository? get alarmErrorMetadata;

  /// Builds the service that feeds a program to the controller line by
  /// line (§spec:program-execution), or null for a controller that holds
  /// and paces its own program.
  CommandStreamingServiceFactory? get commandStreaming;

  /// Validates a program by streaming it through the controller's check
  /// mode (§spec:controller-interpreter-validation), or null for a
  /// controller without one.
  CheckModeValidationService? get checkModeValidation;

  /// Validates a resident program through the controller's own
  /// interpreter (§spec:controller-interpreter-validation), or null for a
  /// controller without one.
  InterpreterValidationService? get interpreterValidation;

  /// Uploads a program to the controller, which runs it from its own
  /// file system (§spec:linuxcnc-program-execution), or null for a
  /// controller that is fed its program.
  ProgramUploadClient? get programUpload;

  /// Completes this backend's handshake on the link
  /// (§spec:backend-detection).
  ///
  /// The session's framer carries the identifying message and every
  /// message after it, and the handshake listens to it before this
  /// returns, so it misses none of them. Resolves to
  /// [BackendHandshakeFailed] if the handshake does not complete within
  /// [timeout], or the session is disposed first.
  Future<BackendHandshakeResult> performHandshake({required Duration timeout});

  /// The device identity [message] carries, for a controller that
  /// reports it after its handshake, or null if [message] carries none.
  String? deviceInfoFrom(String message);

  /// Ends the session: releases what its objects hold and discards what
  /// they know of the link. The session is not used afterwards.
  void dispose();
}
