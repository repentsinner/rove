import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';

import 'attention_tasks.dart';

final _log = Logger('EventJournal');

/// One recorded event: when it happened, and whether the operator has
/// acknowledged it.
class JournalEntry extends Equatable {
  const JournalEntry({
    required this.event,
    required this.time,
    this.acknowledged = false,
  });

  final OperatorEvent event;
  final DateTime time;

  /// An operator fact: the operator has seen this event. It changes no
  /// machine fact, and the entry stays in the journal.
  final bool acknowledged;

  JournalEntry get asAcknowledged =>
      JournalEntry(event: event, time: time, acknowledged: true);

  @override
  List<Object?> get props => [event, time, acknowledged];
}

/// The session's events, oldest first.
class EventJournalState extends Equatable {
  const EventJournalState([this.entries = const []]);

  final List<JournalEntry> entries;

  @override
  List<Object?> get props => [entries];
}

/// The single entry point for operator events (§spec:event-journal).
///
/// An owner or a use case publishes an event here, and every surface that
/// shows an event reads it from here: the log, History and the Tasks panel.
/// The journal holds the running session's events and acknowledgements.
class EventJournal extends Cubit<EventJournalState> {
  EventJournal({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now,
      super(const EventJournalState());

  final DateTime Function() _clock;

  /// Records [event] at the current time, and logs one line for it.
  void publish(OperatorEvent event) {
    if (isClosed) return;
    _log.log(
      _levelOf(event),
      'operator event subject=${event.subject} '
      'source=${event.source.name} '
      'task=${event.attention?.id ?? '-'}: ${event.summary}',
    );
    emit(
      EventJournalState([
        ...state.entries,
        JournalEntry(event: event, time: _clock()),
      ]),
    );
  }

  /// Records that the operator has seen the event whose task has [taskId].
  /// A task the operator may not dismiss stays until a later event of its
  /// subject supersedes it.
  void acknowledge(String taskId) {
    if (isClosed) return;
    bool names(JournalEntry entry) =>
        !entry.acknowledged &&
        entry.event.attention?.id == taskId &&
        entry.event.attention!.dismissible;
    if (!state.entries.any(names)) return;
    emit(
      EventJournalState([
        for (final entry in state.entries)
          names(entry) ? entry.asAcknowledged : entry,
      ]),
    );
  }

  /// Publishes [summary] as the event that supersedes the unacknowledged
  /// event holding [taskId], such as a retry of the operation that failed.
  /// It goes under the held event's subject, so the failure's task no
  /// longer shows. With no such event held it publishes nothing, so an
  /// attempt that follows no failure leaves no entry.
  void supersedeTask(
    String taskId, {
    required UserTaskSource source,
    required String summary,
  }) {
    if (!holdsTask(taskId)) return;
    final held = state.entries.lastWhere(
      (entry) => entry.event.attention?.id == taskId,
    );
    supersedeSubject(held.event.subject, source: source, summary: summary);
  }

  /// Publishes [summary] under [subject] when the subject shows a task,
  /// closing every attention event of it: the run's failures when the next
  /// run starts, for example. With none showing it publishes nothing, so
  /// the moment leaves no entry.
  void supersedeSubject(
    EventSubject subject, {
    required UserTaskSource source,
    required String summary,
  }) {
    if (_tasksOf(subject).isEmpty) return;
    publish(OperatorEvent(subject: subject, source: source, summary: summary));
  }

  /// Whether the journal shows the task with [taskId].
  bool holdsTask(String taskId) =>
      attentionTasks(state.entries).any((task) => task.id == taskId);

  /// The tasks [subject] shows. Subjects are derived independently, so the
  /// subject's own entries decide.
  List<UserTask> _tasksOf(EventSubject subject) => attentionTasks([
    for (final entry in state.entries)
      if (entry.event.subject == subject) entry,
  ]);

  static Level _levelOf(OperatorEvent event) => switch (event.severity) {
    UserTaskType.error => Level.SEVERE,
    UserTaskType.warning => Level.WARNING,
    _ => Level.INFO,
  };
}
