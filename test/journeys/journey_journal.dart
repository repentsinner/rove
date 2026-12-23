import 'package:rove_application/rove_application.dart';

import 'journey_app.dart';

/// The event journal of a [JourneyApp] (§spec:event-journal).
extension JourneyJournal on JourneyApp {
  EventJournal get journal => getIt<EventJournal>();

  /// The summaries of the journal's events, oldest first.
  List<String> get eventSummaries => [
    for (final entry in journal.state.entries) entry.event.summary,
  ];

  /// The summary of the newest run outcome, or null while no run has
  /// ended.
  String? get runOutcome => journal.state.entries
      .where((entry) => entry.event.subject == runOutcomeSubject)
      .lastOrNull
      ?.event
      .summary;
}
