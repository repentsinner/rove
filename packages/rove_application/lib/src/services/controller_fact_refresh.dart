import 'dart:async';
import 'dart:collection';

import 'package:gcode_core/gcode_core.dart' show Point;
import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';

import '../blocs/program_execution/program_execution_bloc.dart';
import 'jog_activity.dart';

final _log = Logger('ControllerFactRefresh');

/// Keeps the controller facts the app caches in step with the controller
/// (§spec:derived-state).
///
/// The app holds copies of facts the controller owns: its settings, its
/// stored offsets and positions, and its modal state. A copy is refreshed
/// by asking the controller again whenever something could have changed
/// the fact. What could have changed it is read from what the controller
/// reports: the line a reply answers ([FactsStaleUpdate]) and a change of
/// the work offset in its status report, which follows G92 and the tool
/// length offset.
///
/// **Owed, not attempted.** A refresh is *owed* from the moment the fact
/// may have changed until its query is on the wire. The query goes out
/// only while [mayQuery] holds and no run holds the link ([watchRun]),
/// because a controller that moves refuses some queries and leaves others
/// unread, and a query sent during a run takes turns ahead of the run's
/// next line. A refresh owed then is held, and sent when [evaluate] next
/// finds the controller at rest and the run ended. A query the link
/// refuses to send stays owed.
///
/// **Fresh.** The offsets are fresh when none is owed and every offsets
/// query this refresh sent has been answered ([QueryAnsweredUpdate]). The
/// controller answers lines in order, so the answer to the last query
/// reflects every change before it, and an answer to a query the operator
/// typed earlier does not count. [refreshOffsets] waits for that, for an
/// action that reads them.
///
/// **Per link.** What is owed and which queries are unanswered are facts
/// of one link, held under its generation (§spec:memoized-derivations). A
/// query numbered on one link is neither awaited nor counted on the next,
/// and a send that completes after its link closed changes nothing the
/// open link reads.
class ControllerFactRefresh {
  ControllerFactRefresh({
    required CommunicationRepository? communicationRepository,
    required bool Function() mayQuery,
    required ConnectionStateProvider link,
    MessageDistributor? distributor,
  }) : _communicationRepository = communicationRepository,
       _mayQuery = mayQuery,
       _link = link,
       _held = LinkHeld(link) {
    if (distributor != null) {
      _subscriptions.addAll([
        distributor.factsStaleUpdates.listen(_onFactsStale),
        distributor.queryAnsweredUpdates.listen(_onQueryAnswered),
        distributor.coordinateUpdates.listen(_onCoordinates),
        distributor.firmwareWelcomeUpdates.listen((_) => _onControllerStart()),
      ]);
    }
  }

  /// How long [refreshOffsets] waits for the controller to answer.
  static const Duration defaultAnswerTimeout = Duration(seconds: 5);

  final CommunicationRepository? _communicationRepository;
  final bool Function() _mayQuery;

  /// The owner of the link. A wait for fresh offsets ends when it reports
  /// the link closed.
  final ConnectionStateProvider _link;

  /// Whether a run or a validation stream holds the link.
  bool Function() _runHoldsLink = _noRun;
  static bool _noRun() => false;
  final List<StreamSubscription<Object?>> _subscriptions = [];

  final LinkHeld<_LinkRefresh> _held;

  /// What the open link owes and awaits, or null while the link is
  /// closed. Each link starts from a record of its own.
  _LinkRefresh? get _open => _held.openOr(_LinkRefresh.new);

  final StreamController<void> _offsetsAnswered =
      StreamController<void>.broadcast(sync: true);

  /// Whether the cached offsets reflect every change the controller has
  /// reported on the open link. A closed link owes nothing.
  bool get offsetsFresh => _held.open?.offsetsFresh ?? true;

  /// Owes a refresh of the stored offsets and positions.
  void oweOffsets() {
    _open?.offsetsOwed = true;
    evaluate();
  }

  /// Owes a refresh of the modal state.
  void oweParserState() {
    _open?.parserStateOwed = true;
    evaluate();
  }

  /// Owes a refresh of every setting.
  void oweSettings() {
    _open?.settingsOwed = true;
    evaluate();
  }

  /// Owes a refresh of [setting] alone.
  void oweSetting(int setting) {
    _open?.settingOwed.add(setting);
    evaluate();
  }

  /// Holds the refreshes while [execution] has a run that holds the link,
  /// or the link's record holds a line of a run or a check-mode stream
  /// unanswered ([JogActivity.unansweredRunLines]).
  void watchExecution(
    ProgramExecutionBloc execution,
    JogActivity jogActivity,
  ) => watchRun(
    holdsLink: () =>
        execution.state.holdsLink || jogActivity.unansweredRunLines > 0,
    changes: [execution.stream, jogActivity.runLinesAnswered],
  );

  /// Holds the refreshes while [holdsLink] says a run or a validation
  /// stream holds the link, and evaluates again on each event of
  /// [changes], so a refresh owed during the run goes out when it ends.
  void watchRun({
    required bool Function() holdsLink,
    required Iterable<Stream<Object?>> changes,
  }) {
    _runHoldsLink = holdsLink;
    for (final change in changes) {
      _subscriptions.add(change.listen((_) => evaluate()));
    }
  }

  /// Sends the queries that are owed, when [mayQuery] allows and no run
  /// holds the link.
  ///
  /// The owner of the machine mode calls this whenever the mode may have
  /// changed, so a refresh owed while the controller moved goes out when it
  /// comes to rest.
  void evaluate() {
    final communication = _communicationRepository;
    final link = _open;
    if (communication == null || link == null) return;
    if (!_mayQuery() || _runHoldsLink()) return;

    // Each completion below writes to the record of the link the query
    // was sent on. Once that link has closed nothing reads the record, so
    // a send that fails late changes nothing on the link that follows.
    if (link.offsetsOwed) {
      link.offsetsOwed = false;
      final query = link.numberOffsetsQuery();
      _send(communication, const FixtureOffsetsRequestCommand(), () {
        link.unansweredOffsetsQueries.remove(query);
        link.offsetsOwed = true;
      });
    }
    if (link.parserStateOwed) {
      link.parserStateOwed = false;
      _send(
        communication,
        const ParserStateRequestCommand(),
        () => link.parserStateOwed = true,
      );
    }
    if (link.settingsOwed) {
      // The full dump answers every single setting owed too.
      link.settingsOwed = false;
      link.settingOwed.clear();
      _send(
        communication,
        const SettingsRequestCommand(),
        () => link.settingsOwed = true,
      );
    }
    final settings = link.settingOwed.toList();
    link.settingOwed.clear();
    for (final setting in settings) {
      _send(
        communication,
        SettingQueryCommand(setting),
        () => link.settingOwed.add(setting),
      );
    }
  }

  /// Owes a refresh of the offsets and completes when they are fresh.
  ///
  /// Completes false when the controller has not answered within
  /// [timeout], which includes a controller that never comes to rest. It
  /// completes false at once with no link open, and as soon as the link
  /// the refresh was owed on closes: an answer on a later link answers
  /// that link's own query.
  Future<bool> refreshOffsets({Duration timeout = defaultAnswerTimeout}) async {
    final link = _open;
    if (link == null) return false;
    bool current() => identical(_held.open, link);

    final fresh = Completer<bool>();
    void end(bool result) {
      if (!fresh.isCompleted) fresh.complete(result);
    }

    // Listen before owing: the answer can arrive in the call that sends.
    final answers = _offsetsAnswered.stream.listen((_) {
      if (!current()) {
        end(false);
      } else if (link.offsetsFresh) {
        end(true);
      }
    });
    final links = _link.connectionStateStream.listen((_) {
      if (!current()) end(false);
    });
    final timer = Timer(timeout, () {
      _log.warning(
        'Offsets not refreshed (timeoutMs: ${timeout.inMilliseconds})',
      );
      end(false);
    });
    oweOffsets();
    try {
      return await fresh.future;
    } finally {
      timer.cancel();
      await answers.cancel();
      await links.cancel();
    }
  }

  void _send(
    CommunicationRepository communication,
    MachineCommand query,
    void Function() stillOwed,
  ) {
    unawaited(
      communication
          .sendCommand(query, origin: MessageOrigin.refresh)
          .then(
            (sent) {
              if (!sent) {
                _log.warning('Refresh query not sent (query: $query)');
                stillOwed();
              }
            },
            onError: (Object error) {
              _log.severe('Refresh query failed (query: $query)', error);
              stillOwed();
            },
          ),
    );
  }

  void _onFactsStale(FactsStaleUpdate update) {
    final link = _open;
    if (link == null) return;
    if (update.allSettings) link.settingsOwed = true;
    link.settingOwed.addAll(update.settings);
    if (update.offsets) link.offsetsOwed = true;
    if (update.parserState) link.parserStateOwed = true;
    evaluate();
  }

  void _onQueryAnswered(QueryAnsweredUpdate update) {
    switch (update.query) {
      case ControllerQuery.offsets:
        // The controller answers lines in order, so this answers the
        // oldest query of the open link.
        final unanswered = _open?.unansweredOffsetsQueries;
        if (unanswered != null && unanswered.isNotEmpty) {
          unanswered.removeFirst();
        }
        _offsetsAnswered.add(null);
      // The settings repository reads these; the refresh owes no table.
      case ControllerQuery.settingsMetadata:
      case ControllerQuery.settingsGroups:
        break;
    }
  }

  /// A change of the work offset at rest follows a G92 or a tool length
  /// offset, which the offsets query reports.
  void _onCoordinates(CoordinateUpdate update) {
    final offset = update.workCoordinateOffsets;
    final link = _open;
    if (offset == null || link == null) return;
    final previous = link.workOffset;
    link.workOffset = offset;
    if (previous != null && previous != offset) oweOffsets();
  }

  /// A restart empties the controller's line buffer, so the queries in it
  /// are never answered, and it resets the offsets and the modal state.
  void _onControllerStart() {
    final link = _open;
    if (link == null) return;
    link.unansweredOffsetsQueries.clear();
    link.offsetsOwed = true;
    link.parserStateOwed = true;
  }

  /// Stops listening.
  void dispose() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    unawaited(_offsetsAnswered.close());
  }
}

/// What one link owes the cached controller facts, and which of its
/// offsets queries the controller has yet to answer.
class _LinkRefresh {
  bool offsetsOwed = false;
  bool parserStateOwed = false;
  bool settingsOwed = false;
  final Set<int> settingOwed = {};

  /// The numbers of the offsets queries sent on the link and not yet
  /// answered, oldest first.
  final Queue<int> unansweredOffsetsQueries = Queue<int>();

  int _offsetsQueriesNumbered = 0;

  /// The work offset the controller last reported on the link.
  Point? workOffset;

  /// Whether no offsets refresh is owed and the last query sent is
  /// answered.
  bool get offsetsFresh => !offsetsOwed && unansweredOffsetsQueries.isEmpty;

  /// Numbers the next offsets query of the link and records it as
  /// unanswered. A query that turns out unsent is taken back by its
  /// number, so a failure reported late cannot take back another query.
  int numberOffsetsQuery() {
    final query = ++_offsetsQueriesNumbered;
    unansweredOffsetsQueries.add(query);

    return query;
  }
}
