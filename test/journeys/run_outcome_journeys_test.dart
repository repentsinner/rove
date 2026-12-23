@Timeout(Duration(minutes: 3))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

import 'journey.dart';
import 'journey_app.dart';
import 'journey_journal.dart';
import 'journey_programs.dart';
import 'journey_target.dart';

/// How close, in millimetres, two readings of one position are: the
/// controller's three reported decimals.
const double _positionTolerance = 0.0015;

/// How many lines the line a stopped run names may stand behind the line
/// the controller's rest position lies on: a machine that rests at the
/// end of one move reads as at the start of the next. It may stand ahead
/// by no more than the controller's own report does
/// ([JourneyTarget.reportedLineLead]): past that, the app would be naming
/// a line the controller had only queued.
const int _linesBehind = 1;

const Duration _runTimeout = Duration(seconds: 60);

/// Starts the square, and returns once the controller has reached
/// [JourneyPrograms.squareUnderWay], with the controller's report from
/// before the run.
Future<(JourneyApp, ControllerReport)> _squareUnderWay(
  JourneyTarget target,
) async {
  final app = await JourneyApp.start(
    target,
    programs: {JourneyPrograms.squareName: JourneyPrograms.square},
  );
  await app.connect();
  final start = await target.oracle.report();
  await app.selectProgram(JourneyPrograms.squareName);
  await app.awaitStartOffered();
  await app.startProgram();
  await app.awaitLine(JourneyPrograms.squareUnderWay);
  return (app, start);
}

/// Reads the controller until it reports itself at rest.
Future<ControllerReport> _atRest(JourneyTarget target) async {
  final deadline = DateTime.now().add(_runTimeout);
  while (true) {
    final report = await target.oracle.report();
    if (report.idle) return report;
    if (DateTime.now().isAfter(deadline)) {
      fail('The controller did not come to rest. It reports $report');
    }
  }
}

/// @spec §spec:backend-agnostic-journeys — one journey, every target.
/// @spec §spec:derived-state — a run ends in idle and publishes how it
/// ended.
/// @spec §spec:event-journal — the run's failures reach the journal as
/// tasks, and the next run's start closes them.
void main() {
  journey('a run that completes ends in idle and says so once the '
      'controller is done', (target) async {
    // Operator task: run the square to its end.
    // End state: the app publishes that the run completed and is idle, and
    // the controller, read once the app says so, rests where the square
    // began: the app said so only once the motion was done.
    final app = await JourneyApp.start(
      target,
      programs: {JourneyPrograms.squareName: JourneyPrograms.square},
    );
    await app.connect();
    final start = await target.oracle.report();
    await app.selectProgram(JourneyPrograms.squareName);
    await app.awaitStartOffered();
    await app.startProgram();

    await app.waitFor(
      (app) => app.runOutcome != null,
      'the run outcome',
      timeout: _runTimeout,
    );
    final atOutcome = await target.oracle.report();

    expect(app.runOutcome, 'Completed ${JourneyPrograms.squareName}');
    expect(app.execution.state, isA<ProgramExecutionIdle>());
    expect(atOutcome.idle, isTrue, reason: 'at the outcome: $atOutcome');
    for (final (axis, at) in atOutcome.machinePosition.indexed) {
      expect(
        at,
        closeTo(start.machinePosition[axis], _positionTolerance),
        reason: 'start: $start; at the outcome: $atOutcome',
      );
    }
  });

  journey('a run the operator stops says the line the controller stopped '
      'on, and its task shows that line', (target) async {
    // Operator task: run the square and stop it at the app partway along
    // its first side.
    // End state: the run's outcome names the line the controller rests
    // on, read from where it put the machine, and the stopped run's task
    // offers Show line at that line.
    final (app, start) = await _squareUnderWay(target);
    final wireMark = app.written.length;

    await app.stopProgram();

    await app.waitFor((app) => app.runOutcome != null, 'the run outcome');
    expect(
      app.runOutcome,
      startsWith('Stopped ${JourneyPrograms.squareName} at line'),
    );
    await app.waitFor(
      (app) => app.taskTitled('Run Stopped') != null,
      'the stopped task',
    );
    final showLine = app
        .taskTitled('Run Stopped')!
        .additionalActions
        .where((action) => action.label == 'Show line')
        .single;
    final shownLine = showLine.programLine!;
    expect(app.runOutcome, endsWith('at line ${shownLine + 1}'));

    final rest = await _atRest(target);
    expect(
      app.programLinesAfter(wireMark, JourneyPrograms.square),
      isEmpty,
      reason: 'a line of the run went out after Stop',
    );
    final restLine = JourneyPrograms.squareLineAt(
      startX: start.machinePosition.first,
      x: rest.machinePosition.first,
    );
    expect(
      restLine,
      isNotNull,
      reason: 'the stop lands on the first side: start $start, rest $rest',
    );
    expect(
      shownLine,
      inInclusiveRange(
        restLine! - _linesBehind,
        restLine + target.reportedLineLead,
      ),
      reason:
          'the app names 0-based line $shownLine, and the controller rests '
          'on line $restLine: start $start, rest $rest',
    );
  });

  journey('a run the operator stops at the controller asks for attention, '
      'and the next start closes it', (target) async {
    // Operator task: run the square, stop it at the controller (a reset on
    // grblHAL, an emergency stop on LinuxCNC), recover through the task the
    // app offers for the machine's safety, and start the program again.
    // End state: the run ended as the backend ends a run so stopped, and
    // the backend's task for it asked for attention. The next start runs
    // at the controller and closes that task.
    final (app, _) = await _squareUnderWay(target);

    await target.operator.stopUnderRun();
    await app.waitFor((app) => app.runEnd != null, 'the run to end');
    expect(
      target.endedByStopUnderRun(app.runEnd!),
      isTrue,
      reason: 'the run ended as ${app.runEnd}',
    );
    await app.waitFor(
      (app) => app.shownTasks.any(target.asksAfterStopUnderRun),
      "the backend's task for the stopped run",
    );

    await app.recoverThroughTasks();
    await app.awaitStartOffered();
    await app.startProgram();

    expect(
      app.shownTasks.where(target.asksAfterStopUnderRun),
      isEmpty,
      reason: 'the next start closes the stopped run\'s task',
    );
    final deadline = DateTime.now().add(_runTimeout);
    var running = await target.oracle.report();
    while (running.activity != ControllerActivity.moving) {
      if (DateTime.now().isAfter(deadline)) {
        fail('The controller did not run the program again: $running');
      }
      running = await target.oracle.report();
    }
    expect(running.safe, isTrue, reason: '$running');
  });
}
