import 'dart:async';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart' as lcnc;
import 'package:logging/logging.dart';

import 'linuxcnc_state_adapter.dart';

final _log = Logger('LinuxCncHandshake');

/// The LinuxCNC bridge's handshake on a link its fingerprint identified
/// (§spec:wire-protocol, §spec:backend-detection).
///
/// The client selects a protocol version, a mismatch fails loudly at
/// connect time, and a first status snapshot proves the bridge serves
/// live machine state before the connection is declared established.
class LinuxCncHandshake {
  /// Protocol version this client speaks (§spec:wire-protocol).
  static const int supportedProtocolVersion = 1;

  final TransportService _transportService;

  LinuxCncHandshake({required TransportService transportService})
    : _transportService = transportService;

  /// Completes the handshake over [messages], which carries the bridge's
  /// hello and every message after it.
  ///
  /// Resolves to [BackendHandshakeFailed] if the handshake does not
  /// complete within [timeout], or [messages] ends first.
  Future<BackendHandshakeResult> perform(
    Stream<String> messages, {
    required Duration timeout,
  }) async {
    final completer = Completer<BackendHandshakeResult>();
    String? deviceInfo;

    void fail(ConnectionErrorReason reason) {
      if (!completer.isCompleted) {
        completer.complete(BackendHandshakeFailed(reason));
      }
    }

    final sub = messages.listen((message) {
      final frame = lcnc.LinuxCncMessageParser.parse(message);
      switch (frame) {
        case lcnc.BridgeHello(:final protocolVersions):
          deviceInfo = _deviceInfo(frame);
          if (!protocolVersions.contains(supportedProtocolVersion)) {
            _log.severe(
              'Handshake: bridge speaks $protocolVersions, '
              'client speaks $supportedProtocolVersion',
            );
            fail(ConnectionErrorReason.protocolMismatch);
            return;
          }
          _transportService.sendMessage(
            lcnc.BridgeRequests.selectVersion(supportedProtocolVersion),
          );
          _log.info('Handshake: selected protocol v$supportedProtocolVersion');

        case lcnc.VersionSelected():
          // Version agreed — request a snapshot to prove the bridge
          // serves machine state and to seed the connected status.
          _transportService.sendMessage(lcnc.BridgeRequests.status());

        case lcnc.StatusSnapshot(:final stat):
          if (!completer.isCompleted) {
            completer.complete(
              BackendHandshakeConnected(
                LinuxCncStateAdapter.toDomainStatus(
                  stat,
                  toolChangePending: LinuxCncStateAdapter.isToolChangePending(
                    frame,
                  ),
                ),
                commandAccessVerified: true,
                deviceInfo: deviceInfo,
              ),
            );
          }

        case lcnc.BridgeError(:final error, :final detail):
          _log.severe('Handshake: bridge error $error ($detail)');
          fail(ConnectionErrorReason.protocolMismatch);

        default:
          // Unknown or non-bridge frame during handshake: ignore.
          break;
      }
      // The link's session was disposed under the handshake.
    }, onDone: () => fail(ConnectionErrorReason.transportFailed));

    try {
      return await completer.future.timeout(timeout);
    } on TimeoutException {
      _log.warning('Handshake: bridge identified but handshake stalled');
      return const BackendHandshakeFailed(ConnectionErrorReason.noResponse);
    } finally {
      await sub.cancel();
    }
  }

  /// The device identity [message] carries, or null if it carries none.
  /// The bridge reports it in its hello.
  static String? deviceInfoFrom(String message) {
    final frame = lcnc.LinuxCncMessageParser.parse(message);
    return frame is lcnc.BridgeHello ? _deviceInfo(frame) : null;
  }

  /// Device identity carried by the hello (§spec:backend-detection).
  static String _deviceInfo(lcnc.BridgeHello hello) =>
      'LinuxCNC ${hello.linuxcncVersion}';
}
