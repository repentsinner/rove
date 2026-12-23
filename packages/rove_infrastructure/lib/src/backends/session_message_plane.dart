import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';

import 'link_session_holder.dart';

/// The message plane the app holds for the life of the app
/// (§spec:backend-seam, §spec:backend-detection). It hands each message
/// to the plane of the open link's session.
///
/// With no session the plane behaves as on a closed link: a message
/// crosses untyped and a command is refused.
class SessionMessagePlane implements MessagePlane {
  final LinkSessionHolder _sessions;

  /// The link the planes send their own lines on, once it is attached.
  void Function(String line)? _sendLine;

  /// The start-up banners counted by the sessions that have closed. The
  /// count spans links: a reader compares two readings, and a count that
  /// fell with a closed session would read as a restart.
  int _startsOfClosedSessions = 0;

  SessionMessagePlane({required LinkSessionHolder sessions})
    : _sessions = sessions {
    _sessions
      ..onOpened((session) {
        final sendLine = _sendLine;
        if (sendLine != null) session.messagePlane.attachLink(sendLine);
      })
      ..onClosing((session) {
        _startsOfClosedSessions += session.messagePlane.controllerStartCount;
      });
  }

  MessagePlane? get _open => _sessions.session?.messagePlane;

  /// The plane of every session gets the link: the one that sends a line
  /// of its own uses it, and the rest ignore it.
  @override
  void attachLink(void Function(String line) sendLine) {
    // Read first: a session built by this read is given the link below,
    // and not a second time as it opens.
    final open = _open;
    _sendLine = sendLine;
    open?.attachLink(sendLine);
  }

  /// A message that arrives with no session crosses untyped.
  @override
  ControllerMessage inbound(String rawMessage) =>
      _open?.inbound(rawMessage) ??
      ControllerMessage(content: rawMessage, type: ControllerMessageType.other);

  @override
  double? get millimetresPerMachineUnit => _open?.millimetresPerMachineUnit;

  @override
  bool? get machineUnitsReported => _open?.machineUnitsReported;

  /// Completes with false, sending nothing, while no link is connected.
  @override
  Future<bool> outbound(
    BackendWireCommand wire,
    MessageOrigin origin, {
    required void Function() send,
    MachineCommand? command,
  }) =>
      _sessions.connected?.messagePlane.outbound(
        wire,
        origin,
        send: send,
        command: command,
      ) ??
      Future.value(false);

  /// The start-up banners counted over every message this plane
  /// classified, on the open link and on every link before it.
  @override
  int get controllerStartCount {
    // Read first: a session this read finds closed has added its count.
    final open = _open;

    return _startsOfClosedSessions + (open?.controllerStartCount ?? 0);
  }

  @override
  void reset() => _open?.reset();
}
