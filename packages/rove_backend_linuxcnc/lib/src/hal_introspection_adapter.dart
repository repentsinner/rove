import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart';

/// Maps a bridge [HalIntrospectReply] to backend-neutral
/// [IntrospectionNode]s (SPEC §spec:live-introspection).
///
/// The bridge transcribes HAL verbatim — type and direction ride the
/// wire as HAL's own enum integers (hal.h `hal_type_t`,
/// `hal_pin_dir_t`/`hal_param_dir_t`). Per the no-translation rule
/// (§spec:backend-seam) the bridge does not decode them; this adapter
/// does, on the Dart side, producing the controller-invariant model the
/// Pins & Signals section renders. grblHAL fills the same model from its
/// own sources (§road:grblhal-pin-fill).
abstract final class HalIntrospectionAdapter {
  // hal.h `hal_type_t`.
  static const int _halBit = 1;
  static const int _halFloat = 2;
  static const int _halS32 = 3;
  static const int _halU32 = 4;

  // hal.h `hal_pin_dir_t` / `hal_param_dir_t`. Parameters are read-only
  // (64) or read-write (192); the operator sees them as out / io
  // respectively — RO is observed, RW is observed and settable.
  static const int _halIn = 16;
  static const int _halOut = 32;
  static const int _halIo = 48;
  static const int _halRo = 64;
  static const int _halRw = 192;

  /// Decode the whole reply into nodes, preserving the bridge's order
  /// (pins, then signals, then params).
  static List<IntrospectionNode> fromReply(HalIntrospectReply reply) =>
      reply.nodes.map(_node).toList(growable: false);

  static IntrospectionNode _node(HalNode node) {
    final type = _type(node.type);
    return IntrospectionNode(
      name: node.name,
      kind: _kind(node.kind),
      type: type,
      // A signal carries no direction (it has a driver, not a direction);
      // the wire omits the field, so `hasDirection` is false → unknown.
      direction: node.hasDirection()
          ? _direction(node.direction)
          : IntrospectionDirection.unknown,
      // LinuxCNC reports every enumerated entry's live value, so the wire
      // value is always present. An empty string still counts as a value
      // (a port may print empty); only a never-set field is null, which
      // the bridge never produces here. A float arrives as raw `str(float)`;
      // format it to the curated coordinate precision here so the tree shows
      // a stable, rounded value (§spec:backend-seam keeps the bridge faithful,
      // so this display formatting lives on the Dart side).
      value: formatHalDisplayValue(
        node.value,
        isFloat: type == IntrospectionType.float,
      ),
    );
  }

  // The bridge carries the kind as the verbatim string of the getter it
  // came from (§spec:live-introspection); decode it rather than re-infer
  // from which other fields are present. An unrecognized or empty value
  // (a future kind, or grblHAL's fill which only ever emits pins) falls
  // back to `pin`.
  static IntrospectionKind _kind(String halKind) => switch (halKind) {
    'signal' => IntrospectionKind.signal,
    'param' => IntrospectionKind.param,
    _ => IntrospectionKind.pin,
  };

  static IntrospectionType _type(int halType) => switch (halType) {
    _halBit => IntrospectionType.bit,
    _halFloat => IntrospectionType.float,
    _halS32 => IntrospectionType.s32,
    _halU32 => IntrospectionType.u32,
    _ => IntrospectionType.unknown,
  };

  static IntrospectionDirection _direction(int halDir) => switch (halDir) {
    _halIn => IntrospectionDirection.in_,
    _halOut || _halRo => IntrospectionDirection.out,
    _halIo || _halRw => IntrospectionDirection.io,
    _ => IntrospectionDirection.unknown,
  };
}
