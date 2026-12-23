import 'dart:async';
import 'dart:collection';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';

import 'link_session_holder.dart';

/// Carries one stream of the open link's session on a stream that
/// outlives every link.
///
/// A consumer above the seam subscribes once, for the life of the app. A
/// session's stream ends with its link, so this follows each session's
/// stream as the session opens, and lets go of it a turn after the
/// session closes, when what the session wrote on its way out has
/// arrived.
class _FollowedStream<T> {
  _FollowedStream(
    LinkSessionHolder sessions,
    Stream<T>? Function(BackendSession session) of,
  ) {
    sessions
      ..onOpened((session) {
        final stream = of(session);
        if (stream != null) {
          _following[session] = stream.listen(_controller.add);
        }
      })
      ..onClosing((session) {
        final ending = _following.remove(session);
        if (ending != null) scheduleMicrotask(ending.cancel);
      });
  }

  /// Synchronous, so a listener hears an event in the turn the session
  /// wrote it, and reads the session as it stood then. It lives as long
  /// as the app, as the consumers that listen to it do.
  // ignore: close_sinks
  final StreamController<T> _controller = StreamController<T>.broadcast(
    sync: true,
  );
  final Map<BackendSession, StreamSubscription<T>> _following = {};

  Stream<T> get stream => _controller.stream;
}

/// The link motion record the app holds for the life of the app
/// (§spec:backend-seam). It reads the record of the open link's session.
///
/// A session whose backend keeps no such record, and a closed link, read
/// as a link that carries no line and shows no rest: no jog is in motion,
/// no run line is unanswered, and no rest is confirmed.
class SessionLinkMotionRecord implements LinkMotionRecord {
  SessionLinkMotionRecord(this._sessions)
    : _jogInMotionChanges = _FollowedStream(
        _sessions,
        (session) => session.linkMotionRecord?.jogInMotionChanges,
      ),
      _runLinesAnswered = _FollowedStream(
        _sessions,
        (session) => session.linkMotionRecord?.runLinesAnswered,
      ),
      _restConfirmations = _FollowedStream(
        _sessions,
        (session) => session.linkMotionRecord?.restConfirmations,
      );

  final LinkSessionHolder _sessions;
  final _FollowedStream<bool> _jogInMotionChanges;
  final _FollowedStream<void> _runLinesAnswered;
  final _FollowedStream<void> _restConfirmations;

  LinkMotionRecord? get _record => _sessions.session?.linkMotionRecord;

  @override
  bool get jogInMotion => _record?.jogInMotion ?? false;

  @override
  Stream<bool> get jogInMotionChanges => _jogInMotionChanges.stream;

  @override
  int get unansweredRunLines => _record?.unansweredRunLines ?? 0;

  @override
  Stream<void> get runLinesAnswered => _runLinesAnswered.stream;

  @override
  bool get restConfirmed => _record?.restConfirmed ?? false;

  @override
  Stream<void> get restConfirmations => _restConfirmations.stream;
}

/// The alarm and error metadata the app holds for the life of the app
/// (§spec:backend-seam). It reads the tables of the open link's session.
///
/// The tables are the controller's on one link. A session whose backend
/// reports none, and a closed link, read as empty tables that are not
/// loaded, and a request for them asks no one and succeeds.
class SessionAlarmErrorMetadataRepository
    implements AlarmErrorMetadataRepository {
  SessionAlarmErrorMetadataRepository(this._sessions)
    : _alarmMetadata = _FollowedStream(
        _sessions,
        (session) => session.alarmErrorMetadata?.alarmMetadataStream,
      ),
      _errorMetadata = _FollowedStream(
        _sessions,
        (session) => session.alarmErrorMetadata?.errorMetadataStream,
      );

  final LinkSessionHolder _sessions;
  final _FollowedStream<Map<int, MachineAlarm>> _alarmMetadata;
  final _FollowedStream<Map<int, MachineError>> _errorMetadata;

  AlarmErrorMetadataRepository? get _tables =>
      _sessions.session?.alarmErrorMetadata;

  @override
  Future<Result<void, String>> requestAlarmMetadata() async =>
      await _tables?.requestAlarmMetadata() ?? const Result.success(null);

  @override
  Future<Result<void, String>> requestErrorMetadata() async =>
      await _tables?.requestErrorMetadata() ?? const Result.success(null);

  @override
  Map<int, MachineAlarm> get alarmMetadata =>
      _tables?.alarmMetadata ?? UnmodifiableMapView(const {});

  @override
  Map<int, MachineError> get errorMetadata =>
      _tables?.errorMetadata ?? UnmodifiableMapView(const {});

  @override
  Stream<Map<int, MachineAlarm>> get alarmMetadataStream =>
      _alarmMetadata.stream;

  @override
  Stream<Map<int, MachineError>> get errorMetadataStream =>
      _errorMetadata.stream;

  @override
  bool get isAlarmMetadataLoaded => _tables?.isAlarmMetadataLoaded ?? false;

  @override
  bool get isErrorMetadataLoaded => _tables?.isErrorMetadataLoaded ?? false;

  @override
  String? get errorMessage => _tables?.errorMessage;
}

/// The sender the app holds for the life of the app (§spec:backend-seam,
/// §spec:program-execution). It builds each run's streaming service from
/// the factory of the open link's session.
class SessionCommandStreamingServiceFactory
    implements CommandStreamingServiceFactory {
  const SessionCommandStreamingServiceFactory(this._sessions);

  final LinkSessionHolder _sessions;

  /// Null when the open link's session supplies no sender, because its
  /// controller paces its own program, and when no link is open.
  @override
  CommandStreamingService? create({
    Stream<({int plannerBlocksAvailable, int rxBytesAvailable})>?
    bufferStatusStream,
    int? plannerBlockCapacity,
  }) => _sessions.session?.commandStreaming?.create(
    bufferStatusStream: bufferStatusStream,
    plannerBlockCapacity: plannerBlockCapacity,
  );
}

/// The check-mode validation the app holds for the life of the app
/// (§spec:backend-seam, §spec:controller-interpreter-validation). It
/// validates through the service of the open link's session.
class SessionCheckModeValidationService implements CheckModeValidationService {
  const SessionCheckModeValidationService(this._sessions);

  final LinkSessionHolder _sessions;

  /// Abandoned at once when the open link's session supplies no
  /// check-mode validation, and when no link is open: there is no
  /// controller to stream the program to.
  @override
  Future<CheckModeReport> validate(List<String> commands) =>
      _sessions.session?.checkModeValidation?.validate(commands) ??
      Future.error(
        const CheckModeValidationAbandoned(
          'no controller that validates in check mode is connected',
        ),
      );

  /// A validation belongs to the session it started on, which ends it
  /// when its link closes. So this cancels the open link's, if any.
  @override
  Future<void> cancel() =>
      _sessions.session?.checkModeValidation?.cancel() ?? Future.value();
}

/// The interpreter validation the app holds for the life of the app
/// (§spec:backend-seam, §spec:controller-interpreter-validation). It
/// validates through the service of the open link's session.
class SessionInterpreterValidationService
    implements InterpreterValidationService {
  const SessionInterpreterValidationService(this._sessions);

  final LinkSessionHolder _sessions;

  /// Throws [InterpreterValidationException] when the open link's
  /// session supplies no interpreter validation, and when no link is
  /// open: validation could not be performed.
  @override
  Future<InterpreterValidationResult> validate(
    String controllerPath, {
    required String? contentSha256,
  }) =>
      _sessions.session?.interpreterValidation?.validate(
        controllerPath,
        contentSha256: contentSha256,
      ) ??
      Future.error(
        const InterpreterValidationException(
          'no controller with an interpreter to validate on is connected',
        ),
      );
}

/// The program upload the app holds for the life of the app
/// (§spec:backend-seam, §spec:linuxcnc-program-execution). It uploads
/// through the client of the open link's session.
class SessionProgramUploadClient implements ProgramUploadClient {
  const SessionProgramUploadClient(this._sessions);

  final LinkSessionHolder _sessions;

  /// Throws [ProgramUploadException] when the open link's session
  /// supplies no upload, because its controller is fed its program, and
  /// when no link is open.
  @override
  Future<UploadedProgram> upload(String name, List<int> bytes) =>
      _sessions.session?.programUpload?.upload(name, bytes) ??
      Future.error(
        const ProgramUploadException(
          'no controller that stores programs is connected',
        ),
      );
}
