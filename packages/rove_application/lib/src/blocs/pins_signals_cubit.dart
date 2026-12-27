import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:equatable/equatable.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import 'event_journal/event_journal.dart';
import 'link_keyed.dart';

final _log = Logger('PinsSignalsCubit');

/// State of the Pins & Signals section (§spec:live-introspection).
@immutable
sealed class PinsSignalsState extends Equatable {
  const PinsSignalsState();
  @override
  List<Object?> get props => const [];
}

/// No enumeration yet — section never opened, or not on a backend that
/// fills it.
class PinsSignalsInitial extends PinsSignalsState {
  const PinsSignalsInitial();
}

/// The most recent full enumeration of the live signal layer.
class PinsSignalsLoaded extends PinsSignalsState {
  final List<IntrospectionNode> nodes;
  const PinsSignalsLoaded(this.nodes);
  @override
  List<Object?> get props => [nodes];
}

/// Introspection is unavailable on this link: the last enumeration failed
/// (transport or timeout). Why is an event the journal holds, reported once
/// when introspection became unavailable (§spec:derived-state).
class PinsSignalsError extends PinsSignalsState {
  const PinsSignalsError();
}

/// Polls the controller's live signal layer for the Pins & Signals
/// section (§spec:live-introspection).
///
/// Off the display-rate status stream: refreshes the whole list with one
/// bulk enumeration at a slow rate ([pollInterval], a few Hz) and only
/// while the section is visible. Hidden means zero traffic — on LinuxCNC
/// each enumeration takes the global HAL mutex once, so the visibility
/// gate bounds that cost to when the operator is looking.
///
/// Both backends fill the list (LinuxCNC over the bridge, grblHAL from the
/// streamed status report's triggered-input field, §road:grblhal-pin-fill).
/// The should-poll gate is the introspection service's [canEnumerate]
/// capability, not a backend enum — adding a backend means registering a
/// source, never editing this cubit. The connection stream is the
/// re-evaluation clock: [canEnumerate] flips with the live connection, so
/// re-check it whenever the connection changes.
///
/// An enumeration is a fact of the link it was read on ([LinkKeyed]). The
/// list reads as [PinsSignalsInitial] once that link closes, and an
/// enumeration that finishes under another link than it started on is
/// discarded (§spec:memoized-derivations).
class PinsSignalsCubit extends Cubit<PinsSignalsState>
    with LinkKeyed<PinsSignalsState> {
  final HalIntrospectionService _introspection;
  final Duration _pollInterval;

  final ConnectionStateProvider _link;

  @override
  ConnectionStateProvider get link => _link;

  Timer? _timer;
  bool _visible = false;
  bool _polling = false;

  PinsSignalsCubit({
    required HalIntrospectionService introspectionService,
    required ConnectionStateProvider connectionProvider,
    required EventJournal eventJournal,
    Duration pollInterval = const Duration(milliseconds: 333),
  }) : _introspection = introspectionService,
       _journal = eventJournal,
       _pollInterval = pollInterval,
       _link = connectionProvider,
       super(const PinsSignalsInitial()) {
    followLink();
  }

  final EventJournal _journal;

  /// Holds introspection unavailable, and publishes why on the edge into
  /// it, so a poll that keeps failing reports once.
  void _becameUnavailable(String reason) {
    if (state is! PinsSignalsError) {
      _journal.publish(
        OperatorEvent(
          subject: const EventSubject(EventKind.pinsSignals),
          source: UserTaskSource.machineState,
          summary: 'Pin and signal enumeration failed: $reason',
        ),
      );
    }
    emit(const PinsSignalsError());
  }

  @override
  void onLinkChanged(CncConnectionState connectionState) => _evaluate();

  /// Drive from the panel's visibility: true when the Pins & Signals
  /// section is on the active tab and the panel is shown.
  void setVisible(bool visible) {
    if (_visible == visible) return;
    _visible = visible;
    _evaluate();
  }

  /// Should-poll predicate: visible and the introspection service has a
  /// live source for the current connection.
  bool get _shouldPoll => _visible && _introspection.canEnumerate;

  void _evaluate() {
    if (_shouldPoll) {
      if (_timer == null) {
        // Fetch once immediately so the section populates without waiting
        // a full interval, then on the slow cadence.
        unawaited(_poll());
        _timer = Timer.periodic(_pollInterval, (_) => unawaited(_poll()));
      }
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  Future<void> _poll() async {
    // Skip if a prior enumeration is still in flight (a slow HAL walk must
    // not pile up requests) or if conditions changed mid-cycle.
    if (_polling || !_shouldPoll) return;
    _polling = true;
    final startedOn = openLinkGeneration;
    // The answer is the started link's: on any other it is discarded.
    bool stillApplies() =>
        !isClosed && _shouldPoll && openLinkGeneration == startedOn;
    try {
      final nodes = await _introspection.enumerate();
      if (stillApplies()) emit(PinsSignalsLoaded(nodes));
    } on HalIntrospectionException catch (error) {
      _log.warning('HAL introspection failed: ${error.message}');
      if (stillApplies()) _becameUnavailable(error.message);
    } on Object catch (error) {
      _log.severe('HAL introspection error', error);
      if (stillApplies()) _becameUnavailable(error.toString());
    } finally {
      _polling = false;
    }
  }

  @override
  Future<void> close() {
    _timer?.cancel();
    return super.close();
  }
}
