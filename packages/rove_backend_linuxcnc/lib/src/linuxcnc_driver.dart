import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';

import 'http_program_directory_source.dart';
import 'http_program_upload_client.dart';
import 'linuxcnc_fingerprint.dart';
import 'linuxcnc_protocol_service.dart';
import 'linuxcnc_session.dart';

/// LinuxCNC's driver (§spec:backend-seam): what the app holds of LinuxCNC
/// before a link exists, and the builder of LinuxCNC's session for a
/// link.
///
/// The shared services a part depends on are themselves built from the
/// ports that delegate to a session, so the driver takes them as lookups
/// and calls each when a part that needs it is first read.
final class LinuxCncDriver implements ControllerBackendDriver {
  /// [link] and [communication] return shared services that exist only
  /// after the ports they are built from, so each is called when a part
  /// that needs it is first read. [sendFrame] sends one frame on the
  /// bridge's control channel, and [incomingFrames] returns the frames
  /// that arrive on it.
  ///
  /// [httpGet] and [httpPut] reach the bridge's HTTP data-plane
  /// (§spec:linuxcnc-program-execution).
  LinuxCncDriver({
    required TransportService transport,
    required ConnectionStateProvider Function() link,
    required CommunicationRepository Function() communication,
    required void Function(String frame) sendFrame,
    required Stream<String> Function() incomingFrames,
    HttpGet httpGet = ioHttpGet,
    HttpPut httpPut = ioHttpPut,
  }) : _transport = transport,
       _link = link,
       _communication = communication,
       _sendFrame = sendFrame,
       _incomingFrames = incomingFrames,
       _httpGet = httpGet,
       _httpPut = httpPut;

  final TransportService _transport;
  final ConnectionStateProvider Function() _link;
  final CommunicationRepository Function() _communication;
  final void Function(String frame) _sendFrame;
  final Stream<String> Function() _incomingFrames;
  final HttpGet _httpGet;
  final HttpPut _httpPut;

  @override
  ControllerBackend get backend => ControllerBackend.linuxCnc;

  /// The bridge sends its hello unprompted.
  @override
  BackendWireCommand? get identificationPrompt => null;

  @override
  BackendFingerprint fingerprint() => const LinuxCncFingerprint();

  @override
  int get statusPollingIntervalMs =>
      LinuxCncProtocolService.displayRatePollingIntervalMs;

  @override
  LinuxCncSession openSession() => LinuxCncSession(
    transport: _transport,
    link: _link,
    communication: _communication,
    sendFrame: _sendFrame,
    incomingFrames: _incomingFrames,
    httpGet: _httpGet,
    httpPut: _httpPut,
  );
}
