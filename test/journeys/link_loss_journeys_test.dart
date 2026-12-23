@Timeout(Duration(minutes: 3))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

import 'journey.dart';
import 'journey_app.dart';
import 'journey_capabilities.dart';
import 'journey_programs.dart';
import 'journey_target.dart';

/// The link boundary's invariants hold within this long of the link
/// closing (§spec:derived-state).
const Duration _linkLossDeadline = Duration(seconds: 1);

/// How long a run has to end once the controller is stopped under it.
const Duration _stopOutcomeTimeout = Duration(seconds: 10);

/// How long the controller has to come to rest: a controller-paced run
/// goes on to its end after its link closes.
const Duration _restTimeout = Duration(seconds: 60);

/// What the app shows of the machine: its activity and safety, null while
/// the link is closed.
ActivityState? _activityShown(JourneyApp app) =>
    app.lifecycle.state.lifecycle.activityState;
SafetyState? _safetyShown(JourneyApp app) =>
    app.lifecycle.state.lifecycle.safetyState;

/// Whether the Tasks panel shows the lost link.
bool _showsLinkLost(JourneyApp app) => app.shownTasks.any(
  (task) => task.id == UserTaskIds.communicationDisconnected,
);

/// Starts the square, and returns once the run is under way.
Future<JourneyApp> _startSquare(JourneyTarget target) async {
  final app = await JourneyApp.start(
    target,
    programs: {JourneyPrograms.squareName: JourneyPrograms.square},
  );
  await app.connect();
  await app.selectProgram(JourneyPrograms.squareName);
  await app.awaitStartOffered();
  await app.startProgram();
  await app.awaitLine(JourneyPrograms.squareUnderWay);
  return app;
}

/// Reads the controller until it reports itself at rest, and returns that
/// reading.
Future<ControllerReport> _awaitRest(JourneyTarget target) async {
  final deadline = DateTime.now().add(_restTimeout);
  while (true) {
    final report = await target.oracle.report();
    if (report.idle) return report;
    if (DateTime.now().isAfter(deadline)) {
      fail('The controller did not come to rest. It reports $report');
    }
  }
}

/// @spec §spec:backend-agnostic-journeys — one journey, every target.
/// @spec §spec:derived-state — the link boundary: a link that closes under
/// a run, and a controller stopped under one.
void main() {
  journey('a link lost under a run shows the loss and ends the run', (
    target,
  ) async {
    // Operator task: run a program, and lose the link partway, as a cable
    // pulled would, with no disconnect asked for.
    // End state: within a second the app shows the link closed and lost,
    // shows no run, and no stale link. A sender-paced run ended as
    // interrupted, at the line it reached. A controller-paced run goes on
    // at the controller.
    final app = await _startSquare(target);

    await app.dropLink();
    final deadline = DateTime.now().add(_linkLossDeadline);
    await app.waitFor(
      (app) =>
          app.lifecycle.state.lifecycle.phase == SystemPhase.disconnected &&
          runPhaseOf(app.execution.state) == RunPhase.notRunning,
      'the app to show the link closed and no run',
      timeout: _linkLossDeadline,
    );
    await app.waitFor(
      _showsLinkLost,
      'the app to show the lost link',
      timeout: deadline.difference(DateTime.now()),
    );

    expect(
      app.shownTasks.map((task) => task.id),
      isNot(contains(UserTaskIds.transportStale)),
    );
    switch (target.pacing) {
      case ProgramPacing.sender:
        expect(
          app.runEnd,
          isA<ProgramExecutionInterrupted>().having(
            (ended) => ended.lineReached,
            'lineReached',
            isNotNull,
          ),
        );
      case ProgramPacing.controller:
        expect(app.runEnd, isNull, reason: 'the run goes on at the controller');
        // The oracle has a session of its own, so it reads the run going
        // on with the app's link closed.
        final running = await target.oracle.report();
        expect(running.activity, ControllerActivity.moving, reason: '$running');
        await _awaitRest(target);
    }
  });

  journey(
    'connecting again after a link lost under a run shows the machine come '
    'to rest',
    (target) async {
      // Operator task: run a program, lose the link partway, and connect
      // again while the controller still runs the lines it holds.
      // End state: the link opens, and the app shows the machine at rest
      // once the controller reports it, with no run of its own.
      final app = await _startSquare(target);
      await app.dropLink();
      await app.waitFor(
        (app) =>
            app.lifecycle.state.lifecycle.phase == SystemPhase.disconnected,
        'the app to show the link closed',
        timeout: _linkLossDeadline,
      );

      await app.openLink();
      await app.waitFor(
        (app) =>
            _activityShown(app) is ActivityIdle &&
            runPhaseOf(app.execution.state) == RunPhase.notRunning,
        'the machine to come to rest',
        timeout: _restTimeout,
      );
      await _awaitRest(target);
    },
    // grblHAL reads no line while the program end the run sent holds its
    // parser, so its handshake probe goes unanswered until the run ends.
    needs: {JourneyCapability.joinRunning},
  );

  journey('a controller stopped under a run ends the run, not as complete', (
    target,
  ) async {
    // Operator task: run a program, and stop the controller under it at
    // the controller: a reset on grblHAL, an emergency stop on LinuxCNC.
    // End state: the run ends as the backend ends a stopped run, never
    // as complete, and either the link stays open or the app shows it
    // lost. Once the app is connected, it shows the machine at rest and
    // as safe as the controller reports itself.
    final app = await _startSquare(target);

    // The step returns once the oracle reads the stop: the restart a reset
    // announces on grblHAL, the emergency stop on LinuxCNC.
    await target.operator.stopUnderRun();
    await app.waitFor(
      (app) => app.runEnd != null,
      'the run to end',
      timeout: _stopOutcomeTimeout,
    );

    // LinuxCNC reports the machine off for a frame on its way into the
    // emergency stop, after its interpreter has read the program to its
    // end, so a run end the app took for complete would show among them.
    expect(app.runEnds, isNot(contains(isA<ProgramExecutionCompleted>())));
    expect(
      target.endedByStopUnderRun(app.runEnd!),
      isTrue,
      reason: 'the run ended ${app.runEnd}',
    );
    final open = app.lifecycle.state.lifecycle.isOperational;
    expect(
      open != _showsLinkLost(app),
      isTrue,
      reason: 'operational: $open; tasks: ${app.shownTasks}',
    );
    // A board that restarts its network on a reset closes the link, and
    // the operator connects again to see the machine.
    if (!open) await app.openLink();
    final rest = await _awaitRest(target);
    await app.waitFor(
      (app) =>
          _activityShown(app) is ActivityIdle &&
          (_safetyShown(app) is SafetyOk) == rest.safe,
      'the app to show the machine at rest, as safe as the controller '
      'reports itself ($rest)',
    );
  });
}
