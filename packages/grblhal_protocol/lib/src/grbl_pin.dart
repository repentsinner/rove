import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// One configured pin from grblHAL's `$pins` reply
/// (§spec:live-introspection, §road:grblhal-pin-fill).
///
/// grblHAL streams one `[PIN:<port>,<description>]` or
/// `[PIN:<port>,<description>,<auxid>]` line per assigned pin in response to
/// `$pins`. The [port] is the MCU pin designation (`PB12`), [description] is
/// the human role label (`X limit min`, `Aux analog in 0` — embedded spaces
/// and numbers preserved verbatim), and [auxId] is the optional addressable
/// aux-port id: `P<n>` for a digital aux port, `E<n>` for an analog one. The
/// aux id is the key that links a static `$pins` identity row to its live
/// value from `$pinstate` ([GrblPinState]).
///
/// This is identity, not live state: `$pins` reports the wiring map, not pin
/// levels. Live state for the inputs among these rows comes from the realtime
/// report's `Pn:` field; live state for the aux ports comes from `$pinstate`.
@immutable
class GrblPin extends Equatable {
  /// MCU pin designation, e.g. `PB12`.
  final String port;

  /// Human role label, e.g. `Emergency stop`, `Aux in 0`. Verbatim from the
  /// reply, including embedded numbers and spaces.
  final String description;

  /// Addressable aux-port id (`P<n>` digital, `E<n>` analog), or null for a
  /// fixed-function pin (limit, probe, home, …).
  final String? auxId;

  const GrblPin({required this.port, required this.description, this.auxId});

  /// Parse a single `[PIN:...]` reply line, or null if [content] is not one.
  ///
  /// Splits the bracket body on the first two commas only, so a description
  /// that itself contains commas would survive in the middle field; the aux
  /// id is taken only from a present third field.
  static GrblPin? tryParse(String content) {
    final line = content.trim();
    if (!line.startsWith('[PIN:') || !line.endsWith(']')) return null;

    // Body between `[PIN:` and the closing `]`.
    final body = line.substring(5, line.length - 1);
    final firstComma = body.indexOf(',');
    if (firstComma < 0) return null; // need at least port,description

    final port = body.substring(0, firstComma);
    final rest = body.substring(firstComma + 1);

    // A trailing `,P<n>` / `,E<n>` aux id is the only thing after the last
    // comma when it matches the aux-id shape; otherwise the whole remainder
    // is the description.
    final lastComma = rest.lastIndexOf(',');
    if (lastComma >= 0) {
      final tail = rest.substring(lastComma + 1);
      if (_auxIdPattern.hasMatch(tail)) {
        return GrblPin(
          port: port,
          description: rest.substring(0, lastComma),
          auxId: tail,
        );
      }
    }
    return GrblPin(port: port, description: rest);
  }

  /// Parse every `[PIN:...]` line in [lines], skipping blanks and non-PIN
  /// lines (the trailing `ok`, status frames, feedback messages).
  static List<GrblPin> parseAll(Iterable<String> lines) =>
      [for (final line in lines) tryParse(line)].whereType<GrblPin>().toList();

  static final RegExp _auxIdPattern = RegExp(r'^[PE]\d+$');

  @override
  List<Object?> get props => [port, description, auxId];

  @override
  String toString() =>
      'GrblPin($port, $description${auxId == null ? '' : ', $auxId'})';
}

/// Aux-port direction/signal type from a `$pinstate` reply line.
enum GrblPinStateType {
  analogIn('AIN'),
  analogOut('AOUT'),
  digitalIn('DIN'),
  digitalOut('DOUT');

  const GrblPinStateType(this.code);

  /// The grblHAL `$pinstate` type token.
  final String code;

  static GrblPinStateType? fromCode(String code) {
    for (final t in values) {
      if (t.code == code) return t;
    }
    return null;
  }
}

/// One pin's live state from grblHAL's `$pinstate` reply
/// (§spec:live-introspection, §road:grblhal-live-pin-state).
///
/// `$pinstate` enumerates configured pins with their current value:
/// `[PINSTATE:<type>|<description>|<id>|<mode>|<capabilities>|<state>]`. The
/// [portLabel] (the description field) carries the `P<n>`/`E<n>` addressable id
/// for an aux port, else the role description grblHAL shares with `$pins`
/// (`X home`, `Probe`, `Flood`). Either matches the live value back onto its
/// static `$pins` identity row — by [GrblPin.auxId] or [GrblPin.description].
/// [state] is `0`/`1` for a digital pin, the numeric reading for an analog
/// one, or `?` when the driver cannot read it.
///
/// The query returns empty on controllers that expose no readable state;
/// callers treat an empty reply as "no live values" and leave the rows
/// identity-only.
@immutable
class GrblPinState extends Equatable {
  /// Aux-port direction/signal type.
  final GrblPinStateType type;

  /// The description field — the `P<n>`/`E<n>` addressable id when the port is
  /// M62-M68/plugin addressable, else the role description (`X home`, `Probe`,
  /// `Flood`). The key that matches the live value onto a `$pins` row.
  final String portLabel;

  /// Current value: `0`/`1` (digital), a number (analog), or `?` (unreadable).
  final String state;

  const GrblPinState({
    required this.type,
    required this.portLabel,
    required this.state,
  });

  /// Parse a single `[PINSTATE:...]` reply line, or null if not one.
  static GrblPinState? tryParse(String content) {
    final line = content.trim();
    if (!line.startsWith('[PINSTATE:') || !line.endsWith(']')) return null;

    final body = line.substring('[PINSTATE:'.length, line.length - 1);
    final fields = body.split('|');
    if (fields.length < 2) return null;

    final type = GrblPinStateType.fromCode(fields.first);
    if (type == null) return null;

    return GrblPinState(type: type, portLabel: fields[1], state: fields.last);
  }

  /// Parse every `[PINSTATE:...]` line in [lines], skipping the rest.
  static List<GrblPinState> parseAll(Iterable<String> lines) => [
    for (final line in lines) tryParse(line),
  ].whereType<GrblPinState>().toList();

  @override
  List<Object?> get props => [type, portLabel, state];

  @override
  String toString() => 'GrblPinState(${type.code}, $portLabel, $state)';
}
