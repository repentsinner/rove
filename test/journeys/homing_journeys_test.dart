@Timeout(Duration(minutes: 3))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

import 'journey.dart';
import 'journey_app.dart';
import 'journey_capabilities.dart';
import 'journey_target.dart';

/// How long a homing cycle may take: the seek from wherever the machine
/// stands to its switches, the latch and the pull-off.
const Duration _homingTimeout = Duration(seconds: 60);

/// How many of the controller's reports, after a homing completes, show it
/// at rest before the app's completions are counted, so a second
/// completion would have shown.
const int _reportsAfterHoming = 10;

/// How far from home, in millimetres, the operator stands the machine
/// before homing it from away. Home is machine 0, the positive end of
/// travel.
const double _awayFromHome = -20;

/// What the app shows of the machine: its activity and safety, null while
/// the link is closed.
ActivityState? _activityShown(JourneyApp app) =>
    app.lifecycle.state.lifecycle.activityState;
SafetyState? _safetyShown(JourneyApp app) =>
    app.lifecycle.state.lifecycle.safetyState;

Set<MachineCapability> _offered(JourneyApp app) =>
    app.lifecycle.state.lifecycle.capabilities;

/// The machine status the open link carries, or null while it is closed.
MachineStatus? _linkStatus(JourneyApp app) => switch (app.connection.state) {
  CncConnected(:final machineStatus) => machineStatus,
  _ => null,
};

/// Reads the controller until it reports itself at rest, and returns that
/// reading.
Future<ControllerReport> _awaitRest(JourneyTarget target) async {
  final deadline = DateTime.now().add(_homingTimeout);
  while (true) {
    final report = await target.oracle.report();
    if (report.idle) return report;
    if (DateTime.now().isAfter(deadline)) {
      fail('The controller did not come to rest. It reports $report');
    }
  }
}

/// @spec §spec:backend-agnostic-journeys — one journey, every target with
/// homing switches.
/// @spec §spec:connection-lifecycle — a homing is in progress until the
/// controller reports it done, and the app joins one in progress.
/// @spec §spec:homing — an attempt completes on the controller's answer to
/// the home command when no report shows the cycle.
void main() {
  journey('a homing the operator requests stays in progress until the '
      'controller reports it at rest and homed', (target) async {
    // Operator task: on a homed, idle machine, request Home.
    // End state: the homing completes once, after the controller has
    // reported its cycle, with the app showing the machine at rest, safe
    // and homed, as the controller reports it. The machine is homed
    // before the request, so an idle report right after it must not
    // complete the homing.
    final app = await JourneyApp.start(target);
    await app.connect();
    await app.waitFor(
      (app) => _offered(app).contains(MachineCapability.canHome),
      'the app to offer Home',
    );
    final homing = app.getIt<HomingBloc>();
    var cycleReported = false;
    final completions = <SystemLifecycle>[];
    final states = homing.stream.listen((state) {
      if (state case HomingInProgress(cycleReported: true)) {
        cycleReported = true;
      }
      if (state is HomingCompleted) {
        completions.add(app.lifecycle.state.lifecycle);
      }
    });
    try {
      homing.add(const HomingRequested());
      await app.waitFor(
        (_) => completions.isNotEmpty,
        'the homing to complete',
        timeout: _homingTimeout,
      );
      final rest = await _awaitRest(target);
      for (var read = 0; read < _reportsAfterHoming; read++) {
        await target.oracle.report();
      }

      expect(cycleReported, isTrue);
      expect(completions, hasLength(1));
      expect(completions.single.activityState, isA<ActivityIdle>());
      expect(completions.single.safetyState, isA<SafetyOk>());
      expect(app.lifecycle.state.isHomed, isTrue);
      expect(homing.state, const HomingIdle());
      expect(rest.safe, isTrue, reason: '$rest');
      expect(rest.homed, isTrue, reason: '$rest');
    } finally {
      await states.cancel();
    }
  }, needs: {JourneyCapability.homingSwitches});

  journey(
    'an interrupted homing offers Home and no run until homing succeeds',
    (target) async {
      // Operator task: request Home, interrupt the cycle at the controller
      // (a reset on grblHAL, an abort on LinuxCNC), then request Home
      // again.
      // End state: after the interruption the controller refuses a run
      // until it is homed (an alarm on grblHAL, unhomed joints on
      // LinuxCNC), and the app offers Home and no run. Homing again leaves
      // the controller safe and homed, and the app offers a run.
      final app = await JourneyApp.start(target);
      await app.connect();
      await app.awaitStartOffered();
      final homing = app.getIt<HomingBloc>();

      homing.add(const HomingRequested());
      await app.waitFor(
        (app) => _activityShown(app) is ActivityHoming,
        'the app to show the machine homing',
      );
      await target.operator.interruptHoming();

      final interrupted = await _awaitRest(target);
      expect(
        !interrupted.safe || interrupted.homed == false,
        isTrue,
        reason: 'the controller accepts a run: $interrupted',
      );
      await app.waitFor(
        (app) =>
            _activityShown(app) is! ActivityHoming &&
            _offered(app).contains(MachineCapability.canHome) &&
            !_offered(app).contains(MachineCapability.canRunProgram),
        'the app to offer Home and no run',
      );
      expect(
        _safetyShown(app) is SafetyOk,
        interrupted.safe,
        reason: 'the app shows ${_safetyShown(app)}; $interrupted',
      );
      // An alarm the controller raised reaches the app with its code.
      if (!interrupted.safe) {
        expect(
          _safetyShown(app),
          isA<SafetyAlarm>().having((alarm) => alarm.code, 'code', isNotNull),
        );
      }

      // Homing again is the recovery the controller asks for.
      homing.add(const HomingRequested());
      await app.waitFor(
        (app) =>
            _safetyShown(app) is SafetyOk &&
            _activityShown(app) is ActivityIdle &&
            _offered(app).contains(MachineCapability.canRunProgram),
        'the machine to home and the app to offer a run',
        timeout: _homingTimeout,
      );
      final homed = await _awaitRest(target);
      expect(homed.safe, isTrue, reason: '$homed');
      expect(homed.homed, isTrue, reason: '$homed');
    },
    needs: {JourneyCapability.homingSwitches},
  );

  journey('connecting to a machine homing shows it homing', (target) async {
    // Operator task: start a homing cycle at the controller, then
    // connect.
    // End state: the link is open and the app shows the machine homing,
    // as the controller reports it.
    final app = await JourneyApp.start(target);
    await target.operator.startHoming();

    await app.openLink();
    await app.waitFor(
      (app) => _activityShown(app) is ActivityHoming,
      'the app to show the machine homing',
    );

    expect(_linkStatus(app), MachineStatus.homing);
    final report = await target.oracle.report();
    expect(report.activity, ControllerActivity.homing, reason: '$report');
  }, needs: {JourneyCapability.homingSwitches});

  for (final (from, x) in [
    ('at home', 0.0),
    ('away from home', _awayFromHome),
  ]) {
    journey('a homing $from completes without timing out', (target) async {
      // Operator task: with the machine at home, or away from it, connect
      // and request Home.
      // End state: the homing completes once, inside the homing deadline,
      // with no failure and no timeout task, and the app and the
      // controller show the machine homed. A controller that homes at once
      // shows no cycle in any report, so the answer to the home command
      // completes the attempt. The journey needs no homing switches, so a
      // target that homes its joints where they stand runs it too.
      final app = await JourneyApp.start(target);
      await target.operator.moveTo(x: x);
      await app.connect();
      await app.waitFor(
        (app) => _offered(app).contains(MachineCapability.canHome),
        'the app to offer Home',
      );
      final homing = app.getIt<HomingBloc>();
      final states = <HomingState>[];
      final listening = homing.stream.listen(states.add);
      try {
        homing.add(const HomingRequested());
        await app.waitFor(
          (_) => states.any((state) => state is! HomingInProgress),
          'the homing to end',
          timeout: _homingTimeout,
        );
        final rest = await _awaitRest(target);

        expect(states.whereType<HomingCompleted>(), hasLength(1));
        expect(states.whereType<HomingFailed>(), isEmpty, reason: '$states');
        expect(
          states.whereType<HomingInProgress>().where((s) => s.pastDeadline),
          isEmpty,
        );
        expect(homing.state, const HomingIdle());
        expect(
          app.shownTasks.map((task) => task.id),
          isNot(
            anyOf(
              contains(UserTaskIds.homingTimeout),
              contains(UserTaskIds.joggingHomingFailed),
            ),
          ),
        );
        expect(app.lifecycle.state.isHomed, isTrue);
        expect(rest.homed, isTrue, reason: '$rest');
      } finally {
        await listening.cancel();
      }
    });
  }
}
