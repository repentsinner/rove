import 'dart:async';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';

import 'controller_backend_drivers.dart';
import 'link_probe.dart';

final _log = Logger('LinkSessionHolder');

/// Holds the open link's two stages: its probe, then its session
/// (§spec:backend-detection).
///
/// The owner of the connection opens and closes a link here
/// ([LinkSessions]). The ports the layers above the seam hold outlive
/// every link: each asks this holder for the open link's session at the
/// call and delegates to it, and behaves as on a closed link while there
/// is none.
///
/// The holder is the transport's one subscriber while a link is open.
/// While the probe owns the link, a frame goes to the probe and to no
/// backend. From the frame that identifies the peer on, every frame goes
/// to the framer of the identified backend's session.
class LinkSessionHolder implements LinkSessions {
  LinkSessionHolder({
    required ControllerBackendDrivers drivers,
    required TransportService transport,
  }) : _drivers = drivers,
       _transport = transport;

  final ControllerBackendDrivers _drivers;
  final TransportService _transport;

  StreamSubscription<String>? _transportSubscription;
  LinkProbe? _probe;
  BackendSession? _session;
  bool _connected = false;

  /// Completes when the open link's probe ends: with the handshake of
  /// the session that took the link, or with the reason no session did.
  Completer<Future<BackendHandshakeResult>>? _identified;

  /// How long the session that takes the open link has for its handshake.
  Duration _handshakeTimeout = Duration.zero;

  StreamSubscription<String>? _deviceInfoSubscription;
  final StreamController<String> _deviceInfo =
      StreamController<String>.broadcast();

  final List<void Function(BackendSession session)> _openedListeners = [];
  final List<void Function(BackendSession session)> _closingListeners = [];

  /// Calls [listener] with each session as it is built, before the
  /// session has seen any traffic. A session that already holds the link
  /// is given to [listener] at once, so a port built after its link
  /// opened follows that link too.
  void onOpened(void Function(BackendSession session) listener) {
    _openedListeners.add(listener);
    final open = _session;
    if (open != null) listener(open);
  }

  /// Calls [listener] with each session before it is disposed, while the
  /// session still holds what it knows of its link.
  void onClosing(void Function(BackendSession session) listener) =>
      _closingListeners.add(listener);

  /// The session that holds the open link, or null while the probe owns
  /// the link and while no link is open.
  BackendSession? get session => _session;

  /// The open link's session once its handshake has connected it, or
  /// null until then.
  BackendSession? get connected => _connected ? _session : null;

  @override
  Stream<String> get deviceInfo => _deviceInfo.stream;

  @override
  Future<LinkOpening> open({required Duration timeout}) async {
    close();
    final probe = LinkProbe(_drivers);
    // Not closed: it completes at most once, and ends with the probe.
    // ignore: close_sinks
    final identified = Completer<Future<BackendHandshakeResult>>();
    _probe = probe;
    _identified = identified;
    _handshakeTimeout = timeout;
    _transportSubscription = _transport.messageStream.listen(
      receive,
      onError: (Object error) => _log.severe('Transport stream error', error),
    );
    probe.prompt(_transport);
    _log.info('Probe: prompted the peer to identify itself');

    final BackendHandshakeResult result;
    try {
      result = await (await identified.future.timeout(timeout));
    } on TimeoutException {
      if (!identical(_identified, identified)) return _closedWhileOpening;
      _log.warning(
        probe.sawTraffic
            ? 'Probe: the peer sent traffic no backend identified'
            : 'Probe: no response within ${timeout.inSeconds}s',
      );
      close();

      return LinkOpenFailed(
        probe.sawTraffic
            ? ConnectionErrorReason.anotherSender
            : ConnectionErrorReason.noResponse,
      );
    }
    // A close, or a later open, ended this attempt while it waited.
    if (!identical(_identified, identified)) return _closedWhileOpening;

    final session = _session;
    switch (result) {
      case BackendHandshakeConnected(
            :final machineStatus,
            :final commandAccessVerified,
            :final deviceInfo,
          )
          when session != null:
        _connected = true;
        _deviceInfoSubscription = session.protocolService.messageStream.listen((
          message,
        ) {
          final info = session.deviceInfoFrom(message);
          if (info != null) _deviceInfo.add(info);
        });

        return LinkOpened(
          backend: session.backend,
          machineStatus: machineStatus,
          commandAccessVerified: commandAccessVerified,
          deviceInfo: deviceInfo,
        );
      case BackendHandshakeFailed(:final reason):
        // A session whose handshake fails holds no link.
        close();

        return LinkOpenFailed(reason);
      case BackendHandshakeConnected():
        return _closedWhileOpening;
    }
  }

  /// What an attempt that was closed under it reports. Its caller asked
  /// for the close, or was replaced, and reads no outcome.
  static const LinkOpening _closedWhileOpening = LinkOpenFailed(
    ConnectionErrorReason.transportFailed,
  );

  /// Takes [frame] as it came off the transport.
  ///
  /// The open link's session frames it. While the probe owns the link,
  /// the probe reads it, and the frame that identifies the peer opens the
  /// identified backend's session. With no link open the frame is
  /// dropped.
  void receive(String frame) {
    final session = _session;
    if (session != null) {
      session.protocolService.processRawMessage(frame);
      return;
    }
    final probe = _probe;
    final identified = _identified;
    if (probe == null || identified == null) return;

    switch (probe.read(frame)) {
      case ProbeUnidentified():
        return;
      case ProbeAmbiguous():
        _log.severe('Probe: more than one backend identified the peer');
        // owns: the stage of the link this holder opened; its probe ends here
        _probe = null;
        identified.complete(
          Future<BackendHandshakeResult>.value(
            const BackendHandshakeFailed(
              ConnectionErrorReason.ambiguousController,
            ),
          ),
        );
      case ProbeIdentified(:final driver, :final identification):
        _log.info('Probe: ${driver.backend.name} identified the peer');
        // owns: the stage of the link this holder opened; its probe ends here
        _probe = null;
        final opened = _open(driver);
        // The handshake listens before the session reads the identifying
        // message, so it sees that message and everything after it.
        identified.complete(
          opened.performHandshake(timeout: _handshakeTimeout),
        );
        opened.protocolService.processRawMessage(identification.carried);
    }
  }

  @override
  void close() {
    unawaited(_transportSubscription?.cancel());
    _transportSubscription = null;
    _probe = null;
    // An attempt still waiting on the probe ends with the link.
    final waiting = _identified;
    _identified = null;
    if (waiting != null && !waiting.isCompleted) {
      waiting.complete(
        Future<BackendHandshakeResult>.value(
          const BackendHandshakeFailed(ConnectionErrorReason.transportFailed),
        ),
      );
    }
    _connected = false;
    unawaited(_deviceInfoSubscription?.cancel());
    _deviceInfoSubscription = null;
    final session = _session;
    _session = null;
    if (session == null) return;
    for (final listener in _closingListeners) {
      listener(session);
    }
    session.dispose();
  }

  /// Gives the link to a session of [backend] with no probe and no
  /// handshake. It serves test support that wires shared code by hand
  /// over a link it scripts, where no transport carries a controller's
  /// identifying message. [connected] says whether the session reads as
  /// connected.
  BackendSession adopt(ControllerBackend backend, {bool connected = true}) {
    close();
    final session = _open(_drivers.of(backend));
    _connected = connected;

    return session;
  }

  BackendSession _open(ControllerBackendDriver driver) {
    final session = driver.openSession();
    _session = session;
    for (final listener in _openedListeners) {
      listener(session);
    }

    return session;
  }

  /// Ends the open link and the device-info stream.
  void dispose() {
    close();
    unawaited(_deviceInfo.close());
  }
}
