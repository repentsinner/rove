@Timeout(Duration(minutes: 3))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';

import 'journey.dart';
import 'journey_app.dart';
import 'journey_capabilities.dart';
import 'journey_target.dart';

/// Where the slow move starts, in machine millimetres on X: near home,
/// which is the positive end of travel, so the move fits going out.
const double _slowMoveStartX = -2;

/// The slow move's length in millimetres and its feed in millimetres a
/// minute: about four seconds.
const double _slowMoveMm = 10;
const int _slowMoveFeed = 150;

/// The program out along X: one motion command, so Progress over the
/// program is the fraction of the move.
const String _outName = 'journey_slow_move_out.nc';
const String _out = 'G21 G91\nG1 X-$_slowMoveMm F$_slowMoveFeed\nG90\nM2\n';

/// The program the elapsed-time journey runs: a long move out and back,
/// in so few lines that the controller's receive buffer never fills. The
/// grblHAL sim reads a status request only after the lines queued ahead of
/// it, so a program of many short lines leaves the app without a report
/// long enough to call the link stale, which a board does not
/// (sim/grblhal/README.md). The 0-based file line of the move out.
const String _longMoveName = 'journey_long_move.nc';
const String _longMove = 'G21 G91\nG1 X-5 F60\nG1 X5\nG90\nM2\n';
const int _longMoveOut = 1;

/// How many distinct values Progress takes along the slow move, at least.
/// The panel reads the move four times a second over about four seconds;
/// Progress that moves only line by line takes at most two values strictly
/// inside the program.
const int _movingReads = 8;

/// How many runs the never-backwards journey watches. Progress went
/// backwards once at the start of a run and not on the next, so one run
/// proves little.
const int _runs = 5;

/// How far Progress may stand ahead of the fraction of the move the
/// controller reports it has made, read after it: the controller's three
/// reported decimals over the move, with room to spare.
const double _aheadTolerance = 0.01;

const Duration _runTimeout = Duration(seconds: 60);

/// The Progress the run panel shows while a run executes: the move's
/// progress, or the line-based progress without it.
double? _shownProgress(RunJobViewState state) =>
    switch (state.programExecutionState) {
      final ProgramExecutionRunning running =>
        state.moveProgress ?? running.progress,
      _ => null,
    };

/// Watches a run until it ends, and returns every Progress the panel
/// emitted, in order. Each time the step reads the panel, it reads the
/// controller after it, and fails when Progress stands ahead of [made],
/// the fraction of the move the controller's machine X shows done: Progress follows the controller's machine, not the app's account
/// of the program.
Future<({List<double> emitted, List<double> read})> _watchRun(
  JourneyApp app,
  double Function(double x) made,
) async {
  final emitted = <double>[];
  final sub = app.runJob.stream.listen((state) {
    if (_shownProgress(state) case final progress?) emitted.add(progress);
  });
  final read = <double>[];
  try {
    await app.startProgram();
    final deadline = DateTime.now().add(_runTimeout);
    while (app.execution.state is ProgramExecutionRunning) {
      if (DateTime.now().isAfter(deadline)) fail('The run did not end');
      final shown = _shownProgress(app.runJob.state);
      final after = await app.target.oracle.report();
      if (shown == null) continue;
      read.add(shown);
      final done = made(after.machinePosition.first);
      expect(
        shown,
        lessThanOrEqualTo(done + _aheadTolerance),
        reason:
            'Progress $shown stands ahead of the path the controller has '
            'made, $done, read after it: $after',
      );
    }
  } finally {
    await sub.cancel();
  }
  return (emitted: emitted, read: read);
}

/// @spec §spec:backend-agnostic-journeys — one journey, every target.
/// @spec §spec:run-job-panel — Progress advances along the active move
/// and never goes backwards, and the panel shows a run's elapsed time only
/// when one link carried the whole run.
void main() {
  journey('Progress advances along a slow linear move, as far as the '
      'controller has moved', (target) async {
    // Operator task: run a program of one slow move and watch Progress.
    // End state: Progress took many values inside the move, not only one
    // per line, and never stood ahead of the move the controller reports.
    final app = await JourneyApp.start(target, programs: {_outName: _out});
    await target.operator.moveTo(x: _slowMoveStartX);
    await app.connect();
    await app.selectProgram(_outName);
    await app.awaitStartOffered();

    final (:read, emitted: _) = await _watchRun(
      app,
      (x) => (_slowMoveStartX - x) / _slowMoveMm,
    );

    final along = {
      for (final p in read)
        if (p > 0 && p < 1) p,
    };
    expect(
      along.length,
      greaterThan(_movingReads),
      reason: 'Progress read during the run: $read',
    );
  });

  journey('Progress never goes backwards, run after run', (target) async {
    // Operator task: select the slow move once, and run it several times
    // without selecting it again.
    // End state: in every run, each Progress the panel emitted is at least
    // the one before it, and none stood ahead of the move the controller
    // reports. A run starts from what the run before it left in the panel,
    // so selecting the program before each run could hide the defect. Each
    // run starts where the last ended, a move further from home.
    final app = await JourneyApp.start(target, programs: {_outName: _out});
    await target.operator.moveTo(x: _slowMoveStartX);
    await app.connect();
    await app.selectProgram(_outName);

    for (var run = 1; run <= _runs; run++) {
      await app.awaitStartOffered();
      final startX = _slowMoveStartX - (run - 1) * _slowMoveMm;

      final (:emitted, read: _) = await _watchRun(
        app,
        (x) => (startX - x) / _slowMoveMm,
      );

      for (var i = 1; i < emitted.length; i++) {
        expect(
          emitted[i],
          greaterThanOrEqualTo(emitted[i - 1]),
          reason: 'run $run, Progress shown in order: $emitted',
        );
      }
      await app.waitFor(
        (app) => app.lifecycle.state.lifecycle.activityState is ActivityIdle,
        'the machine at rest after run $run',
      );
    }
  });

  journey('a run seen again after a reconnect shows no elapsed time', (
    target,
  ) async {
    // Operator task: start a long move, disconnect partway, and connect
    // again.
    // End state: the panel showed the elapsed time while one link carried
    // the run, and shows none after the reconnect. A controller-paced run
    // goes on at the controller and shows again. A sender-paced run ended
    // as interrupted when its link closed, and the app claims no run.
    final app = await JourneyApp.start(
      target,
      programs: {_longMoveName: _longMove},
    );
    await app.connect();
    await app.selectProgram(_longMoveName);
    await app.awaitStartOffered();
    await app.startProgram();
    await app.awaitLine(_longMoveOut);
    expect(app.runJob.state.elapsedObserved, isTrue);

    await app.disconnect();
    await app.connect();

    switch (target.pacing) {
      case ProgramPacing.controller:
        await app.waitFor(
          (app) => app.execution.state is ProgramExecutionRunning,
          'the run to show again',
        );
        final report = await target.oracle.report();
        expect(
          report.activity,
          ControllerActivity.moving,
          reason: 'the run goes on at the controller: $report',
        );
      case ProgramPacing.sender:
        expect(app.runEnd, isA<ProgramExecutionInterrupted>());
        expect(runPhaseOf(app.execution.state), RunPhase.notRunning);
    }
    expect(app.runJob.state.elapsedObserved, isFalse);
  }, needs: {JourneyCapability.joinRunning});
}
