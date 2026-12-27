@Tags(['linuxcnc-sim'])
@Timeout(Duration(minutes: 2))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart' show ActiveCodes;
import 'package:rove_presentation/rove_presentation.dart';

import '../journeys/journey_app.dart';
import '../journeys/journey_journal.dart';
import '../journeys/linuxcnc_target.dart';
import 'linuxcnc_sim_fixture.dart';

/// How many distinct values the cursor takes along the slow move, at
/// least. The move lasts about four seconds and the test reads ten times a
/// second; a cursor that only moves line by line takes at most two values
/// strictly inside the program.
const int _movingReads = 8;

/// Machine X the incremental run starts from: away from home, and from
/// work zero, which sits at home.
const double _awayFromHome = -20;

/// Where the route drives to, in machine coordinates: away from home on
/// X and Y, and below the traversal plane on Z, so every leg moves.
const double _routeX = -40;
const double _routeY = -30;
const double _routeZ = -10;

/// How close, in millimetres, the machine is to where a route ends.
const double _atRouteEnd = 1e-3;

/// Two short moves and no program end, and what LinuxCNC says of it.
const String _truncatedName = 'sim_truncated.nc';
const String _truncated = 'G21 G91\nG1 X-2 F200\nG1 X-2\n';
const String _noProgramEnd = 'File ended';

/// How long a run goes before the operator acts on it at the controller.
const Duration _intoTheRun = Duration(seconds: 1);

/// The units the sim starts in, and the units the operator changes to.
const String _millimetres = 'G21';
const String _inches = 'G20';

/// The modal state the app holds, or null when it is unknown.
ActiveCodes? _modalState(JourneyApp app) =>
    app.getIt<ControllerFactCache>().modalState;

/// The whole app against the LinuxCNC sim: each test drives the app as the
/// operator does and reads what the operator would see.
void main() {
  /// @spec §spec:linuxcnc-program-execution — the program Rove uploads for
  /// a run is the program the operator chose, byte for byte.
  test('uploads the chosen program unchanged', () async {
    final target = LinuxCncTarget();
    final app = await JourneyApp.start(target);
    await app.connect();
    await app.selectProgram(SimPrograms.slowMove);
    await app.startProgram();

    final chosen = await target.fetchProgram(SimPrograms.slowMove);
    final uploaded = await target.fetchProgram(
      '${LinuxCncSimFixture.uploadFolder}/${SimPrograms.slowMove}',
    );
    expect(uploaded, chosen);
  });

  /// @spec §spec:derived-state — the 3D view's cursor follows a run of the
  /// copy the controller opened, and moves along the active move.
  test('moves the cursor along a slow linear move', () async {
    final app = await JourneyApp.start(LinuxCncTarget());
    await app.connect();
    await app.selectProgram(SimPrograms.slowMove);
    await app.startProgram();

    final cursor = await app.sample(
      (app) => app.scene.toolpathProgress.cursor,
      until: (app) => app.execution.state is! ProgramExecutionRunning,
    );
    final along = {
      for (final c in cursor.nonNulls)
        if (c > 0 && c < 1) c,
    };
    expect(
      along.length,
      greaterThan(_movingReads),
      reason: 'cursor read during the run: $cursor',
    );
  });

  /// @spec §spec:pre-run-validation — an incremental program runs from
  /// where the machine stands, and the cursor follows it there.
  test('moves the cursor along an incremental move away from home', () async {
    final target = LinuxCncTarget();
    final app = await JourneyApp.start(target);
    await app.connect();
    await target.moveToShown(app, x: _awayFromHome);
    await app.selectProgram(SimPrograms.incrementalMove);
    await app.startProgram();

    final cursor = await app.sample(
      (app) => app.scene.toolpathProgress.cursor,
      until: (app) => app.execution.state is! ProgramExecutionRunning,
    );
    final along = {
      for (final c in cursor.nonNulls)
        if (c > 0 && c < 1) c,
    };
    expect(
      along.length,
      greaterThan(_movingReads),
      reason: 'cursor read during the run: $cursor',
    );
  });

  /// @spec §spec:derived-state — the modal state the app holds follows the
  /// controller's, which LinuxCNC reports with every status snapshot, so a
  /// units change made at the controller shows with no query.
  test('follows a units change made at the controller', () async {
    final target = LinuxCncTarget();
    final app = await JourneyApp.start(target);
    await app.connect();
    await app.waitFor(
      (app) => _modalState(app)?.hasCode(_millimetres) ?? false,
      'the app to hold the controller\'s $_millimetres',
    );
    // The sim is shared by the tests that follow, which assume millimetres.
    addTearDown(
      () => target.session.sendCommand('mdi', args: {'command': _millimetres}),
    );

    await target.session.sendCommand('mdi', args: {'command': _inches});

    await app.waitFor(
      (app) =>
          (_modalState(app)?.hasCode(_inches) ?? false) &&
          !_modalState(app)!.hasCode(_millimetres),
      'the app to hold the controller\'s $_inches, '
      'not ${_modalState(app)}',
    );
  });

  /// @spec §spec:linuxcnc-program-execution — LinuxCNC reads a short file
  /// to its end at once, finds no program end there, and drops the last
  /// move. The run did not cut the program, so it does not end as complete.
  /// @spec §spec:bridge-daemon — the operator's session reads the same
  /// error, and does not take it from the app.
  test('a file with no program end ends the run as failed', () async {
    final target = LinuxCncTarget();
    final app = await JourneyApp.start(target);
    await app.connect();

    // The app's own check of the file finds the fault and refuses to
    // start it, so the operator runs it at the controller.
    await target.runProgram(_truncatedName, _truncated);
    await target.session.pollStatUntil(
      (_) => app.runOutcome != null,
      'end the run',
    );

    expect(app.runOutcome, startsWith('Failed $_truncatedName'));
    expect([
      for (final task in app.shownTasks) task.description,
    ], contains(contains(_noProgramEnd)));
    expect([
      for (final error in target.session.errors) error.description,
    ], contains(contains(_noProgramEnd)));
  });

  /// @spec §spec:linuxcnc-program-execution — the interpreter has read a
  /// short program to its end well before the machine has cut it, so an
  /// abort at the controller is not the end of the program.
  test('an abort at the controller stops a run read to its end', () async {
    final target = LinuxCncTarget();
    final app = await JourneyApp.start(target);
    await app.connect();
    await app.selectProgram(SimPrograms.longMove);
    await app.awaitStartOffered();
    await app.startProgram();
    await Future<void>.delayed(_intoTheRun);

    await target.session.sendCommand('abort');

    await app.waitFor((app) => app.runOutcome != null, 'the run outcome');
    expect(app.runOutcome, startsWith('Stopped ${SimPrograms.longMove}'));
  });

  /// @spec §spec:program-execution — the machine turning off ends the run
  /// as machine off: no e-stop follows the machine off. grblHAL has no
  /// machine power the operator turns off, so the test stays with its
  /// backend. An emergency stop under a run is a journey
  /// (test/journeys/link_loss_journeys_test.dart).
  test('the machine turned off at the controller ends the run', () async {
    final target = LinuxCncTarget();
    final app = await JourneyApp.start(target);
    await app.connect();
    await app.selectProgram(SimPrograms.longMove);
    await app.startProgram();
    await Future<void>.delayed(_intoTheRun);

    final states = app.recordRun(
      until: (app) => app.execution.state is! ProgramExecutionRunning,
    );
    await target.session.sendCommand('machine_off');

    expect(await states, isNot(contains(isA<ProgramExecutionCompleted>())));
    expect(
      await states,
      contains(
        isA<ProgramExecutionError>()
            .having((s) => s.machineOff, 'machineOff', isTrue)
            .having((s) => s.eStopped, 'eStopped', isFalse),
      ),
    );
    await app.waitFor(
      (app) => app.taskTitled('Program Stopped: Machine Off') != null,
      'the machine-off task',
    );
  });

  /// @spec §spec:route-management — a route the app builds drives the
  /// machine to its destination, every line accepted by the interpreter.
  test('drives a clearance route to its destination', () async {
    final target = LinuxCncTarget();
    final app = await JourneyApp.start(target);
    await app.connect();
    await target.moveToShown(app, x: 0);

    final start = app.getIt<DROViewCubit>().state.machinePosition!;
    final route = ClearanceRoute.between(
      Point.xyz(start.x, start.y, start.z),
      Point.xyz(_routeX, _routeY, _routeZ),
    );
    final result = await app.getIt<ClearanceRouteExecutionUseCase>().execute(
      route,
    );
    expect(result.isSuccess, isTrue);

    await app.waitFor((app) {
      final at = app.getIt<DROViewCubit>().state.machinePosition;
      return at != null &&
          (at.x - _routeX).abs() < _atRouteEnd &&
          (at.y - _routeY).abs() < _atRouteEnd &&
          (at.z - _routeZ).abs() < _atRouteEnd;
    }, 'the route to reach its destination');
  });
}
