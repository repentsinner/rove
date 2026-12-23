import 'dart:async';
import 'dart:math' as math;

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:rove_domain/rove_domain.dart';

import 'controller_backend_drivers.dart';
import 'link_session_holder.dart';

/// The protocol service the app holds for the life of the app
/// (§spec:backend-seam, §spec:backend-detection). It frames with the
/// framer of the open link's session.
///
/// With no session it behaves as on a closed link: it delivers no message
/// and refuses to frame a command. That holds while a probe owns the
/// link too, because the probe gives no backend the link's traffic.
class SessionProtocolService implements ProtocolService {
  final ControllerBackendDrivers _drivers;
  final LinkSessionHolder _sessions;

  final StreamController<String> _messageStreamController =
      StreamController<String>.broadcast();

  final Map<BackendSession, StreamSubscription<String>> _framerSubscriptions =
      {};

  SessionProtocolService({
    required ControllerBackendDrivers drivers,
    required LinkSessionHolder sessions,
  }) : _drivers = drivers,
       _sessions = sessions {
    _sessions
      ..onOpened((session) {
        _framerSubscriptions[session] = session.protocolService.messageStream
            .listen(_messageStreamController.add);
      })
      ..onClosing(
        (session) => unawaited(_framerSubscriptions.remove(session)?.cancel()),
      );
  }

  @override
  Stream<String> get messageStream => _messageStreamController.stream;

  /// The poller is built before a backend connects, so it paces at the
  /// shortest interval any backend asks for. A backend that wants fewer
  /// reports answers the extra requests with duplicates.
  @override
  int get defaultPollingIntervalMs => _drivers.all
      .map((driver) => driver.statusPollingIntervalMs)
      .reduce(math.min);

  /// Hands [rawMessage] to the open link, as the transport does. A frame
  /// that arrives with no link open is dropped.
  @override
  String? processRawMessage(String rawMessage) {
    _sessions.receive(rawMessage);

    return null;
  }

  @override
  String formatCommand(String command) =>
      _framer('format a command').formatCommand(command);

  @override
  List<int> formatRawBytesCommand(List<int> bytes) =>
      _framer('format a real-time command').formatRawBytesCommand(bytes);

  /// The open link's framer. Throws [ProtocolException] with no session:
  /// nothing is sent on a closed link, or on one a probe owns.
  ProtocolService _framer(String intent) =>
      _sessions.session?.protocolService ??
      (throw ProtocolException('Cannot $intent: no link session is open'));

  /// The holder follows the transport for as long as a link is open, so
  /// there is nothing to start.
  @override
  void start() {}

  /// A link's session ends when the owner of the connection closes it,
  /// so there is nothing to stop.
  @override
  void stop() {}

  /// A session's framer holds nothing past its link, so there is nothing
  /// to reset here.
  @override
  void reset() {}

  @override
  void dispose() {
    for (final subscription in _framerSubscriptions.values) {
      unawaited(subscription.cancel());
    }
    _framerSubscriptions.clear();
    unawaited(_messageStreamController.close());
  }
}
