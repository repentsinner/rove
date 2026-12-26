import 'dart:async';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart'
    show DeviceInfoParser, GrblStringMessage, GrblStringMessageType;
import 'package:logging/logging.dart';

import 'grbl_protocol_service.dart';
import 'outbound_origin_sink.dart';

final _log = Logger('GrblHalHandshake');

/// grblHAL's handshake on a link its fingerprint identified
/// (§spec:connection-lifecycle, §spec:backend-detection).
///
/// It validates serial stream ownership before the connection is declared
/// established: a status report confirms the controller responds, and a
/// `$I` round-trip confirms buffered-command access. Command-blocked
/// states (Hold, Alarm, Home, Door, Sleep) skip the `$I` verify, because
/// buffered commands would be rejected.
class GrblHalHandshake {
  final TransportService _transportService;
  final ProtocolService _protocolService;
  final OutboundOriginSink _originSink;

  /// [protocolService] frames the probe line, and [originSink] records it
  /// so its reply is attributed as every other line's is.
  GrblHalHandshake({
    required TransportService transportService,
    required ProtocolService protocolService,
    required OutboundOriginSink originSink,
  }) : _transportService = transportService,
       _protocolService = protocolService,
       _originSink = originSink;

  /// The build-info query whose reply proves buffered-command access.
  static const String _buildInfoProbe = r'$I';

  /// grblHAL's real-time request for a complete status report. grblHAL
  /// sends its banner only after a reset, so a controller that is already
  /// running stays silent until this makes it answer with a status
  /// report, which identifies it. The LinuxCNC bridge ignores binary
  /// frames.
  static const int completeReportRequest = 0x87;

  /// Completes the handshake over [messages], which carries the
  /// identifying message and every message after it.
  ///
  /// Resolves to [BackendHandshakeFailed] if the handshake does not
  /// complete within [timeout], or [messages] ends first.
  Future<BackendHandshakeResult> perform(
    Stream<String> messages, {
    required Duration timeout,
  }) async {
    final completer = Completer<BackendHandshakeResult>();
    MachineStatus? detectedStatus;
    var waitingForCommand = false;

    final sub = messages.listen(
      (message) {
        if (_isStatusReport(message)) {
          final status = _parseStatusFromReport(message);
          if (status != null && detectedStatus == null) {
            detectedStatus = status;

            // Command-blocked states: shortcut to connected.
            if (!status.isCommandAccepting) {
              if (!completer.isCompleted) {
                completer.complete(
                  BackendHandshakeConnected(
                    status,
                    commandAccessVerified: false,
                  ),
                );
              }
              return;
            }

            // Other status (Idle, Run, Jog, etc.): send $I to verify
            // command access.
            waitingForCommand = true;
            _transportService.sendMessage(
              _protocolService.formatCommand(_buildInfoProbe),
            );
            // Tag the probe system-origin: it bypasses the command seam, so the
            // router must enqueue it here to attribute (and silence) the
            // [VER:]/[OPT:]/[NEWOPT:] reply (§spec:grblhal-message-routing).
            _originSink.recordLine(
              MessageOrigin.system,
              bytes: GrblProtocolService.wireByteCount(_buildInfoProbe),
              text: _buildInfoProbe,
            );
            _log.info('Handshake: sent \$I probe');
          }
          return;
        }

        // Non-status message while waiting for $I response → command access.
        if (waitingForCommand && !completer.isCompleted) {
          completer.complete(
            BackendHandshakeConnected(
              detectedStatus!,
              commandAccessVerified: true,
            ),
          );
        }
      },
      onDone: () {
        // The link's session was disposed under the handshake.
        if (!completer.isCompleted) {
          completer.complete(
            const BackendHandshakeFailed(ConnectionErrorReason.transportFailed),
          );
        }
      },
    );

    try {
      return await completer.future.timeout(timeout);
    } on TimeoutException {
      // Identification succeeded but the handshake stalled: either no
      // status report followed the banner, or the $I probe drew no
      // response. Both mean another sender holds the serial stream.
      if (detectedStatus != null) {
        _log.warning('Handshake: status ok but no command response');
      } else {
        _log.warning('Handshake: identified but no status report');
      }
      return const BackendHandshakeFailed(ConnectionErrorReason.anotherSender);
    } finally {
      await sub.cancel();
    }
  }

  /// The device identity [message] carries, or null if it carries none.
  /// grblHAL reports it after the handshake, in its `[VER:]` line.
  static String? deviceInfoFrom(String message) =>
      DeviceInfoParser.tryParse(message)?.displayString;

  /// True if the message is a status report (`<…>`).
  static bool _isStatusReport(String msg) =>
      GrblStringMessage.classify(msg) == GrblStringMessageType.status;

  /// Map grblHAL status report strings to [MachineStatus].
  ///
  /// grblHAL uses abbreviated names in status reports (`Run`, `Jog`)
  /// that differ from [MachineStatus.displayName] (`Running`, `Jogging`).
  static const _statusReportMap = <String, MachineStatus>{
    'idle': .idle,
    'run': .running,
    'hold': .hold,
    'jog': .jogging,
    'alarm': .alarm,
    'door': .door,
    'check': .check,
    'home': .homing,
    'sleep': .sleep,
    'tool': .tool,
  };

  /// Extract MachineStatus from a status report string.
  static MachineStatus? _parseStatusFromReport(String msg) {
    // Status format: <Status|...> or <Status:N|...>
    final inner = msg.substring(1, msg.length - 1);
    final firstField = inner.split('|').first;
    final statusStr = firstField.split(':').first.toLowerCase();
    return _statusReportMap[statusStr];
  }
}
