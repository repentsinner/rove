@Tags(['linuxcnc-sim'])
@Timeout(Duration(minutes: 2))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

import '../journeys/journey_app.dart';
import '../journeys/linuxcnc_target.dart';

/// How long the app is watched after a run ends, for a run that comes
/// back.
const Duration _afterTheRun = Duration(seconds: 1);

/// The line [task] says the machine came to rest at, or null.
int? _restLine(UserTask? task) => switch (task?.payload) {
  ProgramHaltPayload(:final restLine) => restLine,
  _ => null,
};

/// @spec §spec:linuxcnc-program-execution — a run the interpreter ends at
/// a fault is an abort, and its task cites the line the interpreter
/// faulted at and the line the machine rests at.
/// @spec §spec:execution-pacing — the run's status is the controller's
/// account, so a run the controller aborted is over in the app.
///
/// It stays with LinuxCNC (§spec:backend-agnostic-journeys): the abort's
/// task cites the line the interpreter read to and the line the machine
/// rests at, which LinuxCNC's interpreter reports and grblHAL does not.
/// The fault journey in `run_journeys_test.dart` holds what both share.
void main() {
  UserTask? abortTask(JourneyApp app) => app.shownTasks
      .where((task) => task.id == UserTaskIds.programExecutionAborted)
      .firstOrNull;

  test('a program that faults ends in an error that cites the line the '
      'machine rests at', () async {
    final app = await JourneyApp.start(LinuxCncTarget());
    await app.connect();
    await app.selectProgram(SimPrograms.probeMiss);

    final states = app.recordRun(
      until: (app) =>
          _restLine(abortTask(app)) != null &&
          app.execution.state is ProgramExecutionIdle,
    );
    await app.startProgram();

    final seen = await states;
    expect(seen, contains(isA<ProgramExecutionError>()));
    expect(seen, isNot(contains(isA<ProgramExecutionCompleted>())));
    final task = abortTask(app)!;
    expect(task.title, 'Program Aborted');
    expect(
      task.description,
      allOf(
        contains('Program execution aborted: '),
        contains('came to rest at line ${_restLine(task)}'),
      ),
    );
    // The run is over, and stays over while the controller goes on
    // reporting the program it has open.
    await Future<void>.delayed(_afterTheRun);
    expect(app.execution.state, isA<ProgramExecutionIdle>());
  });
}
