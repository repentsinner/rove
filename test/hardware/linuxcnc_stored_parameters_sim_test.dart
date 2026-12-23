@Tags(['linuxcnc-sim'])
@Timeout(Duration(minutes: 2))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart' show ClearanceRoute, Point;
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';

import '../journeys/journey_app.dart';
import '../journeys/linuxcnc_target.dart';

/// The G55 offset the operator sets, in the sim's millimetres.
final Point _g55 = Point.xyz(-12.5, -3.25, 0);

/// The machine position the operator stores as G30.
final Point _g30 = Point.xyz(-100, -50, -10);

/// G55 is work system 1 (G54 is 0).
const int _g55System = 1;

/// How close, in millimetres, a reported value is to the one set.
const double _tolerance = 1e-6;

bool _near(Point? a, Point b) =>
    a != null &&
    (a.x - b.x).abs() < _tolerance &&
    (a.y - b.y).abs() < _tolerance &&
    (a.z - b.z).abs() < _tolerance;

/// The app against the LinuxCNC sim: a work offset or a G30 the operator
/// sets at the controller, behind the app's back, reaches the offset table
/// and the tool-change destination (§spec:linuxcnc-backend,
/// §spec:derived-state).
void main() {
  /// The operator runs [line] at the controller in millimetres.
  Future<void> operatorRuns(LinuxCncTarget target, String line) =>
      target.session.sendCommand('mdi', args: {'command': 'G21 $line'});

  FixtureTableState table(JourneyApp app) =>
      app.getIt<FixtureTableCubit>().state;

  test('the offset table follows a G55 offset set at the controller', () async {
    final target = LinuxCncTarget();
    final app = await JourneyApp.start(target);
    addTearDown(() => operatorRuns(target, 'G10 L2 P2 X0 Y0 Z0'));
    await app.connect();
    await app.waitFor(
      (app) => table(app).slots.length == 9,
      'the app to read every work system',
    );

    await operatorRuns(target, 'G10 L2 P2 X${_g55.x} Y${_g55.y} Z${_g55.z}');

    await app.waitFor(
      (app) => _near(table(app).slots[_g55System]?.offset, _g55),
      'the offset table to show the G55 offset',
    );
  });

  test('the tool-change destination and its route follow a G30 stored at '
      'the controller', () async {
    final target = LinuxCncTarget();
    final app = await JourneyApp.start(target);
    addTearDown(() async {
      await operatorRuns(target, '#5181=0 #5182=0 #5183=0');
      await operatorRuns(target, 'G53 G0 X0 Y0 Z0');
    });
    await app.connect();

    await operatorRuns(target, 'G53 G0 X${_g30.x} Y${_g30.y} Z${_g30.z}');
    await app.waitFor((app) {
      final at = app.getIt<DROViewCubit>().state.machinePosition;
      return _near(at, _g30) &&
          app.lifecycle.state.lifecycle.activityState is ActivityIdle;
    }, 'the machine to reach the G30 position');
    await operatorRuns(target, 'G30.1');
    await target.moveToShown(app, x: 0);

    MachineDestination? toolChange(JourneyApp app) =>
        table(app).homePositions[MachineDestinationKind.toolChange];
    await app.waitFor(
      (app) => _near(toolChange(app)?.coordinates, _g30),
      'the tool-change destination to show the stored G30',
    );
    final ClearanceRoute? route = await app
        .getIt<RouteManagementCubit>()
        .freshRouteTo(toolChange(app)!);
    expect(route, isNotNull);
    expect(_near(route!.end, _g30), isTrue, reason: 'route ends ${route.end}');
  });
}
