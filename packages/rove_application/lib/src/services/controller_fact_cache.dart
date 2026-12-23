import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart' show Point;

import '../blocs/system_lifecycle/system_lifecycle_cubit.dart';
import '../blocs/system_lifecycle/system_lifecycle_state.dart';
import 'controller_fact_refresh.dart';

/// Holds the controller facts the controller reports only as events, and
/// discards each when the controller may have changed it
/// (§spec:derived-state).
///
/// Every consumer reads these facts here, so one rule decides how old a
/// value may be. [ControllerFactRefresh] asks for them again; this holds
/// the answers.
///
/// - Every fact is held in a [LinkFact] under the generation of the link
///   it was reported on, so it reads as absent once that link closes and
///   on the next link, and a report that arrives on a closed link is not
///   held.
/// - Every fact is discarded when the controller reports a restart: a
///   restart resets them, including one while the configuration is already
///   owed. The configuration owed again with no restart, as after a report
///   mask rewritten from another sender, changes none of them, so they
///   stay. The fixture table follows the same rule.
/// - The modal state is also unknown after a motion other than a jog and
///   after an answered line that may have changed it. grblHAL parses a jog
///   apart from the modal state.
/// - Once the modal state is discarded on an open link, its refresh is
///   owed, so the cache refills when the controller is at rest.
/// - Whether the controller gave its units is read from the communication
///   repository, which holds the scale its commands are translated with,
///   so the two cannot disagree. A units report here tells the listeners
///   to read it again only when it differs from the last one on the link.
/// - The G92 offset is taken only at rest ([SystemLifecycle.isAtRest]). A
///   program may set G92 as it runs, and the offset left at rest is the
///   one the next job inherits. A G92 answer refused away from rest owes
///   the offsets again, so the refresh asks once the machine is at rest.
class ControllerFactCache {
  ControllerFactCache({
    required MessageDistributor distributor,
    required SystemLifecycleCubit systemLifecycleCubit,
    required ConnectionStateProvider link,
    required CommunicationRepository communication,
    ControllerFactRefresh? factRefresh,
  }) : _lifecycleCubit = systemLifecycleCubit,
       _link = link,
       _communication = communication,
       _factRefresh = factRefresh {
    _subscriptions = [
      distributor.codesUpdates.listen(_onCodes),
      distributor.toolUpdates.listen(_onTool),
      distributor.fixtureOffsetUpdates.listen(_onFixtureOffset),
      distributor.tloOffsetUpdates.listen(_onToolLengthOffset),
      distributor.machineUnitsUpdates.listen(_onMachineUnits),
      distributor.factsStaleUpdates.listen(_onFactsStale),
      distributor.firmwareWelcomeUpdates.listen((_) => _forgetAll()),
      systemLifecycleCubit.stream.listen(_onLifecycle),
      link.connectionStateStream.listen((_) => _onLinkState()),
    ];
  }

  final SystemLifecycleCubit _lifecycleCubit;

  /// The owner of the link, whose generation keys every fact here.
  final ConnectionStateProvider _link;

  /// The holder of the controller's units.
  final CommunicationRepository _communication;

  /// Where the modal state, or the offsets of a refused G92 answer, are
  /// owed again on an open link, so the cache refills when the controller
  /// is at rest.
  final ControllerFactRefresh? _factRefresh;
  late final List<StreamSubscription<Object?>> _subscriptions;
  final StreamController<void> _changes = StreamController<void>.broadcast(
    sync: true,
  );

  /// The generation of the open link, or null while the link is closed.
  int? get _openGeneration => _link.openLinkGeneration;

  /// The generation the facts were last taken under, while a listener of
  /// [changes] has not been told that link is gone.
  int? _toldGeneration;

  /// The modal state the controller last reported with `$G`, or null when
  /// it is unknown.
  ActiveCodes? get modalState => _modalState.read(_openGeneration);
  final LinkFact<ActiveCodes> _modalState = LinkFact<ActiveCodes>();

  /// The G92 offset the controller reported at rest.
  Point? get g92Offset => _g92Offset.read(_openGeneration);
  final LinkFact<Point> _g92Offset = LinkFact<Point>();

  /// The tool length offset.
  double? get toolLengthOffset => _toolLengthOffset.read(_openGeneration);
  final LinkFact<double> _toolLengthOffset = LinkFact<double>();

  /// The loaded tool; zero is no tool.
  int? get toolNumber => _toolNumber.read(_openGeneration);
  final LinkFact<int> _toolNumber = LinkFact<int>();

  /// Whether the controller reported its units; null on a backend whose
  /// lengths need none.
  bool? get machineUnitsReported => _communication.machineUnitsReported;

  /// The units report the listeners were last told of on the open link.
  final LinkFact<bool> _unitsTold = LinkFact<bool>();

  /// Emits each time a fact here changes.
  Stream<void> get changes => _changes.stream;

  /// Takes a report as facts of the open link: [hold] receives its
  /// generation. A report that arrives while the link is closed is not
  /// held.
  void _take(void Function(int generation) hold) {
    final generation = _openGeneration;
    if (generation == null) return;
    hold(generation);
    _toldGeneration = generation;
    _changed();
  }

  /// Tells the listeners when the link the facts were taken on is gone,
  /// since every fact then reads as absent.
  void _onLinkState() {
    final told = _toldGeneration;
    if (told == null || told == _openGeneration) return;
    _toldGeneration = null;
    _changed();
  }

  void _onCodes(CodesUpdate update) => _take((generation) {
    _modalState.hold(update.activeCodes, generation);
    final toolNumber = _parseToolNumber(update.activeCodes);
    if (toolNumber == null) {
      _toolNumber.forget();
    } else {
      _toolNumber.hold(toolNumber, generation);
    }
  });

  void _onTool(ToolUpdate update) =>
      _take((generation) => _toolNumber.hold(update.toolNumber, generation));

  void _onFixtureOffset(FixtureOffsetUpdate update) {
    if (update.gCodeNumber != 92) return;
    final lifecycle = _lifecycleCubit.state.lifecycle;
    if (!lifecycle.isAtRest) {
      // The machine left rest between the query and its answer, so the
      // offset is still unknown and its refresh stays owed.
      if (lifecycle.isLinkOpen) _factRefresh?.oweOffsets();
      return;
    }
    _take((generation) => _g92Offset.hold(update.offset, generation));
  }

  void _onToolLengthOffset(TloOffsetUpdate update) =>
      _take((generation) => _toolLengthOffset.hold(update.offset, generation));

  void _onMachineUnits(MachineUnitsUpdate update) {
    if (_unitsTold.read(_openGeneration) == update.reported) return;
    _take((generation) => _unitsTold.hold(update.reported, generation));
  }

  void _onFactsStale(FactsStaleUpdate update) {
    if (update.parserState) _forgetModalState();
  }

  void _onLifecycle(SystemLifecycleState lifecycleState) {
    final lifecycle = lifecycleState.lifecycle;
    if (!lifecycle.isLinkOpen) {
      _forgetAll();
      return;
    }
    final moved =
        lifecycle.isOperational &&
        !lifecycle.isAtRest &&
        lifecycle.activityState is! ActivityJogging;
    if (moved) _forgetModalState();
  }

  void _forgetModalState() {
    if (modalState == null) return;
    _modalState.forget();
    _oweModalState();
    _changed();
  }

  void _oweModalState() {
    if (_lifecycleCubit.state.lifecycle.isLinkOpen) {
      _factRefresh?.oweParserState();
    }
  }

  void _forgetAll() {
    if (modalState == null &&
        g92Offset == null &&
        toolLengthOffset == null &&
        toolNumber == null) {
      return;
    }
    if (modalState != null) _oweModalState();
    _modalState.forget();
    _g92Offset.forget();
    _toolLengthOffset.forget();
    _toolNumber.forget();
    _toldGeneration = null;
    _changed();
  }

  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }

  /// The T word of [codes]: 0 for T0 (no tool), null when it has none.
  static int? _parseToolNumber(ActiveCodes codes) {
    for (final code in codes.allCodes) {
      if (code.startsWith('T')) {
        return int.tryParse(code.substring(1));
      }
    }
    return null;
  }

  /// Stops listening.
  void dispose() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    unawaited(_changes.close());
  }
}

/// Disposes [cache] when the service locator releases it.
void disposeControllerFactCache(ControllerFactCache cache) => cache.dispose();
