import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:workbench_shell/workbench_shell.dart';

import 'window_attention.dart';

/// The toast severity of [event]: its task's type when it asks for
/// attention, the severity it states otherwise, and a success when it
/// confirms the operator's gesture.
NotificationSeverity notificationSeverityOf(OperatorEvent event) =>
    switch (event.severity) {
      UserTaskType.error => NotificationSeverity.error,
      UserTaskType.warning => NotificationSeverity.warning,
      UserTaskType.guidance || UserTaskType.info => NotificationSeverity.info,
      null => NotificationSeverity.success,
    };

/// Delivers each event published for delivery as a toast
/// (§spec:event-journal). The toast holds no record of its own: the
/// journal does, so History and the log keep the event after the toast
/// closes. Events published before it was built are not delivered again.
class JournalDelivery extends StatefulWidget {
  const JournalDelivery({
    super.key,
    required this.child,
    this.attention = const NoWindowAttention(),
  });

  final Widget child;

  /// Draws the operator to the app while its window is behind, for an
  /// event that asks for attention and for the end of a run.
  final WindowAttention attention;

  @override
  State<JournalDelivery> createState() => _JournalDeliveryState();
}

class _JournalDeliveryState extends State<JournalDelivery> {
  /// How many of the journal's entries this widget has seen, so each new
  /// one is delivered once.
  late int _seen;

  @override
  void initState() {
    super.initState();
    _seen = context.read<EventJournal>().state.entries.length;
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<EventJournal, EventJournalState>(
      listener: (context, journal) {
        final notifications = context.read<NotificationService>();
        for (final entry in journal.entries.skip(_seen)) {
          if (_attracts(entry.event)) unawaited(_attractIfBehind());
          if (!entry.event.deliver) continue;
          // owns: the delivery of the journal's events, the one toast path
          notifications.show(
            severity: notificationSeverityOf(entry.event),
            message: entry.event.summary,
          );
        }
        _seen = journal.entries.length;
      },
      child: widget.child,
    );
  }

  /// Whether [event] reaches an operator away from the window: it asks for
  /// attention, or it is how a run ended.
  static bool _attracts(OperatorEvent event) =>
      event.needsAttention || event.subject.kind == EventKind.runOutcome;

  Future<void> _attractIfBehind() async {
    if (!await widget.attention.isInFront()) await widget.attention.attract();
  }
}
