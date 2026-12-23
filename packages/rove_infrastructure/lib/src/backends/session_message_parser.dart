import 'dart:async';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    hide Result, MachineConfiguration;

import 'link_session_holder.dart';

/// The parser the distributor holds for the life of the app
/// (§spec:backend-seam, §spec:backend-detection). It hands each
/// controller message to the parser of the open link's session.
class SessionMessageParser implements BackendMessageParser {
  final LinkSessionHolder _sessions;

  /// The console messages of every session (§spec:mdi-console), on one
  /// stream that outlives them. A session's parser emits only for its own
  /// link, so the stream carries the open link's contributions.
  final StreamController<ConsoleMessage> _consoleController =
      StreamController<ConsoleMessage>.broadcast();
  final Map<BackendSession, StreamSubscription<ConsoleMessage>> _consoleSubs =
      {};

  SessionMessageParser(this._sessions) {
    _sessions
      ..onOpened((session) {
        _consoleSubs[session] = session.messageParser.consoleMessages.listen(
          _consoleController.add,
        );
      })
      // A message the parser wrote before its session closed is still on
      // its way to this stream, so the subscription ends a turn later.
      ..onClosing((session) {
        final ending = _consoleSubs.remove(session);
        if (ending != null) scheduleMicrotask(ending.cancel);
      });
  }

  /// A message that arrives with no session carries nothing to
  /// distribute.
  @override
  List<MachineUpdate> parse(ControllerMessage message) =>
      _sessions.session?.messageParser.parse(message) ?? const [];

  @override
  Stream<ConsoleMessage> get consoleMessages => _consoleController.stream;

  /// Cancel forwarding subscriptions and close the merged stream.
  void dispose() {
    for (final sub in _consoleSubs.values) {
      sub.cancel();
    }
    _consoleSubs.clear();
    _consoleController.close();
  }
}
