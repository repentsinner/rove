import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart';

/// LinuxCNC bridge protocol service — peer of [GrblProtocolService]
/// at the §spec:backend-seam seam.
///
/// The bridge protocol is one complete ProtoJSON object per WebSocket
/// text frame (§spec:wire-protocol), so there is no line reassembly: frames pass
/// through verbatim. Commands are pre-encoded JSON from
/// [BridgeRequests] and need no terminator.
///
/// Polling (§spec:bridge-daemon): client-paced status requests at the display-rate
/// target. Effective freshness is bounded server-side by the LinuxCNC
/// task cycle (~10 ms); polling faster yields harmless duplicate
/// snapshots.
class LinuxCncProtocolService implements ProtocolService {
  /// Display-rate polling interval (§spec:bridge-daemon): 8 ms ≈ 125 Hz, headroom
  /// over the 120 Hz display target.
  static const int displayRatePollingIntervalMs = 8;

  final StreamController<String> _messageStreamController =
      StreamController<String>.broadcast();

  @override
  Stream<String> get messageStream => _messageStreamController.stream;

  @override
  int get defaultPollingIntervalMs => displayRatePollingIntervalMs;

  @override
  String? processRawMessage(String rawMessage) {
    final trimmed = rawMessage.trim();
    if (trimmed.isEmpty) return null;
    _messageStreamController.add(trimmed);
    return null;
  }

  /// Bridge frames are complete JSON — no terminator, no reframing.
  @override
  String formatCommand(String command) => command;

  /// The bridge ignores binary frames (§spec:backend-detection); pass through verbatim
  /// (the 0x87 grblHAL accelerator travels this path pre-routing).
  @override
  List<int> formatRawBytesCommand(List<int> bytes) => bytes;

  @override
  void start() {}

  @override
  void stop() {}

  @override
  void reset() {}

  @override
  void dispose() {
    _messageStreamController.close();
  }
}
