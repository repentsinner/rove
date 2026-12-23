@Tags(['linuxcnc-sim'])
@Timeout(Duration(minutes: 2))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart' show Axis;
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';

import '../journeys/journey_app.dart';
import '../journeys/linuxcnc_target.dart';

/// Where the hold jog starts, in machine X: short of the positive end the
/// sim homes to.
const double _start = -10;

/// How close the DRO must read to a position to count as there, in mm.
const double _atPosition = 0.01;

/// How the refusal of a jog with no room in its direction begins.
const String _atLimit =
    'Jog not sent: the machine is at the work envelope limit';

/// The positive end of X in the envelope the app derived from the sim's
/// reported soft limits.
double _positiveEdge(JourneyApp app) {
  final state = app.getIt<MachineConfigurationCubit>().state;
  final envelope = switch (state) {
    MachineConfigurationUpdated(:final configuration) =>
      WorkEnvelope.fromConfiguration(configuration),
    _ => null,
  };
  if (envelope == null) fail('The app holds no work envelope: $state');

  return envelope.bounds.maxBounds.x;
}

/// @spec §spec:jogging — a hold jog runs to the envelope edge it heads for
/// and stops there on its own, with the button still held.
void main() {
  test('a held jog toward a limit stops at the envelope edge', () async {
    final target = LinuxCncTarget();
    final app = await JourneyApp.start(target);
    await app.connect();
    await target.moveToShown(app, x: _start);
    final edge = _positiveEdge(app);
    expect(edge, greaterThan(_start + _atPosition));

    app.getIt<JoggingBloc>().add(
      const HoldJogStarted(
        axis: Axis.x,
        direction: JogDirection.positive,
        percent: 1.0,
      ),
    );
    // No release is sent: the jog's own distance ends it.
    await app.waitFor((app) {
      final at = app.getIt<DROViewCubit>().state.machinePosition;
      return at != null &&
          (at.x - edge).abs() < _atPosition &&
          app.lifecycle.state.lifecycle.activityState is ActivityIdle;
    }, 'the machine to rest at the envelope edge, X $edge');

    expect(
      app.shownTasks.where((task) => task.source == UserTaskSource.jogging),
      isEmpty,
    );

    // The machine is on the edge, so a second hold has no room.
    app.getIt<JoggingBloc>().add(
      const HoldJogStarted(
        axis: Axis.x,
        direction: JogDirection.positive,
        percent: 1.0,
      ),
    );
    await app.waitFor(
      (app) => app.getIt<EventJournal>().state.entries.any(
        (entry) => entry.event.summary.startsWith(_atLimit),
      ),
      'the at-limit refusal in History',
    );

    app.getIt<JoggingBloc>().add(const JoggingStopRequested());
  });
}
