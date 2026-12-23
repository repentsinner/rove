import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart';

/// Maps grblHAL's configured-pin identity (`$pins`), streamed triggered-input
/// field (`Pn:`), and per-pin live values (`$pinstate`) into backend-neutral
/// [IntrospectionNode]s for the Pins & Signals section (SPEC
/// §spec:live-introspection).
///
/// **Roster = `$pins` identity ∪ `Pn:` live inputs.** `$pins` is the real
/// configured-pin map (every assigned pin: limits, homes, probe, toolsetter,
/// e-stop, aux ports, step outputs); each row is an [IntrospectionNode] whose
/// dotted [name] is derived from the role description. The realtime report's
/// `Pn:` field carries live state for the *inputs* among them (limits, probe,
/// e-stop) and for the control inputs (reset/feed-hold/cycle-start) and door,
/// which this controller does not list in `$pins` but which still belong on
/// the surface — those are unioned in from the known `Pn:` vocabulary so they
/// never drop.
///
/// **`$pinstate` overlays every row it covers.** grblHAL emits the same role
/// description in `$pinstate` as in `$pins`, so a `$pinstate` entry matches its
/// identity row by aux id (`P<n>`/`E<n>`) or by description — homes, probe,
/// limits, and outputs (flood/mist/spindle), not only the aux ports. For a row
/// the `Pn:` field already covers, `Pn:` stays the fast-path: it rides the
/// display-rate stream and so is the freshest value; `$pinstate` fills the rest
/// (homes, toolsetter, outputs) and serves as the pre-report value.
///
/// **Fidelity boundary (§spec:live-introspection).** A row gets a live value
/// only when a source covers it: `Pn:` for the fixed inputs, `$pinstate` for
/// every pin the query enumerates. Rows no source covers (step outputs, a pin
/// the `$pinstate` query did not return) render identity-only — `value` null.
///
/// When `$pins` has not yet arrived (or the controller does not support it),
/// the roster falls back to the `Pn:` vocabulary alone, so the section stays a
/// stable, non-empty affordance from the first poll.
abstract final class GrblHalIntrospectionAdapter {
  /// The known grblHAL `Pn:` input vocabulary as dotted neutral names paired
  /// with the [PinSignals] accessor that reports each one's asserted state.
  /// These are unioned onto the `$pins` roster: any whose dotted name a
  /// `$pins` row already produced is suppressed, the rest (door, controls,
  /// and — when `$pins` is empty — the limits/probe/e-stop) are appended as
  /// live rows.
  static final List<(String, bool Function(PinSignals))> _pnVocabulary = [
    ('limit.x', (p) => p.xLimit),
    ('limit.y', (p) => p.yLimit),
    ('limit.z', (p) => p.zLimit),
    ('probe', (p) => p.probe),
    // `door` and `safetyDoor` decode from the same `Pn:` character, so one
    // suffices.
    ('door', (p) => p.door),
    ('e-stop', (p) => p.eStop),
    ('control.reset', (p) => p.reset),
    ('control.feed-hold', (p) => p.hold),
    ('control.cycle-start', (p) => p.cycleStart),
  ];

  /// Build the union roster.
  ///
  /// [pins] is the `$pins` identity (empty before the reply, or on a
  /// controller without `$pins`). [signals] is the latest `Pn:` field (null
  /// when no report has a `Pn:` element). [pinStates] is the latest
  /// `$pinstate` result keyed by [GrblPinState.portLabel] (aux id or
  /// description); empty when the query returned nothing, leaving every row
  /// without another source identity-only.
  static List<IntrospectionNode> build({
    required List<GrblPin> pins,
    PinSignals? signals,
    Map<String, GrblPinState> pinStates = const {},
  }) {
    final nodes = <IntrospectionNode>[];
    final covered = <String>{};

    for (final pin in pins) {
      final node = _mapPin(pin, signals, pinStates);
      nodes.add(node);
      covered.add(node.name);
    }

    // Union in the `Pn:` vocabulary rows the `$pins` identity did not already
    // produce. With an empty [pins] this yields the whole vocabulary — the
    // stable pre-`$pins` fallback roster.
    for (final (name, asserted) in _pnVocabulary) {
      if (covered.contains(name)) continue;
      nodes.add(
        IntrospectionNode(
          name: name,
          kind: IntrospectionKind.pin,
          type: IntrospectionType.bit,
          direction: IntrospectionDirection.in_,
          value: _live(signals, asserted),
        ),
      );
    }

    return nodes;
  }

  /// Live `'1'`/`'0'` for a `Pn:`-covered input. A null [signals] (no report,
  /// or no `Pn:` element) reads inactive rather than dropping the row.
  static String _live(
    PinSignals? signals,
    bool Function(PinSignals) asserted,
  ) => signals != null && asserted(signals) ? '1' : '0';

  /// Map one `$pins` row to a node: derive the dotted name, type, direction,
  /// and live value (from `Pn:` for fixed inputs, `$pinstate` for every pin it
  /// enumerates, else identity-only).
  static IntrospectionNode _mapPin(
    GrblPin pin,
    PinSignals? signals,
    Map<String, GrblPinState> pinStates,
  ) {
    final d = pin.description.toLowerCase();

    IntrospectionNode bit(
      String name, {
      IntrospectionDirection direction = IntrospectionDirection.in_,
      String? value,
    }) => IntrospectionNode(
      name: name,
      kind: IntrospectionKind.pin,
      type: IntrospectionType.bit,
      direction: direction,
      value: value,
    );

    // Live value for this row: `Pn:` fast-path when [pn] covers it, else the
    // `$pinstate` overlay. See [_resolve].
    String? resolve([bool Function(PinSignals)? pn]) =>
        _resolve(pin, signals, pinStates, pn);

    // Aux ports: digital (P<n>) or analog (E<n>), in or out. Live value from
    // `$pinstate`, matched by aux id; absent → identity-only.
    if (d.contains('aux')) {
      final analog =
          d.contains('analog') || (pin.auxId?.startsWith('E') ?? false);
      final out = d.contains('out');
      final index = _trailingInt(pin.description);
      final segment = analog
          ? (out ? 'analog-out' : 'analog-in')
          : (out ? 'out' : 'in');
      return IntrospectionNode(
        name: 'aux.$segment.$index',
        kind: IntrospectionKind.pin,
        type: analog ? IntrospectionType.analog : IntrospectionType.bit,
        direction: out
            ? IntrospectionDirection.out
            : IntrospectionDirection.in_,
        value: _pinStateValue(pin, pinStates),
      );
    }

    // Step pins toggle at the step rate — a slow `$pinstate` sample is
    // meaningless, so they stay identity-only outputs.
    if (d.contains('step')) {
      return bit(
        'step.${_axis(pin.description)}',
        direction: IntrospectionDirection.out,
      );
    }
    // Homes have no `Pn:` source — live state arrives only via `$pinstate`.
    if (d.contains('home')) {
      return bit('home.${_axis(pin.description)}', value: resolve());
    }
    if (d.contains('limit')) {
      return bit(
        'limit.${_axis(pin.description)}',
        value: resolve(_axisLimit(pin.description)),
      );
    }
    if (d.contains('toolsetter')) {
      return bit('toolsetter', value: resolve());
    }
    if (d.contains('probe')) {
      return bit('probe', value: resolve((p) => p.probe));
    }
    if (d.contains('emergency stop') ||
        d.contains('e-stop') ||
        d.contains('estop')) {
      return bit('e-stop', value: resolve((p) => p.eStop));
    }
    if (d.contains('door')) {
      return bit('door', value: resolve((p) => p.door));
    }
    if (d.contains('reset')) {
      return bit('control.reset', value: resolve((p) => p.reset));
    }
    if (d.contains('feed hold')) {
      return bit('control.feed-hold', value: resolve((p) => p.hold));
    }
    if (d.contains('cycle start')) {
      return bit('control.cycle-start', value: resolve((p) => p.cycleStart));
    }
    // Dedicated outputs: live state is the commanded level from `$pinstate`.
    if (d.contains('flood')) {
      return bit(
        'coolant.flood',
        direction: IntrospectionDirection.out,
        value: resolve(),
      );
    }
    if (d.contains('mist')) {
      return bit(
        'coolant.mist',
        direction: IntrospectionDirection.out,
        value: resolve(),
      );
    }
    if (d.contains('spindle on')) {
      return bit(
        'spindle',
        direction: IntrospectionDirection.out,
        value: resolve(),
      );
    }

    // Unrecognised role: keep it as a row under a sanitised name so the
    // configured pin is still visible; overlay `$pinstate` if it covers it.
    return IntrospectionNode(
      name: d.replaceAll(RegExp(r'\s+'), '-'),
      kind: IntrospectionKind.pin,
      type: IntrospectionType.bit,
      direction: IntrospectionDirection.unknown,
      value: _pinStateValue(pin, pinStates),
    );
  }

  /// Resolve a row's live value. `Pn:` is the display-rate fast-path: when the
  /// row has a `Pn:` source ([pn] non-null) and a report has arrived, that is
  /// the freshest value. Otherwise overlay `$pinstate` (matched by aux id or
  /// description). A `Pn:` row with no report yet reads inactive `'0'`; a row
  /// with no live source at all is identity-only (null).
  static String? _resolve(
    GrblPin pin,
    PinSignals? signals,
    Map<String, GrblPinState> pinStates,
    bool Function(PinSignals)? pn,
  ) {
    if (signals != null && pn != null) return _live(signals, pn);
    return _pinStateValue(pin, pinStates) ?? (pn == null ? null : '0');
  }

  /// The `$pinstate` live value for [pin], matched by aux id (`P<n>`/`E<n>`)
  /// or, failing that, by the role description grblHAL shares between `$pins`
  /// and `$pinstate`. Null when no entry covers the pin or it is unreadable
  /// (`?`).
  static String? _pinStateValue(
    GrblPin pin,
    Map<String, GrblPinState> pinStates,
  ) {
    final state =
        pinStates[pin.auxId]?.state ?? pinStates[pin.description]?.state;
    if (state == null || state == '?') return null;
    return state;
  }

  /// Lower-cased axis segment (`x`/`y`/`z`/…) from a role description's leading
  /// axis letter, or `?` if none.
  static String _axis(String description) {
    final match = RegExp(
      r'^\s*([XYZABCUVW])',
      caseSensitive: false,
    ).firstMatch(description);
    return match == null ? '?' : match.group(1)!.toLowerCase();
  }

  /// The [PinSignals] accessor for an axis-limit row's `Pn:` state.
  static bool Function(PinSignals) _axisLimit(String description) {
    switch (_axis(description)) {
      case 'x':
        return (p) => p.xLimit;
      case 'y':
        return (p) => p.yLimit;
      case 'z':
        return (p) => p.zLimit;
      case 'a':
        return (p) => p.aLimit;
      case 'b':
        return (p) => p.bLimit;
      case 'c':
        return (p) => p.cLimit;
      default:
        return (p) => false;
    }
  }

  /// The trailing integer of a description (`Aux in 4` → `4`), or `0`.
  static String _trailingInt(String description) {
    final match = RegExp(r'(\d+)\s*$').firstMatch(description);
    return match?.group(1) ?? '0';
  }
}
