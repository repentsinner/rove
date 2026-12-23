import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Fixed decimal places for a HAL float value rendered in the signal
/// layer. Matches the curated coordinate rows, which render through
/// `toStringAsFixed(3)`, so a HAL float and a coordinate read at the same
/// scale show the same precision (SPEC §spec:live-introspection).
const int halFloatDisplayDecimals = 3;

/// Format a wire value for display. A HAL float arrives as the verbatim
/// `str(float)` (`-786.7749998274526`); its churning low digits change the
/// value string every status tick — visually noisy and defeating any width
/// memoization downstream. Rounding to [halFloatDisplayDecimals] both
/// matches the curated coordinate rows and stabilizes the rendered width.
/// Non-float values pass through verbatim (the backend already prints them
/// in their display form); an unparseable float also passes through, so a
/// sentinel like `n/a` survives.
String formatHalDisplayValue(String raw, {required bool isFloat}) {
  if (!isFloat) return raw;
  final parsed = double.tryParse(raw);
  return parsed == null ? raw : parsed.toStringAsFixed(halFloatDisplayDecimals);
}

/// Backend-neutral type of an introspection node (SPEC
/// §spec:live-introspection). Both backends populate the same surface, so
/// the type vocabulary is controller-invariant: LinuxCNC HAL types and
/// grblHAL port kinds decode into this set. `analog` covers grblHAL's
/// analog aux ports; `unknown` is the fallback for an undecodable type.
enum IntrospectionType { bit, float, s32, u32, analog, unknown }

/// Backend-neutral signal direction (SPEC §spec:live-introspection).
/// `io` is bidirectional; `unknown` covers signals (which carry no
/// direction) and any undecodable value.
enum IntrospectionDirection { in_, out, io, unknown }

/// Which of HAL's three object kinds a node is (SPEC
/// §spec:live-introspection): a [pin] (a component terminal), a [signal]
/// (the wire linking pins), or a [param] (a component knob, not wired).
/// Carried explicitly from the bridge — it enumerates the three via
/// separate getters, so the kind is known at the source and is never
/// re-inferred downstream from which other fields are present. grblHAL
/// fills only [pin].
enum IntrospectionKind { pin, signal, param }

/// One pin, signal, or I/O port in the controller's live signal layer
/// (SPEC §spec:live-introspection).
///
/// Backend-neutral: the LinuxCNC adapter decodes HAL's enum integers into
/// this shape and grblHAL fills the same model (§road:grblhal-pin-fill).
/// The [name] is a dotted path; the Pins & Signals section splits it on
/// `.` to build the tree client-side. [value] is nullable — a
/// static-identity row (a grblHAL pin with no live source) carries no
/// value, rendering identity-only per the fidelity boundary.
@immutable
class IntrospectionNode extends Equatable {
  /// Dotted HAL/port name (`joint.0.pos-fb`, `aux.din.0`), verbatim from
  /// the backend. The tree is built by splitting on `.`.
  final String name;

  /// Which HAL object kind this node is (pin / signal / param), carried
  /// explicitly from the bridge rather than re-inferred downstream.
  final IntrospectionKind kind;

  /// Decoded type.
  final IntrospectionType type;

  /// Decoded direction.
  final IntrospectionDirection direction;

  /// Current value, formatted for display, or null for an identity-only
  /// row with no live source.
  final String? value;

  const IntrospectionNode({
    required this.name,
    required this.kind,
    required this.type,
    required this.direction,
    this.value,
  });

  /// Decoded direction and type as a subdued trailing annotation — the
  /// in-app meaning shown after a Pins & Signals row's value (SPEC
  /// §spec:live-introspection). HAL exposes no per-pin description at
  /// runtime, so the decoded type/direction is the only meaning available.
  /// The two tokens render as separate aligned columns (direction then
  /// type, e.g. `in` `float`), so the pair is returned as a record rather
  /// than a pre-joined string. [IntrospectionDirection.in_] renders as `in`
  /// (the enum name carries a trailing underscore to avoid the Dart
  /// keyword); every other type/direction renders verbatim.
  ({String direction, String type}) get typeDirection {
    final dir = direction == IntrospectionDirection.in_ ? 'in' : direction.name;
    return (direction: dir, type: type.name);
  }

  @override
  List<Object?> get props => [name, kind, type, direction, value];

  @override
  String toString() =>
      'IntrospectionNode($name: ${value ?? '—'} '
      '[${kind.name} ${type.name}/${direction.name}])';
}
