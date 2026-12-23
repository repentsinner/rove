@Timeout(Duration(minutes: 2))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart' show MachineStateCubit;
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';

import 'journey.dart';
import 'journey_app.dart';
import 'journey_journal.dart';
import 'journey_target.dart';

/// The program the operator runs.
const String _programName = 'journey_dwell.nc';

/// Longer than the watchdog's staleness threshold, so a gap in the status
/// reports would show.
const Duration _dwell = Duration(seconds: 6);

/// How far the program moves before the dwell, in millimetres. Home is
/// the positive end of travel, so the move is negative.
const double _stepMm = 0.2;

/// A short move, the dwell, and the move back to where the run started.
/// LinuxCNC ends a file with no program end on an error and drops the
/// moves it has not begun, so the program ends as an operator's does.
final String _program =
    'G21 G91\n'
    'G1 X-$_stepMm F200\n'
    'G4 P${_dwell.inSeconds}\n'
    'G1 X$_stepMm\n'
    'G90\n'
    'M2\n';

/// How close, in millimetres, two readings of one position are.
const double _positionTolerance = 0.0015;

const Duration _runTimeout = Duration(seconds: 60);

/// How long the controller may take to reach the dwell. Shorter than the
/// dwell, so a reading that meets it was taken while the dwell held.
const Duration _dwellReachedTimeout = Duration(seconds: 4);

/// Reads the controller until it reports X one step from [start], where
/// only the dwell holds it: the program returns as soon as the dwell
/// ends. Fails when it does not get there in time.
Future<void> _awaitDwell(JourneyTarget target, ControllerReport start) async {
  final dwellX = start.machinePosition.first - _stepMm;
  final deadline = DateTime.now().add(_dwellReachedTimeout);
  while (true) {
    final report = await target.oracle.report();
    if ((report.machinePosition.first - dwellX).abs() <= _positionTolerance) {
      return;
    }
    if (DateTime.now().isAfter(deadline)) {
      fail(
        'The controller did not report X at $dwellX within '
        '$_dwellReachedTimeout of the start. It reports $report',
      );
    }
  }
}

void main() {
  /// @spec §spec:backend-agnostic-journeys — one journey, every target.
  /// @spec §spec:status-report-watchdog — a controller that dwells keeps
  /// reporting, so a long dwell is not a stale link.
  journey('a dwell longer than the staleness threshold shows no stale link', (
    target,
  ) async {
    // End state: the controller ran the program, the run completes, the
    // app never showed a stale link, and the controller is idle where the
    // run started.
    final app = await JourneyApp.start(
      target,
      programs: {_programName: _program},
    );
    await app.connect();
    expect(
      app.getIt<MachineStateCubit>().watchdog.stalenessThreshold,
      lessThan(_dwell),
    );
    final before = await target.oracle.report();
    final errorMark = target.oracle.errors.length;
    await app.selectProgram(_programName);
    await app.awaitStartOffered();

    var staleSeen = false;
    final tasks = app.getIt<UserTasksCubit>().stream.listen((shown) {
      if (shown.any((task) => task.id == UserTaskIds.transportStale)) {
        staleSeen = true;
      }
    });
    try {
      await app.startProgram();
      // A reading before and after cannot tell a run from none, because
      // the program ends where it began.
      await _awaitDwell(target, before);
      await app.waitFor(
        (app) => app.runOutcome != null,
        'the run outcome',
        timeout: _runTimeout,
      );
    } finally {
      await tasks.cancel();
    }

    expect(app.runOutcome, 'Completed $_programName');
    expect(staleSeen, isFalse);
    final after = await target.oracle.report();
    expect(after.idle, isTrue, reason: '$after');
    for (final (axis, at) in after.machinePosition.indexed) {
      expect(
        at,
        closeTo(before.machinePosition[axis], _positionTolerance),
        reason: 'before: $before; after: $after',
      );
    }
    // Weak on LinuxCNC: the bridge hands each error to the session whose
    // status request drains it, and the app's session polls throughout
    // the run. This catches an error only when the oracle's own reads drew
    // it, so it does not show the controller raised none.
    expect(target.oracle.errors.skip(errorMark), isEmpty);
  });
}
