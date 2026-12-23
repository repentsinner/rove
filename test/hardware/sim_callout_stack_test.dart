@Tags(['linuxcnc-sim'])
@Timeout(Duration(minutes: 2))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../journeys/journey_app.dart';
import '../journeys/linuxcnc_target.dart';

/// Id of the stack of [SimPrograms.stackedPauses]' callouts: its first
/// pause's.
const _stackId = 'poi_callout_pause_0_L8';

/// The stack's text once the run has reached its last three pauses.
const _lastWindow = 'Pause (L14)\nPause (L17)\nPause (L20)\n+2 more';

/// How long a resumed run takes to leave its pause. It can reach the next
/// pause sooner than the app is polled, so the test waits this long rather
/// than for the run to read as running.
const _resumeSettle = Duration(seconds: 1);

/// How often the test reads the scene, as a frame would.
const _frameInterval = Duration(milliseconds: 100);

/// Records the text the scene gives each callout.
class _RecordingBackend extends Mock implements CncSceneRendererBackend {
  final Map<String, String> calloutTexts = {};

  @override
  Future<void> updateCategory(String name, SceneCategory? category) async {}

  @override
  void setCategoryTransform(String name, vm.Matrix4 transform) {}

  @override
  void setCategoryProgress(
    String name,
    double? cursor, {
    double? windowEnd,
    SceneColor? windowGlow,
  }) {}

  @override
  void updateCalloutText(String calloutId, String text) =>
      calloutTexts[calloutId] = text;
}

/// @spec §spec:coincident-callouts — an elided stack's window follows the
/// execution cursor of a run on the controller.
void main() {
  test('moves a callout stack past each pause the run reaches', () async {
    final app = await JourneyApp.start(LinuxCncTarget());
    final backend = _RecordingBackend();
    app.scene.registerBackend(backend);
    await app.connect();
    await app.selectProgram(SimPrograms.stackedPauses);
    // The first pause comes before any motion, so the run may pause
    // before it reads as running.
    app.execution.add(const ProgramExecutionStartRequested());
    await app.waitFor(
      (app) =>
          app.execution.state is ProgramExecutionRunning ||
          app.execution.state is ProgramExecutionPaused,
      'the run to start',
    );

    final texts = <String?>[];
    while (app.execution.state is! ProgramExecutionIdle) {
      app.scene.prepareFrame();
      texts.add(backend.calloutTexts[_stackId]);
      if (app.execution.state is ProgramExecutionPaused) {
        app.execution.add(const ProgramExecutionResumeRequested());
        await Future<void>.delayed(_resumeSettle);
      }
      await Future<void>.delayed(_frameInterval);
    }

    expect(texts.toSet().length, greaterThan(1), reason: '$texts');
    expect(texts, contains(_lastWindow));
  });
}
