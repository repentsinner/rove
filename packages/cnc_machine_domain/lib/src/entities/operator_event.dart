import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

import 'user_task.dart';

/// What kind of thing an operator event is about (§spec:event-journal,
/// §spec:closed-set-value-typing). Events of one subject supersede each
/// other, so a closed set keeps two reporters from meeting on one subject
/// by accident.
enum EventKind {
  /// The link to the controller.
  connection,

  /// The failures of the run in progress.
  run,

  /// How the last run ended.
  runOutcome,

  /// A homing attempt that ran past its time.
  homingDeadline,

  /// One operation that can fail and be tried again, keyed by its task.
  operation,

  /// A profile operation that succeeded.
  profileOperation,

  /// A drive to one destination, keyed by the destination.
  routeDrive,

  /// The calculation of the routes.
  routeCalculation,

  /// The controller's setting metadata.
  settingsMetadata,

  /// The controller's alarm and error code tables.
  codeTables,

  /// The live pins and signals.
  pinsSignals,

  /// An action the operator took from a task.
  taskAction,

  /// A copy of the log.
  logCopy,
}

/// What an operator event is about: its [kind], and for a kind with
/// several occurrences, the [key] that tells them apart.
@immutable
class EventSubject extends Equatable {
  const EventSubject(this.kind, [this.key]);

  final EventKind kind;
  final String? key;

  @override
  List<Object?> get props => [kind, key];

  @override
  String toString() => key == null ? kind.name : '${kind.name}:$key';
}

/// Something that happened, stated for the operator (§spec:event-journal).
///
/// An owner or a use case publishes an event to the event journal, which
/// records when it happened. An event is true of its time and of nothing
/// later, so it is never shown as a statement about now
/// (§spec:derived-state, projections and events).
@immutable
class OperatorEvent extends Equatable {
  const OperatorEvent({
    required this.subject,
    required this.source,
    required this.summary,
    this.attention,
    this.deliver = false,
    UserTaskType? severity,
  }) : _severity = severity;

  /// What the event is about. A later event with the same subject
  /// supersedes this one, such as a successful connection after a failed
  /// one, so this event's task no longer shows.
  final EventSubject subject;

  /// The subsystem that reports it.
  final UserTaskSource source;

  /// What happened, in the past tense, for History and the log.
  final String summary;

  /// The task the operator reviews while the event is unacknowledged, or
  /// null for an event that asks nothing of them.
  final UserTask? attention;

  /// Whether a toast delivers it to the operator's attention when it is
  /// published (§spec:event-journal): the confirmation of the operator's own
  /// gesture, or a failure that needs them. The toast holds no record of its
  /// own; the journal does.
  final bool deliver;

  final UserTaskType? _severity;

  /// How serious it is, for its toast and its log line: its task's type
  /// when it asks for attention, otherwise the severity it was published
  /// with, such as a warning for a refused gesture. Null for an event that
  /// reads as routine, such as a confirmation.
  UserTaskType? get severity => attention?.type ?? _severity;

  /// Whether the operator needs to act on it.
  bool get needsAttention => attention != null;

  @override
  List<Object?> get props => [
    subject,
    source,
    summary,
    attention,
    deliver,
    _severity,
  ];
}
