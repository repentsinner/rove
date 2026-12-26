/// Whether what the controller last reported still describes the machine
/// (§spec:status-report-watchdog).
///
/// Every value a status report carries ages together, so the DRO, the
/// Status panel and the 3D view read this one answer and mark their values
/// together.
abstract interface class ReportFreshness {
  /// Whether the next status report is overdue, so the values on screen
  /// are the last known ones and not current.
  bool get reportsOverdue;

  /// Emits [reportsOverdue] each time it changes.
  Stream<bool> get reportsOverdueChanges;
}
