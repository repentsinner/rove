@Tags(['linuxcnc-sim'])
@Timeout(Duration(minutes: 2))
library;

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:flutter_test/flutter_test.dart';

import '../journeys/journey_app.dart';
import '../journeys/linuxcnc_target.dart';

/// The X axis in the bridge's jog frame.
const int _xAxis = 0;

/// The operator's jog speed toward -X, in machine units (mm) a second:
/// slow enough that the jog outlasts the app's poll of it.
const double _jogVelocity = -2.0;

/// Where the jog starts, in machine X. The sim homes to X 0, the positive
/// end of travel, so a jog toward -X has room from here.
const double _jogStart = -10.0;

ActivityState? _activity(JourneyApp app) =>
    app.lifecycle.state.lifecycle.activityState;

/// @spec §spec:machine-state-abstraction, §spec:linuxcnc-jog-control — a
/// jog at the controller shows in the app as jogging, off rest, with jog
/// still offered, and the machine returns to rest when the jog stops.
void main() {
  test('a jog at the controller shows as jogging, then idle when it '
      'stops', () async {
    final target = LinuxCncTarget();
    final app = await JourneyApp.start(target);
    await app.connect();
    await target.moveToShown(app, x: _jogStart);

    await target.session.sendCommand(
      'jog',
      args: {
        'mode': 'continuous',
        'axes': [
          {'index': _xAxis, 'velocity': _jogVelocity},
        ],
      },
    );
    await app.waitFor(
      (app) => _activity(app) is ActivityJogging,
      'the app to show the jog',
    );
    final jogging = app.lifecycle.state.lifecycle;
    expect(jogging.isAtRest, isFalse);
    expect(jogging.capabilities, contains(MachineCapability.canJog));
    expect(
      jogging.capabilities,
      isNot(contains(MachineCapability.canRunProgram)),
    );

    await target.session.sendCommand(
      'jog',
      args: {
        'mode': 'stop',
        'axes': [
          {'index': _xAxis},
        ],
      },
    );
    await app.waitFor(
      (app) => _activity(app) is ActivityIdle,
      'the app to show the machine at rest',
    );
    expect(app.lifecycle.state.lifecycle.isAtRest, isTrue);
    expect(
      app.lifecycle.state.lifecycle.capabilities,
      contains(MachineCapability.canRunProgram),
    );
  });
}
