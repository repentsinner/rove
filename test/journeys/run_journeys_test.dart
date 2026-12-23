@Timeout(Duration(minutes: 3))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_ui/src/widgets/execution_control_affordances.dart';

import '../hardware/controller_test_fixture.dart' show grblHalSimGap;
import 'journey.dart';
import 'journey_app.dart';
import 'journey_capabilities.dart';
import 'journey_programs.dart';
import 'journey_target.dart';

// Home is the positive end of travel, so every program moves negative of
// where the machine rests after bring-up.

/// The feed of every program's short moves, in millimetres a minute.
const int _feed = 200;

/// How far each program moves before it blocks, in millimetres.
const double _approachMm = 0.2;

/// The program the dwell journey stops.
const String _dwellName = 'journey_dwell_then_queue.nc';

/// How long the dwell lasts. Long enough that the stop lands in it.
const Duration _dwell = Duration(seconds: 10);

/// Short moves queued behind the dwell: more lines than grblHAL's receive
/// buffer holds, so a sender is still feeding when the stop comes.
const int _queuedMoves = 150;
const double _queuedStepMm = 0.01;

/// A move, the dwell, and the queued moves.
final String _dwellThenQueue = [
  'G21 G91',
  'G1 X-$_approachMm F$_feed',
  'G4 P${_dwell.inSeconds}',
  ...List.filled(_queuedMoves, 'G1 X-$_queuedStepMm'),
  'G90',
  'M2',
  '',
].join('\n');

/// The program the fault journey runs.
const String _faultName = 'journey_probe_fault.nc';

/// A move, then a probe the controller faults on: grblHAL refuses a probe
/// toward an input that already reads triggered with an alarm before any
/// probe motion, and LinuxCNC ends a probe move that touches nothing with
/// an error. The moves after it would carry X on if the controller ran
/// past the fault.
const String _probeFault =
    'G21 G91\n'
    'G1 X-$_approachMm F$_feed\n'
    'G38.2 Z-0.5 F50\n'
    'G1 X-$_approachMm\n'
    'G1 X-$_approachMm\n'
    'G90\n'
    'M2\n';

/// How close, in millimetres, two readings of one position are: the
/// controller's three reported decimals.
const double _positionTolerance = 0.0015;

/// How many of the controller's reports, after a run ends, show it held
/// where it stopped. Several, so a line fed after the stop would have
/// reached the controller and shown as motion.
const int _reportsAtRest = 10;

const Duration _runTimeout = Duration(seconds: 60);

/// What the app shows of the machine: its activity and safety, null while
/// the link is closed.
ActivityState? _activityShown(JourneyApp app) =>
    app.lifecycle.state.lifecycle.activityState;
SafetyState? _safetyShown(JourneyApp app) =>
    app.lifecycle.state.lifecycle.safetyState;

/// The run controls the app offers, as the Run Job panel and the feed-hold
/// overlay resolve them: from the activity the controller reports, the
/// run, and the capabilities the controller's backend publishes
/// (§spec:capability-provenance).
ExecutionControlAffordances _controls(JourneyApp app) =>
    resolveExecutionControls(
      activity: _activityShown(app),
      exec: app.execution.state,
      capabilities: app.lifecycle.state.lifecycle.capabilities,
    );

/// Reads the controller until it reports itself at rest, then reads it
/// [_reportsAtRest] times more, and returns the first reading at rest.
/// Fails when a later reading shows it moving or elsewhere: the controller
/// ran a line after it came to rest.
Future<ControllerReport> _expectHeldAtRest(JourneyTarget target) async {
  final deadline = DateTime.now().add(_runTimeout);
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
        closeTo(rest.machinePosition[axis], _positionTolerance),
        reason: 'at rest: $rest; later: $later',
      );
    }
  }
  return rest;
}

/// Expects [report] to read [expected]'s machine position.
void _expectAt(ControllerReport report, ControllerReport expected, String why) {
  for (final (axis, at) in report.machinePosition.indexed) {
    expect(
      at,
      closeTo(expected.machinePosition[axis], _positionTolerance),
      reason: why,
    );
  }
}

/// The app's run states from now until the step [during] returns.
Future<List<ProgramExecutionState>> _runStatesDuring(
  JourneyApp app,
  Future<void> Function() during,
) async {
  final states = <ProgramExecutionState>[];
  final sub = app.execution.stream.listen(states.add);
  try {
    await during();
  } finally {
    await sub.cancel();
  }
  return states;
}

/// @spec §spec:backend-agnostic-journeys — one journey, every target.
/// @spec §spec:program-execution — a run ends as the controller ends it,
/// and the app claims no run it no longer owns.
void main() {
  /// Starts the square, pauses it, disconnects and connects again, and
  /// returns once the app shows the hold it joined, with the controller's
  /// reports from before the run and of the hold.
  Future<(JourneyApp, ControllerReport, ControllerReport)> holdThenReconnect(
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
    // Pause reads the capability the backend publishes while the program
    // moves the machine, so it shows once a report of the motion arrives.
    await app.waitFor(
      (app) => _controls(app).canFeedHold,
      'Pause to be offered while the program runs',
    );
    expect(_controls(app).canStop, isTrue, reason: 'Stop is offered');
    await app.pauseProgram();

    await app.disconnect();
    expect(runPhaseOf(app.execution.state), RunPhase.notRunning);
    switch (target.pacing) {
      case ProgramPacing.sender:
        expect(
          app.runEnd,
          isA<ProgramExecutionInterrupted>(),
          reason: 'the sender that owned the run has no controller to feed',
        );
      case ProgramPacing.controller:
        expect(app.runEnd, isNull, reason: 'the run goes on at the controller');
    }

    await app.connect();
    expect(
      (app.connection.state as CncConnected).backend.programPacing,
      target.pacing,
    );
    await app.waitFor(
      (app) => _activityShown(app) is ActivityHolding,
      'the app to show the hold',
    );
    // The app owns no sender-paced run on a link that did not start it,
    // and derives a controller-paced one again from the controller.
    expect(runPhaseOf(app.execution.state), switch (target.pacing) {
      ProgramPacing.sender => RunPhase.notRunning,
      ProgramPacing.controller => RunPhase.paused,
    });
    // The app can join the hold while it still decelerates, when the
    // controller ignores a cycle start, so Resume shows once it completes.
    expect(_controls(app).canStop, isTrue, reason: 'Stop is offered');
    await app.waitFor(
      (app) => _controls(app).canResume,
      'Resume to be offered',
    );
    expect(
      _activityShown(app),
      const ActivityHolding(phase: HoldPhase.complete),
    );
    expect(_controls(app).canStop, isTrue, reason: 'Stop is offered');
    // Read once the hold is complete: a hold the controller still
    // decelerates into moves on.
    final held = await target.oracle.report();
    expect(held.activity, ControllerActivity.held, reason: '$held');
    return (app, start, held);
  }

  journey('a hold the app joins resumes through the offered Resume', (
    target,
  ) async {
    // Operator task: hold a run, disconnect, connect again, and resume
    // the hold the app offers.
    // End state: the controller comes to rest and accepts motion, the app
    // shows it at rest and raises no invalid-state task. A sender-paced
    // controller finishes the lines it held, and the app claims no run of
    // its own. A controller-paced one runs the program to its end, which
    // closes the square where the run began.
    final (app, start, _) = await holdThenReconnect(target);

    final states = await _runStatesDuring(app, () async {
      // The Resume control dispatches this event (feed_hold_overlay.dart).
      app.execution.add(const ProgramExecutionResumeRequested());
      await app.waitFor(
        (app) =>
            _activityShown(app) is ActivityIdle &&
            runPhaseOf(app.execution.state) == RunPhase.notRunning,
        'the machine to come to rest and the run to end',
        timeout: _runTimeout,
      );
    });

    expect(
      app.shownTasks.map((task) => task.id),
      isNot(contains(UserTaskIds.programExecutionInvalidState)),
    );
    final rest = await _expectHeldAtRest(target);
    expect(rest.safe, isTrue, reason: '$rest');
    switch (target.pacing) {
      case ProgramPacing.sender:
        expect(
          states,
          isNot(contains(isA<ProgramExecutionRunning>())),
          reason: 'the app claims no run on a link that did not start it',
        );
      case ProgramPacing.controller:
        expect(app.runEnd, isA<ProgramExecutionCompleted>());
        _expectAt(rest, start, 'start: $start; at rest: $rest');
    }
  });

  journey('a hold the app joins stops through the offered Stop', (
    target,
  ) async {
    // Operator task: hold a run, disconnect, connect again, and stop the
    // hold the app offers.
    // End state: the controller comes to rest where the hold left it and
    // accepts motion, and the app shows it at rest and raises no
    // invalid-state task. The app claims no sender-paced run of its own,
    // and ends a controller-paced one as stopped.
    final (app, _, held) = await holdThenReconnect(target);
    final wireMark = app.written.length;

    final states = await _runStatesDuring(app, () async {
      // The Stop control dispatches this event (run_job.dart).
      app.execution.add(const ProgramExecutionStopRequested());
      await app.waitFor(
        (app) =>
            _activityShown(app) is ActivityIdle &&
            runPhaseOf(app.execution.state) == RunPhase.notRunning,
        'the machine to come to rest and the run to end',
      );
    });

    expect(
      app.shownTasks.map((task) => task.id),
      isNot(contains(UserTaskIds.programExecutionInvalidState)),
    );
    final rest = await _expectHeldAtRest(target);
    expect(rest.safe, isTrue, reason: '$rest');
    _expectAt(rest, held, 'held: $held; at rest: $rest');
    expect(
      app.programLinesAfter(wireMark, JourneyPrograms.square),
      isEmpty,
      reason: 'a line of the run went out after Stop',
    );
    switch (target.pacing) {
      case ProgramPacing.sender:
        expect(
          states,
          isNot(contains(isA<ProgramExecutionRunning>())),
          reason: 'the app claims no run on a link that did not start it',
        );
      case ProgramPacing.controller:
        expect(app.runEnd, isA<ProgramExecutionStopped>());
    }
  });

  journey(
    'a stop during a dwell ends the run as stopped and runs no more',
    (target) async {
      // Operator task: run a program that dwells with moves queued behind
      // the dwell, and stop it during the dwell.
      // End state: the run ended as stopped, the app shows the machine at
      // rest, and the controller rests where the dwell held it: no queued
      // move ran after the stop.
      final app = await JourneyApp.start(
        target,
        programs: {_dwellName: _dwellThenQueue},
      );
      await app.connect();
      final start = await target.oracle.report();
      await app.selectProgram(_dwellName);
      await app.awaitStartOffered();
      await app.startProgram();
      // The controller reaches the dwell once the approach has ended, so the
      // reading that shows X there is taken while the dwell holds.
      final dwellX = start.machinePosition.first - _approachMm;
      final deadline = DateTime.now().add(_dwell);
      while (true) {
        final report = await target.oracle.report();
        if ((report.machinePosition.first - dwellX).abs() <=
            _positionTolerance) {
          break;
        }
        if (DateTime.now().isAfter(deadline)) {
          fail('The controller did not reach the dwell. It reports $report');
        }
      }

      final stopMark = target.oracle.stopMark();
      final wireMark = app.written.length;

      await app.stopProgram();

      expect(app.runEnd, isA<ProgramExecutionStopped>());
      // grblHAL reports Idle through a dwell, so the machine at rest is no
      // evidence that the stop reached it. The controller shows it took
      // the stop, and only then is its rest read.
      await target.oracle.awaitStopTaken(stopMark);
      await app.waitFor(
        (app) => _activityShown(app) is ActivityIdle,
        'the app to show the machine at rest',
      );
      final rest = await _expectHeldAtRest(target);
      expect(
        rest.machinePosition.first,
        closeTo(dwellX, _positionTolerance),
        reason: 'start: $start; at rest: $rest',
      );
      expect(
        app.programLinesAfter(wireMark, _dwellThenQueue),
        isEmpty,
        reason: 'a line of the run went out after the stop',
      );
    },
    // The grblHAL sim takes no realtime byte while its receive buffer is
    // full: with lines queued behind the dwell, neither a status request
    // nor a reset reaches it until the dwell is over and the queued moves
    // have run, so the stop cannot land in the dwell and X runs past it. A
    // board takes realtime bytes as they arrive, so the variant runs
    // untagged on a grblHAL machine. On LinuxCNC the position is what
    // shows the stop reached the controller, so the journey keeps it
    // rather than drop it for the sim (sim/grblhal/README.md).
    targetTags: {
      JourneyTargetKind.grblHalSim: [grblHalSimGap],
    },
  );

  journey('a fault during a run ends the run in error and runs no more', (
    target,
  ) async {
    // Operator task: run a program the controller faults on partway.
    // End state: the run ended in error, the app shows the machine at
    // rest, and as safe as the controller reports itself, and the
    // controller rests where the fault stopped it: no line after the
    // fault ran.
    final app = await JourneyApp.start(
      target,
      programs: {_faultName: _probeFault},
    );
    await app.connect();
    final start = await target.oracle.report();
    final errorMark = target.oracle.errors.length;
    await app.selectProgram(_faultName);
    await app.awaitStartOffered();
    await app.startProgram();

    // Where the app feeds the lines, the wire after the controller's alarm
    // shows whether the app stopped feeding: a controller that rejects
    // lines after an alarm moves no more either way. The oracle reads the
    // alarm on the app's link, so the wire is marked as it arrives.
    int? alarmAt;
    if (target.pacing == ProgramPacing.sender) {
      await app.waitFor(
        (app) => target.oracle.errors.length > errorMark,
        "the controller's alarm",
        timeout: _runTimeout,
      );
      alarmAt = app.written.length;
    }
    await app.waitFor(
      (app) => app.runEnd != null,
      'the run to end',
      timeout: _runTimeout,
    );

    expect(app.runEnd, isA<ProgramExecutionError>());
    final rest = await _expectHeldAtRest(target);
    expect(
      rest.machinePosition.first,
      closeTo(start.machinePosition.first - _approachMm, _positionTolerance),
      reason: 'start: $start; at rest: $rest',
    );
    await app.waitFor(
      (app) =>
          _activityShown(app) is ActivityIdle &&
          (_safetyShown(app) is SafetyOk) == rest.safe,
      'the app to show the machine at rest, as safe as the controller '
      'reports itself ($rest)',
    );
    switch (target.pacing) {
      case ProgramPacing.sender:
        // grblHAL alarms on the probe, and the oracle reads the alarm on
        // the app's link, so the app's code is checked against the
        // controller's.
        final raised = target.oracle.errors.skip(errorMark);
        expect(
          app.runEnd,
          isA<ProgramExecutionError>().having(
            (ended) => ended.alarmCode,
            'alarmCode',
            isNotNull,
          ),
        );
        final code = (app.runEnd! as ProgramExecutionError).alarmCode;
        expect(raised, contains(startsWith('ALARM:$code')));
        expect(
          app.programLinesAfter(alarmAt!, _probeFault),
          isEmpty,
          reason: 'a line of the run went out after the alarm',
        );
      case ProgramPacing.controller:
        // The bridge hands each error to the session whose status request
        // drains it, and the app's session polls throughout the run, so
        // the oracle may not hold the error. The position above shows the
        // controller stopped at the fault.
        break;
    }

    // The operator clears what the fault left, through the app, where the
    // controller reports it locked: grblHAL holds the alarm until an
    // unlock, and LinuxCNC's interpreter is idle and accepts motion.
    if (!rest.safe) {
      await app.getIt<CommunicationRepository>().sendCommand(
        const UnlockCommand(),
      );
    }
    await app.waitFor(
      (app) =>
          _activityShown(app) is ActivityIdle &&
          _safetyShown(app) is SafetyOk &&
          app.execution.state is ProgramExecutionIdle,
      'the machine to be idle and unlocked, and the run to settle',
    );
    final cleared = await target.oracle.report();
    expect(cleared.safe, isTrue, reason: '$cleared');
  });
}
