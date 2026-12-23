// Each test homes the machine before and after it runs.
@Timeout(Duration(minutes: 5))
@Tags(['hardware'])
library;

import 'dart:async';

import 'package:logging/logging.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_backend_grblhal/src/grblhal_initialization.dart';
import 'package:rove_backend_grblhal/src/grblhal_initialization_tasks.dart';
import 'package:test/test.dart';

import '../utils/test_mocks.dart';
import 'controller_test_fixture.dart';
import 'live_app_stack.dart';

const Duration _controllerSettle = Duration(milliseconds: 500);

/// How long past the answer timeout a connected app is watched, so a
/// timer that outlived the answered queries has fired.
const Duration _pastAnswerTimeout = Duration(seconds: 2);

/// @spec §spec:derived-state — the link boundary on a live grblHAL
/// controller: the initialization queries grblHAL answers on connect. The
/// faults both backends share, a link lost or a controller stopped under a
/// run and a machine already moving when the app connects, are journeys
/// (test/journeys).
///
/// Each test leaves the controller reset, unlocked, homed, and idle.
void main() {
  Logger.root.level = Level.INFO;
  Logger.root.onRecord.listen(
    (record) =>
        print('${record.level.name}: ${record.loggerName}: ${record.message}'),
  );

  if (controllerUrl.isEmpty) {
    print('GRBLHAL_URL not set — skipping hardware tests.');
    return;
  }

  setUpAll(RealConnectionStack.registerFallbacks);

  LiveApp? run;

  /// Resets, unlocks, and homes through a raw connection, then frees the
  /// controller's single WebSocket. Returns null when it is unreachable.
  Future<ControllerTestFixture?> prepareController() async {
    final fixture = ControllerTestFixture(controllerUrl);
    try {
      await fixture.connect();
    } on Object catch (error) {
      if (!ControllerTestFixture.isUnreachable(error)) rethrow;
      markTestSkipped('Controller unreachable');
      return null;
    }
    await fixture.reset();
    return fixture;
  }

  tearDown(() async {
    // The controller is put back even when the app fails to let go,
    // because the next test or the operator would inherit it.
    try {
      await run?.dispose();
    } finally {
      run = null;
      await Future<void>.delayed(_controllerSettle);

      // Leave the controller as the next test expects it: reset, unlocked,
      // homed, and idle.
      final fixture = ControllerTestFixture(controllerUrl);
      var connected = false;
      try {
        await fixture.connect();
        connected = true;
      } on Object catch (error) {
        // Unreachable: the test was skipped for the same reason.
        if (!ControllerTestFixture.isUnreachable(error)) rethrow;
      }
      if (connected) {
        await fixture.reset();
        await fixture.tearDown();
      }
      await Future<void>.delayed(_controllerSettle);
    }
  });

  test('a connect the controller answered shows no unanswered queries, '
      'however long the link stays open', () async {
    final fixture = await prepareController();
    if (fixture == null) return;
    await fixture.disconnect();

    final live = run = LiveApp(program: '');
    await live.connect();
    await live.awaitConnectSequence();

    await Future<void>.delayed(
      GrblHalInitialization.answerTimeout + _pastAnswerTimeout,
    );

    expect(
      live.stack.hasTask(
        GrblHalInitializationTaskIds.machineInitializationTimeout,
      ),
      isFalse,
      reason: 'the controller answered the initialization queries',
    );
    expect(live.lifecycle.isOperational, isTrue);
  });
}
