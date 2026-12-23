import 'dart:convert';

import 'package:protobuf/protobuf.dart';
import 'package:protobuf/well_known_types/google/protobuf/struct.pb.dart';

import 'generated/linuxcnc_ws.pb.dart';

/// Builders for client → bridge request frames (SPEC §spec:wire-protocol).
///
/// Frames are ProtoJSON serializations of the generated request types.
/// The schema (`proto/linuxcnc_ws.proto`) is the
/// wire contract; the conformance vectors in
/// `bridge/linuxcnc_ws/conformance/` pin both sides' serializers.
abstract final class BridgeRequests {
  /// Selects the protocol version; must be the first client message.
  static String selectVersion(int protocolVersion) {
    return _encode(
      SelectVersion(type: 'select_version', protocolVersion: protocolVersion),
    );
  }

  /// Requests one full status snapshot (client-paced polling).
  ///
  /// [pinnedNames] are the operator's pinned HAL node names; the bridge
  /// samples each by value and returns them in the snapshot's
  /// `sampled_values` (SPEC §spec:live-introspection, Full-rate value
  /// sampling). Empty (the default) requests no sampling.
  static String status({List<String> pinnedNames = const []}) =>
      _encode(StatusRequest(type: 'status', pinnedNames: pinnedNames));

  /// Dispatches a named command (e.g. `home` with `{'joint': -1}`).
  ///
  /// The bridge echoes [requestId] on its answers, so the caller matches
  /// them to this request. A `home` that carries one is answered again
  /// when it completes (SPEC §spec:homing).
  static String command(
    String name, {
    Map<String, Object?>? args,
    String? requestId,
  }) {
    final request = CommandRequest(type: 'command', name: name);
    if (args != null) {
      request.args = Struct()..mergeFromProto3Json(args);
    }
    if (requestId != null) request.requestId = requestId;
    return _encode(request);
  }

  /// Requests validation of a resident program through the controller's
  /// own RS274 interpreter (SPEC §spec:controller-interpreter-validation).
  /// [path] is relative to the controller's `PROGRAM_PREFIX`; the bridge
  /// replies with a [ValidationResult] that carries [requestId] back, so
  /// the caller matches the reply to this request.
  static String validate(String path, {required String requestId}) => _encode(
    ValidateRequest(type: 'validate', path: path, requestId: requestId),
  );

  /// Requests one bulk HAL introspection enumeration (SPEC
  /// §spec:live-introspection). The bridge replies with a
  /// [HalIntrospectReply] carrying the whole pin/signal/param graph.
  /// Sent at a slow rate and only while the Pins & Signals section is
  /// visible, off the display-rate status stream.
  static String halIntrospect() =>
      _encode(HalIntrospectRequest(type: 'hal_introspect'));

  /// Requests the interpreter's stored parameters: every work offset and
  /// the stored G28 and G30 positions. The bridge replies with a
  /// [ParametersReply].
  static String parameters() => _encode(ParametersRequest(type: 'parameters'));

  static String _encode(GeneratedMessage message) {
    return jsonEncode(message.toProto3Json());
  }
}
