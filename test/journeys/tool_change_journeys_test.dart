@Timeout(Duration(minutes: 2))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

import 'journey.dart';
import 'journey_app.dart';
import 'journey_target.dart';

/// The program the stop journey runs: a tool change with a move after it,
/// which would carry X on if the controller ran past the stop. LinuxCNC
/// ends a file with no program end on an error, so the program ends as an
/// operator's does.
const String _programName = 'journey_tool_change_then_move.nc';
const String _program =
    'G21 G91\n'
    'T3 M6\n'
    'G1 X-$_moveMm F$_feed\n'
    'G90\n'
    'M2\n';
const double _moveMm = 0.2;
const int _feed = 200;

/// How close, in millimetres, two readings of one position are: the
/// controller's three reported decimals.
const double _positionTolerance = 0.0015;

/// How many of the controller's reports, after the stop, show it held
/// where it stopped. Several, so a line run after the stop would have
/// shown as motion.
const int _reportsAtRest = 10;

const Duration _restTimeout = Duration(seconds: 30);

/// What the app shows of the machine, null while the link is closed.
ActivityState? _activityShown(JourneyApp app) =>
    app.lifecycle.state.lifecycle.activityState;

bool _showsToolChangeTask(JourneyApp app) => app.shownTasks.any(
  (task) => task.id == UserTaskIds.programExecutionToolChange,
);

/// @spec §spec:backend-agnostic-journeys — one journey, every target.
/// @spec §spec:program-execution — a tool change holds the run until the
/// operator confirms it, and a stop ends it there.
void main() {
  journey('connecting to a machine at a tool change shows the tool change', (
    target,
  ) async {
    // Operator task: start a tool change at the controller, then
    // connect.
    // End state: the link is open and the app shows the machine holding
    // for the new tool, as the controller reports it.
    final app = await JourneyApp.start(target);
    await target.operator.startToolChange();

    await app.openLink();
    await app.waitFor(
      (app) => _activityShown(app) is ActivityToolChanging,
      'the app to show the tool change',
    );

    // The open link's status is not compared: grblHAL's reads Tool, and
    // Rove's LinuxCNC backend reports a pending tool change as Running
    // (`linuxcnc_backend_parser.dart`), so the journey holds the backends
    // to the activity they share.
    final report = await target.oracle.report();
    expect(report.activity, ControllerActivity.toolChange, reason: '$report');
  });

  journey('a stop during a tool change ends the run as stopped with no '
      'tool-change task', (target) async {
    // Operator task: run a program that changes the tool, and stop it
    // while it holds for the new tool.
    // End state: the run ended as stopped, the app shows the machine at
    // rest and no tool-change task, and the controller rests where the
    // run stood: the move after the tool change did not run.
    final app = await JourneyApp.start(
      target,
      programs: {_programName: _program},
    );
    await target.operator.enableToolChangePause();
    await app.connect();
    final start = await target.oracle.report();
    await app.selectProgram(_programName);
    await app.awaitStartOffered();
    await app.startProgram();
    await app.waitFor(
      (app) =>
          app.execution.state is ProgramExecutionToolChange &&
          _activityShown(app) is ActivityToolChanging &&
          _showsToolChangeTask(app),
      'the run to hold at the tool change',
    );
    final held = await target.oracle.report();
    expect(held.activity, ControllerActivity.toolChange, reason: '$held');

    await app.stopProgram();

    expect(app.runEnd, isA<ProgramExecutionStopped>());
    await app.waitFor(
      (app) =>
          _activityShown(app) is ActivityIdle && !_showsToolChangeTask(app),
      'the app to show the machine at rest and no tool-change task',
    );
    final deadline = DateTime.now().add(_restTimeout);
    var rest = await target.oracle.report();
    while (!rest.idle) {
      if (DateTime.now().isAfter(deadline)) {
        fail('The controller did not come to rest. It reports $rest');
      }
      rest = await target.oracle.report();
    }
    for (var read = 0; read < _reportsAtRest; read++) {
      final later = await target.oracle.report();
      expect(later.idle, isTrue, reason: 'at rest: $rest; later: $later');
      for (final (axis, at) in later.machinePosition.indexed) {
        expect(
          at,
          closeTo(start.machinePosition[axis], _positionTolerance),
          reason: 'start: $start; later: $later',
        );
      }
    }
  });
}
