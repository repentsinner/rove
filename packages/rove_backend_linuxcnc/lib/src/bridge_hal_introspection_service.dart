import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart';

import 'hal_introspection_adapter.dart';

/// Sends one bridge control-plane frame (pre-encoded ProtoJSON).
typedef BridgeFrameSender = void Function(String frame);

/// LinuxCNC live introspection over the bridge's `hal_introspect`
/// control-plane request/reply (§spec:live-introspection).
///
/// Sends a [BridgeRequests.halIntrospect] frame and awaits the bridge's
/// [HalIntrospectReply] on the incoming-frame stream, decoding it into
/// backend-neutral [IntrospectionNode]s. The bridge is a client-paced
/// request/reply channel with no server push, and a `hal_introspect`
/// frame arises only from a request, so the first such frame after
/// sending is this request's reply — status snapshots interleaving on the
/// same stream are ignored by type.
///
/// Mirrors [BridgeInterpreterValidationService]: a narrow sender + frame
/// stream rather than the full coordination service, so it is testable
/// without a live transport.
class BridgeHalIntrospectionService implements HalIntrospectionService {
  final BridgeFrameSender _send;
  final Stream<String> _incomingFrames;
  final Duration _timeout;

  BridgeHalIntrospectionService({
    required BridgeFrameSender send,
    required Stream<String> incomingFrames,
    Duration timeout = const Duration(seconds: 5),
  }) : _send = send,
       _incomingFrames = incomingFrames,
       _timeout = timeout;

  // The bridge request/reply channel is always answerable while the bridge
  // is connected; the routing service gates this delegate to the LinuxCNC
  // backend (§road:grblhal-pin-fill).
  @override
  bool get canEnumerate => true;

  @override
  Future<List<IntrospectionNode>> enumerate() async {
    // Subscribe before sending so a fast reply cannot race ahead of the
    // listener.
    final reply = _incomingFrames
        .map(LinuxCncMessageParser.parse)
        .where((m) => m is HalIntrospectReply)
        .cast<HalIntrospectReply>()
        .first
        .timeout(_timeout);

    try {
      _send(BridgeRequests.halIntrospect());
    } on Object catch (error) {
      throw HalIntrospectionException(
        'failed to send hal_introspect request: $error',
      );
    }

    final HalIntrospectReply result;
    try {
      result = await reply;
    } on TimeoutException {
      throw const HalIntrospectionException(
        'bridge did not answer hal_introspect within the timeout',
      );
    }

    return HalIntrospectionAdapter.fromReply(result);
  }
}
