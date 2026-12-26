import 'package:bloc/bloc.dart';

import '../services/report_freshness.dart';

/// A [ReportFreshness] a test sets. Reports are on time until it says
/// otherwise.
class FakeReportFreshness extends Cubit<bool> implements ReportFreshness {
  FakeReportFreshness() : super(false);

  @override
  bool get reportsOverdue => state;

  /// Makes the reports overdue, or on time again.
  set reportsOverdue(bool value) => emit(value);

  @override
  Stream<bool> get reportsOverdueChanges => stream;
}
