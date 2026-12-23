import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

/// The History panel's filters (§spec:event-journal).
enum HistoryCategory {
  /// The controller, the link, homing and jogging.
  machine('Machine'),

  /// Run outcomes, holds and tool changes, and the program's checks.
  run('Run'),

  /// Files, profiles and settings.
  application('Application');

  const HistoryCategory(this.label);

  final String label;
}

/// The History filter that shows events from [source].
HistoryCategory historyCategoryOf(UserTaskSource source) => switch (source) {
  UserTaskSource.cncConnection ||
  UserTaskSource.cncCommunication ||
  UserTaskSource.machineState ||
  UserTaskSource.machineInitialization ||
  UserTaskSource.homing ||
  UserTaskSource.jogging ||
  UserTaskSource.routes => HistoryCategory.machine,
  UserTaskSource.programExecution ||
  UserTaskSource.programValidation ||
  UserTaskSource.sanityCheck => HistoryCategory.run,
  UserTaskSource.profileManager ||
  UserTaskSource.fileManager ||
  UserTaskSource.guidance ||
  UserTaskSource.workbench => HistoryCategory.application,
};

/// One event as History lists it.
class HistoryRow extends Equatable {
  const HistoryRow({
    required this.time,
    required this.summary,
    required this.source,
    required this.askedForAttention,
    this.actions = const [],
  });

  final DateTime time;

  /// What happened, in the past tense.
  final String summary;

  final UserTaskSource source;

  /// Whether the event asked the operator to act. It stays in History
  /// after the operator acknowledges its task.
  final bool askedForAttention;

  /// The next steps its task offers, such as Show line, which History
  /// offers too after the task is acknowledged (§spec:event-journal).
  final List<UserTaskAction> actions;

  @override
  List<Object?> get props => [
    time,
    summary,
    source,
    askedForAttention,
    actions,
  ];
}

class HistoryViewState extends Equatable {
  const HistoryViewState({required this.rows, required this.filter});

  /// The events the filter shows, newest first.
  final List<HistoryRow> rows;

  /// The categories shown.
  final Set<HistoryCategory> filter;

  @override
  List<Object?> get props => [rows, filter];
}

/// The History panel's view model (§spec:event-journal).
///
/// It shapes the journal's events for the panel, and holds the one thing
/// only the UI has: which categories the operator shows.
class HistoryViewCubit extends Cubit<HistoryViewState> {
  HistoryViewCubit(this._journal)
    : super(_project(_journal.state, HistoryCategory.values.toSet())) {
    _subscription = _journal.stream.listen(
      (journal) => _show(journal, state.filter),
    );
  }

  final EventJournal _journal;
  StreamSubscription<EventJournalState>? _subscription;

  /// Shows [category] if it is hidden, and hides it if it is shown.
  void toggle(HistoryCategory category) {
    final filter = {...state.filter};
    if (!filter.remove(category)) filter.add(category);
    _show(_journal.state, filter);
  }

  void _show(EventJournalState journal, Set<HistoryCategory> filter) {
    if (!isClosed) emit(_project(journal, filter));
  }

  static HistoryViewState _project(
    EventJournalState journal,
    Set<HistoryCategory> filter,
  ) => HistoryViewState(
    filter: Set.unmodifiable(filter),
    rows: List.unmodifiable([
      for (final entry in journal.entries.reversed)
        if (filter.contains(historyCategoryOf(entry.event.source)))
          HistoryRow(
            time: entry.time,
            summary: entry.event.summary,
            source: entry.event.source,
            askedForAttention: entry.event.needsAttention,
            actions: entry.event.attention?.additionalActions ?? const [],
          ),
    ]),
  );

  @override
  Future<void> close() async {
    await _subscription?.cancel();

    return super.close();
  }
}
