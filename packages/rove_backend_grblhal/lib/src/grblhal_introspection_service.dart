import 'dart:async';

// `MachineStatus` lives in both packages; the realtime parser returns the
// grblHAL one, so hide the domain alias here.
import 'package:cnc_machine_domain/cnc_machine_domain.dart' hide MachineStatus;
import 'package:grblhal_protocol/grblhal_protocol.dart';

import 'grblhal_answered_line.dart';
import 'grblhal_introspection_adapter.dart';

/// grblHAL live introspection for the Pins & Signals section
/// (§spec:live-introspection, §road:grblhal-pin-fill).
///
/// Three sources feed the roster:
/// - **`$pins`** — the static configured-pin identity (every assigned pin).
///   Queried once per link (pins do not change at runtime) and held. Each
///   reply replaces the roster, and the reply's own `ok` delimits it.
/// - **`Pn:`** — the realtime report's triggered-input field, already on the
///   wire at the display rate, giving live state for the fixed inputs.
/// - **`$pinstate`** — live values for every pin the controller enumerates
///   (homes, probe, limits, outputs, aux ports), re-queried each slow poll.
///
/// The `$pinstate` poll pauses while a program streams (`Run`): it is a queued
/// `$` command sharing the channel, so injecting it mid-stream would consume a
/// planner/RX slot. `Pn:` keeps the triggered inputs live during the pause.
///
/// The query replies arrive asynchronously on the same status stream; this
/// service accumulates them and rebuilds the union roster on each [enumerate]
/// via [GrblHalIntrospectionAdapter]. The model is eventually consistent: a
/// poll issues the queries and returns the best roster currently cached, so
/// the first poll after connect shows the `Pn:` vocabulary and the next
/// (a few hundred ms later, the section polls at a few Hz) shows the real
/// `$pins` identity. Parsing on the poll rather than on every status frame
/// keeps the per-frame cost off the hot path.
///
/// Everything gathered describes the controller on one link, so it is
/// held in one record under the link generation. The next link starts
/// from an empty record and asks `$pins` again (§spec:derived-state).
class GrblHalIntrospectionService implements HalIntrospectionService {
  StreamSubscription<ControllerMessage>? _subscription;

  /// Sends a query command to the controller. `$pins` / `$pinstate` cross the
  /// seam as a [SystemCommand]; the per-backend translator renders the wire
  /// string.
  final Future<bool> Function(MachineCommand) _send;

  /// The line that asks for the configured-pin identity.
  static const String _pinsQuery = r'$pins';

  /// [_pinsQuery] as an answered line is compared.
  static final String _pinsReply = GrblHalAnsweredLine.normalised(_pinsQuery);

  /// The line that asks for the live pin values.
  static const String _pinStateQuery = r'$pinstate';

  /// What the open link's controller has reported.
  final LinkHeld<_LinkPins> _held;

  final GrblRealtimeReportParser _parser = GrblRealtimeReportParser();

  /// [link] owns the generation the roster is held under.
  GrblHalIntrospectionService({
    required Stream<ControllerMessage> messageStream,
    required Future<bool> Function(MachineCommand) send,
    required ConnectionStateProvider link,
  }) : _send = send,
       _held = LinkHeld(link) {
    _subscription = messageStream.listen(_onMessage);
  }

  void _onMessage(ControllerMessage message) {
    final pins = _held.openOr(_LinkPins.new);
    if (pins == null) return;
    final content = message.content;
    // Realtime reports are the only `<...>`-wrapped frame; cache the latest.
    if (content.startsWith('<') && content.endsWith('>')) {
      pins.lastReport = content;
      return;
    }
    final pin = GrblPin.tryParse(content);
    if (pin != null) {
      pins.arriving.add(pin);
      return;
    }
    final pinState = GrblPinState.tryParse(content);
    if (pinState != null) {
      pins.states[pinState.portLabel] = pinState;
      return;
    }
    // The reply to `$pins` ends here, so the lines gathered are one whole
    // roster. A refused query wrote none.
    if (!GrblHalAnsweredLine.endsAReply(message)) return;
    final end = GrblHalAnsweredLine.replyEnd(message, _pinsReply);
    if (end == null) return;
    if (end == QueryReplyEnd.answered) pins.roster = pins.arriving;
    pins.arriving = [];
  }

  @override
  bool get canEnumerate => true;

  @override
  Future<List<IntrospectionNode>> enumerate() async {
    final pins = _held.openOr(_LinkPins.new);
    if (pins == null) return const [];
    final report = pins.lastReport;
    final parsed = report == null ? null : _parser.parseRealtimeReport(report);

    // `$pins`/`$pinstate` are queued `$` commands that share the channel and
    // consume a planner/RX slot, unlike the real-time `?`. Do not inject them
    // mid-stream: while a program runs (`Run`), skip the queries and rebuild
    // from cache. The `Pn:` field keeps the triggered inputs live in the
    // meantime; `$pinstate` resumes the moment the machine leaves `Run`.
    if (parsed?.status != MachineStatus.running) {
      // Identity is static — query `$pins` once. Live values refresh every
      // poll. Replies land asynchronously on the stream.
      // Neither query is awaited: the roster is built from what is
      // cached, and a query the link holds back shall not hold the poll.
      if (!pins.requested) {
        pins.requested = true;
        unawaited(
          _send(const SystemCommand(_pinsQuery)).then((sent) {
            // A query that never reached the wire is asked again.
            if (!sent) pins.requested = false;
          }),
        );
      }
      if (!pins.statePending) {
        pins.statePending = true;
        unawaited(
          _send(
            const SystemCommand(_pinStateQuery),
          ).whenComplete(() => pins.statePending = false),
        );
      }
    }

    return GrblHalIntrospectionAdapter.build(
      pins: pins.roster,
      signals: parsed?.pinSignals,
      pinStates: pins.states,
    );
  }

  /// Release the status-stream subscription. The service is a singleton,
  /// so this runs only at teardown.
  Future<void> dispose() async {
    await _subscription?.cancel();
    _subscription = null;
  }
}

/// What one link's controller has reported of its pins.
class _LinkPins {
  /// The raw content of the most recent realtime report (`<...>`), or null
  /// before the first report arrives.
  String? lastReport;

  /// The configured-pin identity of the last whole `$pins` reply. Empty
  /// until one lands; the roster falls back to the `Pn:` vocabulary until
  /// then.
  List<GrblPin> roster = const [];

  /// The `[PIN:` lines of the reply still arriving.
  List<GrblPin> arriving = [];

  /// Whether the `$pins` query has been issued on this link.
  bool requested = false;

  /// Whether a `$pinstate` query is still on its way to the wire. The link
  /// holds a line back while the controller's receive buffer has no room,
  /// and a second query offered meanwhile would only queue behind it.
  bool statePending = false;

  /// The latest live values from `$pinstate`, keyed by
  /// [GrblPinState.portLabel]: the aux id (`P<n>`/`E<n>`) or the role
  /// description. Empty when the controller returns nothing, leaving every
  /// row identity-only.
  final Map<String, GrblPinState> states = {};
}
