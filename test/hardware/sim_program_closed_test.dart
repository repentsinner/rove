@Tags(['linuxcnc-sim'])
@Timeout(Duration(minutes: 2))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';

import '../journeys/journey_app.dart';
import '../journeys/journey_journal.dart';
import '../journeys/linuxcnc_target.dart';

/// How long a run goes before the operator acts on it at the controller.
const Duration _intoTheRun = Duration(seconds: 1);

/// @spec §spec:execution-pacing — MDI motion after the operator ends a run
/// at the controller is never shown as a run of the program last open.
///
/// It stays with LinuxCNC (§spec:backend-agnostic-journeys): it tests how
/// Rove reads the program LinuxCNC keeps open after an abort, and grblHAL
/// holds no program of its own.
void main() {
  test('MDI after an abort at the controller is not the run', () async {
    final target = LinuxCncTarget();
    final app = await JourneyApp.start(target);
    await app.connect();
    await app.selectProgram(SimPrograms.longMove);
    await app.startProgram();
    await Future<void>.delayed(_intoTheRun);

    await target.session.sendCommand('abort');
    await target.session.sendCommand('mdi', args: {'command': 'G4 P0.5'});

    await app.waitFor(
      (app) => app.execution.state is ProgramExecutionIdle,
      'the run to end',
    );
    expect(
      app.eventSummaries.last,
      'Failed ${SimPrograms.longMove}: the controller aborted it',
    );
  });
}
