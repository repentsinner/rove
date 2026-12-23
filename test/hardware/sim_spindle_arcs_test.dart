@Tags(['linuxcnc-sim'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';

import '../journeys/journey_app.dart';
import '../journeys/linuxcnc_target.dart';

/// The frame interval of the stand-in for the 3D view's ticker.
const Duration _frame = Duration(milliseconds: 16);

/// The Y of each streak's first piece's far end: positive while its tail
/// trails a clockwise orbit, negative for a counterclockwise one.
List<double> _streakTailYs(JourneyApp app) => [
  for (final streak
      in app.scene.sceneDescription.spindleStreakCategories.values)
    for (final element in streak.elements)
      if (element case PrimitiveElement(
        id: 'spindle_streak_0',
        primitive: LinePrimitive(:final end),
      ))
        end.y,
];

/// Whether streaks draw, every one trailing a [clockwise] orbit.
bool _orbiting(JourneyApp app, {required bool clockwise}) {
  final ys = _streakTailYs(app);
  return ys.isNotEmpty && ys.every((y) => clockwise ? y > 0 : y < 0);
}

/// Whether the tool draws spinning: its fluted length a ray-cast bound.
bool _toolSpinning(JourneyApp app) =>
    app.scene.sceneDescription.toolCategory?.elements.any(
      (element) => element is ShadedMeshElement,
    ) ??
    false;

/// @spec §spec:tool-activity-glyphs — the rotation arcs follow the spindle
/// the controller reports, its direction included.
void main() {
  test('the streaks orbit and the tool spins while the spindle runs, and both '
      'stop when it stops', () async {
    final target = LinuxCncTarget();
    final app = await JourneyApp.start(target);
    await app.connect();

    // The 3D view moves the scene each frame; this test has no view.
    final clock = Stopwatch()..start();
    final ticker = Timer.periodic(
      _frame,
      (_) => app.scene.prepareFrame(clock.elapsed),
    );
    addTearDown(ticker.cancel);

    expect(_toolSpinning(app), isFalse);
    await target.session.sendCommand('mdi', args: {'command': 'M3 S10000'});
    await app.waitFor(
      (app) => _orbiting(app, clockwise: true),
      'clockwise streaks',
    );
    await app.waitFor(_toolSpinning, 'the tool to draw spinning');

    await target.session.sendCommand('mdi', args: {'command': 'M4 S10000'});
    await app.waitFor(
      (app) => _orbiting(app, clockwise: false),
      'counterclockwise arcs',
    );

    await target.session.sendCommand('mdi', args: {'command': 'M5'});
    await app.waitFor(
      (app) => app.scene.sceneDescription.spindleStreakCategories.isEmpty,
      'the streaks to die away',
    );
    expect(_toolSpinning(app), isFalse);
  });
}
