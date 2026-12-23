import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:rove_domain/rove_domain.dart';

import '../backends/link_session_holder.dart';

/// A holder for a test that wires shared code by hand over a link it
/// scripts, with no connection bloc to open and close its sessions.
///
/// It reads the test's link at each call and holds what that link calls
/// for: the session of a connected state's backend, built with no probe
/// and no handshake, and none while the link is closed. Each link gets a
/// session of its own, as the app's holder gives it.
class LinkFollowingSessionHolder extends LinkSessionHolder {
  /// [link] returns the link the test scripts. It is a function for a
  /// test whose link is built after its backends. The holder opens no
  /// link through [transport], so a test that has none leaves it out.
  LinkFollowingSessionHolder({
    required super.drivers,
    required ConnectionStateProvider Function() link,
    super.transport = const AbsentTransport(),
  }) : _link = link;

  final ConnectionStateProvider Function() _link;

  /// The generation of the link the held session was adopted for.
  int? _followed;

  /// Whether a session is being swapped. A listener of the swap that
  /// reads the holder reads it as it stands.
  bool _swapping = false;

  @override
  BackendSession? get session {
    _follow();

    return super.session;
  }

  @override
  BackendSession? get connected {
    _follow();

    return super.connected;
  }

  @override
  void receive(String frame) {
    _follow();
    super.receive(frame);
  }

  void _follow() {
    if (_swapping) return;
    final link = _link();
    final generation = link.openLinkGeneration;
    final backend = switch (link.connectionState) {
      CncConnected(:final backend) => backend,
      _ => null,
    };
    final held = super.session;
    final wanted = generation == null ? null : backend;
    if (wanted == held?.backend && (held == null || generation == _followed)) {
      return;
    }

    _swapping = true;
    _followed = generation;
    if (wanted == null) {
      close();
    } else {
      adopt(wanted);
    }
    _swapping = false;
  }
}

/// The transport of a test that gave none. Using it throws, so a test
/// that reaches the wire names the transport it reaches it through.
final class AbsentTransport implements TransportService {
  const AbsentTransport();

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw StateError('the test gave the backends no transport');
}
