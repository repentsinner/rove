import 'package:rove_domain/rove_domain.dart';

import 'event_journal.dart';

/// The event tasks the journal's [entries] hold (§spec:derived-state,
/// condition tasks and event tasks).
///
/// Within a subject, attention events accumulate until a later event that
/// asks nothing closes them, such as a successful attempt after failed
/// ones, or the next run after a run's failures. Repeats of one task
/// coalesce (§spec:user-tasks): the task shows once, with the latest
/// report's content and time and the count of unacknowledged reports. A
/// task shows while any report of it is unacknowledged.
List<UserTask> attentionTasks(List<JournalEntry> entries) {
  // The open reports of each subject, by task id, oldest task first.
  final open = <EventSubject, Map<String, _Reports>>{};
  for (final entry in entries) {
    final byTask = open.putIfAbsent(entry.event.subject, () => {});
    switch (entry.event.attention) {
      case final task?:
        final reports = byTask.remove(task.id) ?? _Reports();
        byTask[task.id] = reports..add(entry);
      case null:
        byTask.clear();
    }
  }

  return [
    for (final byTask in open.values)
      for (final reports in byTask.values)
        if (reports.unacknowledged > 0)
          reports.latest.event.attention!.copyWith(
            createdAt: reports.latest.time,
            occurrences: reports.unacknowledged,
          ),
  ];
}

/// The reports of one task since its subject last closed.
class _Reports {
  late JournalEntry latest;
  int unacknowledged = 0;

  void add(JournalEntry entry) {
    latest = entry;
    if (!entry.acknowledged) unacknowledged++;
  }
}
