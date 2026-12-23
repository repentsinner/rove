import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:rove_backend_grblhal/rove_backend_grblhal.dart';
import 'package:rove_backend_linuxcnc/rove_backend_linuxcnc.dart';
import 'package:rove_domain/rove_domain.dart';

import '../backends/controller_backend_drivers.dart';
import '../backends/link_session_holder.dart';
import 'link_following_session_holder.dart';

/// Both backends' real drivers, for a test that wires shared code by
/// hand.
///
/// A test gives the shared services it has. A session part that needs one
/// the test left out throws when it is first read, so the test names
/// what its scenario reaches and nothing else.
final class TestBackends {
  TestBackends({
    required ConnectionStateProvider Function() link,
    TransportService? transport,
    CommunicationRepository Function()? communication,
    SettingsRepository Function()? settings,
    UserTasksRepository Function()? userTasks,
    ProgramDirectorySource? localPrograms,
    void Function(String frame)? sendFrame,
    Stream<String> Function()? incomingFrames,
    HttpGet? httpGet,
    HttpPut? httpPut,
  }) : grblHal = GrblHalDriver(
         transport: transport ?? const AbsentTransport(),
         link: link,
         communication: communication ?? _absent('communication'),
         settings: settings ?? _absent('settings'),
         userTasks: userTasks ?? _absent('userTasks'),
         programDirectory: localPrograms ?? const _AbsentPrograms(),
       ),
       linuxCnc = LinuxCncDriver(
         transport: transport ?? const AbsentTransport(),
         link: link,
         communication: communication ?? _absent('communication'),
         sendFrame: sendFrame ?? (_) => _absent<void>('sendFrame')(),
         incomingFrames: incomingFrames ?? _absent('incomingFrames'),
         httpGet: httpGet ?? ioHttpGet,
         httpPut: httpPut ?? ioHttpPut,
       ),
       _transport = transport ?? const AbsentTransport(),
       _link = link;

  final TransportService _transport;
  final ConnectionStateProvider Function() _link;

  final GrblHalDriver grblHal;
  final LinuxCncDriver linuxCnc;

  /// The registry of the two real drivers, in the app's routing order.
  late final ControllerBackendDrivers drivers = ControllerBackendDrivers([
    grblHal,
    linuxCnc,
  ]);

  /// A holder that follows the test's link: it holds the session the
  /// real driver builds for each connected state the link reads as, with
  /// no probe and no handshake.
  late final LinkSessionHolder sessions = LinkFollowingSessionHolder(
    drivers: drivers,
    transport: _transport,
    link: _link,
  );

  /// The holder as the app composes it, for a test whose connection bloc
  /// opens and closes the link over the test's transport.
  late final LinkSessionHolder linkSessions = LinkSessionHolder(
    drivers: drivers,
    transport: _transport,
  );

  /// A holder that follows the test's link, in which each backend's
  /// session parts are the real session's, except those the test gives
  /// here.
  LinkSessionHolder sessionsWith({
    BackendParts grblHal = const BackendParts(),
    BackendParts linuxCnc = const BackendParts(),
  }) {
    final parts = {
      ControllerBackend.grblHal: grblHal,
      ControllerBackend.linuxCnc: linuxCnc,
    };

    return LinkFollowingSessionHolder(
      drivers: ControllerBackendDrivers([
        for (final driver in drivers.all)
          _PartlyReplacedDriver(
            driver,
            parts[driver.backend] ?? const BackendParts(),
          ),
      ]),
      transport: _transport,
      link: _link,
    );
  }
}

/// The parts of each session of one backend that a test replaces.
final class BackendParts {
  const BackendParts({
    this.protocolService,
    this.messagePlane,
    this.messageParser,
    this.initializer,
    this.introspection,
    this.programDirectory,
  });

  final ProtocolService? protocolService;
  final MessagePlane? messagePlane;
  final BackendMessageParser? messageParser;
  final ControllerInitializer? initializer;
  final HalIntrospectionService? introspection;
  final ProgramDirectorySource? programDirectory;
}

final class _PartlyReplacedDriver implements ControllerBackendDriver {
  const _PartlyReplacedDriver(this._real, this._parts);

  final ControllerBackendDriver _real;
  final BackendParts _parts;

  @override
  ControllerBackend get backend => _real.backend;

  @override
  BackendWireCommand? get identificationPrompt => _real.identificationPrompt;

  @override
  BackendFingerprint fingerprint() => _real.fingerprint();

  @override
  int get statusPollingIntervalMs => _real.statusPollingIntervalMs;

  @override
  BackendSession openSession() =>
      _PartlyReplacedSession(_real.openSession(), _parts);
}

/// A real session in which a test's parts stand for its own. The test's
/// parts outlive the session, so disposing it disposes the real one, and
/// discards what a plane the test gave holds in flight, as the real
/// session does with its own.
final class _PartlyReplacedSession implements BackendSession {
  const _PartlyReplacedSession(this._real, this._parts);

  final BackendSession _real;
  final BackendParts _parts;

  @override
  ControllerBackend get backend => _real.backend;

  @override
  ProtocolService get protocolService =>
      _parts.protocolService ?? _real.protocolService;

  @override
  MessagePlane get messagePlane => _parts.messagePlane ?? _real.messagePlane;

  @override
  BackendMessageParser get messageParser =>
      _parts.messageParser ?? _real.messageParser;

  @override
  BackendCommandTranslator get commandTranslator => _real.commandTranslator;

  @override
  BackendLinkTraits get linkTraits => _real.linkTraits;

  @override
  ControllerInitializer get initializer =>
      _parts.initializer ?? _real.initializer;

  @override
  HalIntrospectionService get introspection =>
      _parts.introspection ?? _real.introspection;

  @override
  ProgramDirectorySource get programDirectory =>
      _parts.programDirectory ?? _real.programDirectory;

  @override
  LinkMotionRecord? get linkMotionRecord => _real.linkMotionRecord;

  @override
  AlarmErrorMetadataRepository? get alarmErrorMetadata =>
      _real.alarmErrorMetadata;

  @override
  CommandStreamingServiceFactory? get commandStreaming =>
      _real.commandStreaming;

  @override
  CheckModeValidationService? get checkModeValidation =>
      _real.checkModeValidation;

  @override
  InterpreterValidationService? get interpreterValidation =>
      _real.interpreterValidation;

  @override
  ProgramUploadClient? get programUpload => _real.programUpload;

  @override
  Future<BackendHandshakeResult> performHandshake({
    required Duration timeout,
  }) => _real.performHandshake(timeout: timeout);

  @override
  String? deviceInfoFrom(String message) => _real.deviceInfoFrom(message);

  @override
  void dispose() {
    _parts.messagePlane?.reset();
    _real.dispose();
  }
}

T Function() _absent<T>(String name) =>
    () => throw StateError('the test gave the backends no $name');

final class _AbsentPrograms implements ProgramDirectorySource {
  const _AbsentPrograms();

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw StateError('the test gave the backends no localPrograms');
}
