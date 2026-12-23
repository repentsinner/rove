import 'dart:convert';

import 'package:protobuf/protobuf.dart';

import 'generated/linuxcnc_ws.pb.dart';

/// Parses bridge (server → client) frames into generated wire types.
class LinuxCncMessageParser {
  const LinuxCncMessageParser._();

  /// Cheap wire-level check for content-based routing (SPEC §spec:backend-detection):
  /// bridge traffic in both directions is one complete ProtoJSON
  /// object per text frame, so `{`-prefixed text identifies it
  /// without parsing. grblHAL lines never start with `{`.
  static bool looksLikeBridgeFrame(String text) =>
      text.trimLeft().startsWith('{');

  /// Parses one text frame.
  ///
  /// Returns null when the frame is not a bridge frame (malformed
  /// JSON, a non-object payload, an unknown `type` discriminator,
  /// mistyped fields, or a null list element) — callers routing backend
  /// detection treat null
  /// as "not this backend" (SPEC §spec:backend-detection). Unknown fields are ignored,
  /// so additive schema changes on a newer bridge still parse.
  static GeneratedMessage? parse(String frame) {
    final Object? decoded;
    try {
      decoded = jsonDecode(frame);
    } on FormatException {
      return null;
    }
    if (decoded is! Map<String, Object?>) return null;
    final GeneratedMessage? message = switch (decoded['type']) {
      'hello' => BridgeHello(),
      'version_selected' => VersionSelected(),
      'status' => StatusSnapshot(),
      'command_ack' => CommandAck(),
      'validation_result' => ValidationResult(),
      'hal_introspect' => HalIntrospectReply(),
      'parameters' => ParametersReply(),
      'error' => BridgeError(),
      _ => null,
    };
    if (message == null) return null;
    // No bridge frame has a field that allows a null list element, and the
    // protobuf runtime casts one instead of rejecting it, so it is refused
    // here.
    if (_hasNullListElement(decoded)) return null;
    try {
      return message..mergeFromProto3Json(decoded, ignoreUnknownFields: true);
    } on FormatException {
      return null;
    }
  }

  static bool _hasNullListElement(Object? json) => switch (json) {
    final List<Object?> list => list.any(
      (element) => element == null || _hasNullListElement(element),
    ),
    final Map<String, Object?> map => map.values.any(_hasNullListElement),
    _ => false,
  };
}
