@Timeout(Duration(minutes: 2))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart' show Point;
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart' show MachineStateCubit;
import 'package:rove_domain/rove_domain.dart';

import '../hardware/controller_test_fixture.dart' show grblHalSimGap;
import 'journey.dart';
import 'journey_app.dart';
import 'journey_capabilities.dart';
import 'journey_target.dart';

/// What the app shows of the machine: the safety and activity the
/// lifecycle holds, null while the link is closed.
SafetyState? _safetyShown(JourneyApp app) =>
    app.lifecycle.state.lifecycle.safetyState;
ActivityState? _activityShown(JourneyApp app) =>
    app.lifecycle.state.lifecycle.activityState;

/// The machine status the open link carries, or null while it is closed.
MachineStatus? _linkStatus(JourneyApp app) => switch (app.connection.state) {
  CncConnected(:final machineStatus) => machineStatus,
  _ => null,
};

/// The file-manager operation that lists the program directory.
const String _loadListing = 'load program directory';

/// How many of the watchdog's staleness thresholds the app is watched
/// for, so a watchdog that misread the move would have fired.
const int _thresholdsWatched = 4;

/// How long the app has to show a change once it connects: the connect
/// sequence reads it, and a status cycle or two carries it.
const Duration _changeShownTimeout = Duration(seconds: 15);

/// The work system and the feed override the operator's change leaves.
const String _changedSystem = 'G55';

/// The G-code number of the first work system, which the app numbers 0.
const int _firstWorkSystem = 54;
const int _raisedFeedOverride = 110;

/// How close, in millimetres, two readings of one position are: the
/// controller's three reported decimals.
const double _positionTolerance = 0.0015;

/// The units every journey changes to.
const String _changedUnits = 'G20';

/// The modal state the app holds, or null when it is unknown.
ActiveCodes? _shownCodes(JourneyApp app) =>
    app.getIt<ControllerFactCache>().modalState;

/// The stored offsets by G-code, as the app's offset table numbers its
/// slots from 0.
const List<String> _tableSlots = [
  'G54',
  'G55',
  'G56',
  'G57',
  'G58',
  'G59',
  'G59.1',
  'G59.2',
  'G59.3',
];

/// Every slot of the app's offset table that does not read what the
/// controller [stored], as readable lines.
List<String> _tableDifferences(
  JourneyApp app,
  Map<String, List<double>> stored,
) {
  final slots = app.getIt<FixtureTableCubit>().state.slots;
  return [
    for (final (slot, name) in _tableSlots.indexed)
      if (stored[name] case final offset?)
        if (slots[slot]?.offset case final shown?
            when [shown.x, shown.y, shown.z].indexed.every(
              (axis) => (axis.$2 - offset[axis.$1]).abs() <= _positionTolerance,
            ))
          ...[]
        else
          'slot $name: app ${slots[slot]?.offset}, controller $offset',
  ];
}

/// Every difference between what the app shows and what the controller
/// reported in [report], as readable lines. Empty when they agree.
List<String> _differences(JourneyApp app, ControllerReport report) {
  final coordinates = app.getIt<MachineCoordinatesCubit>().state;
  final performance = app.getIt<MachinePerformanceCubit>().state;
  final (shownSystem, shownOffset, shownWork) = switch (coordinates) {
    MachineCoordinatesUpdated(
      :final workCoordinateSystem,
      :final workCoordinateOffsets,
      :final workPosition,
    ) =>
      (workCoordinateSystem, workCoordinateOffsets, workPosition),
    _ => (null, null, null),
  };
  final shownFeed = switch (performance) {
    MachinePerformanceUpdated(:final overrides?) => overrides.feedOverride,
    _ => null,
  };
  final offset = report.workOffset;
  final work = [
    for (final (axis, at) in report.machinePosition.indexed)
      at - (offset?[axis] ?? double.nan),
  ];
  bool near(Point? shown, List<double>? reported) =>
      shown != null &&
      reported != null &&
      [shown.x, shown.y, shown.z].indexed.every(
        (entry) => (entry.$2 - reported[entry.$1]).abs() <= _positionTolerance,
      );
  final shownSystemName = shownSystem == null
      ? null
      : 'G${_firstWorkSystem + shownSystem.systemNumber}';
  return [
    if (shownSystemName != report.workSystem)
      'work system: app $shownSystemName, controller ${report.workSystem}',
    if (!near(shownOffset, offset))
      'work offset: app $shownOffset, controller $offset',
    if (!near(shownWork, work))
      'work position: app $shownWork, controller $work',
    if (shownFeed != report.feedOverride)
      'feed override: app $shownFeed, controller ${report.feedOverride}',
  ];
}

/// @spec §spec:backend-agnostic-journeys — one journey, every target.
/// @spec §spec:connection-lifecycle — the app joins a controller in
/// whatever state the operator left it, and shows that state.
void main() {
  journey('the program list waits for a connection, then lists', (
    target,
  ) async {
    // Operator task: start the app, then connect.
    // End state: before the link opens, the Explorer asks for a connection
    // and the Tasks panel holds no file-manager failure. Once it opens, the
    // Explorer lists the backend's program directory (§spec:program-library).
    final app = await JourneyApp.start(target);
    await app.waitFor(
      (app) => app.files.state.directoryAwaitingConnection,
      'the Explorer to ask for a connection',
    );

    expect(
      app.shownTasks.map((task) => task.id),
      isNot(contains(UserTaskIds.fileManagerOperationFailedFor(_loadListing))),
    );

    await app.connect();
    await app.waitFor(
      (app) => app.files.state.directoryRoot != null,
      'the listing to show the program directory',
    );

    expect(app.files.state.directoryAwaitingConnection, isFalse);
  });

  journey('connecting to a machine at rest shows it at rest', (target) async {
    // Operator task: connect to an idle, homed machine.
    // End state: the link is open and the app shows the machine at rest
    // and safe, as the controller reports it.
    final app = await JourneyApp.start(target);

    await app.connect();

    expect(_linkStatus(app), MachineStatus.idle);
    expect(_safetyShown(app), isA<SafetyOk>());
    expect(_activityShown(app), isA<ActivityIdle>());
    final report = await target.oracle.report();
    expect(report.activity, ControllerActivity.atRest, reason: '$report');
    expect(report.safe, isTrue, reason: '$report');
  });

  /// Starts a move at the controller, connects, and returns once the app
  /// shows the machine moving.
  Future<JourneyApp> joinMove(JourneyTarget target) async {
    final app = await JourneyApp.start(target);
    await target.operator.startMove();

    await app.openLink();
    await app.waitFor((app) {
      final shown = _activityShown(app);
      return shown != null && target.showsMove(shown);
    }, 'the app to show the machine moving, as its backend shows a move');
    return app;
  }

  journey('connecting to a moving machine shows it moving and claims no run', (
    target,
  ) async {
    // Operator task: start a move at the controller, then connect.
    // End state: the link is open and the app shows the machine moving,
    // as the controller reports it. The app claims no run, as it started
    // none, and raises no alarm for the motion.
    final app = await joinMove(target);

    expect(_linkStatus(app), MachineStatus.running);
    expect(_safetyShown(app), isA<SafetyOk>());
    expect(app.execution.state, isA<ProgramExecutionInitial>());
    expect(
      app.shownTasks.map((task) => task.id),
      isNot(contains(UserTaskIds.stateMachineAlarm)),
    );
    final report = await target.oracle.report();
    expect(report.activity, ControllerActivity.moving, reason: '$report');
  });

  journey('a moving machine the app joins shows no stale link', (target) async {
    // Operator task: start a move at the controller, connect, and watch.
    // End state: for several staleness thresholds, with the controller
    // reporting the move throughout, the app shows no stale link.
    final app = await joinMove(target);
    final watch =
        app.getIt<MachineStateCubit>().watchdog.stalenessThreshold *
        _thresholdsWatched;
    final until = DateTime.now().add(watch);

    while (DateTime.now().isBefore(until)) {
      final report = await target.oracle.report();
      expect(report.activity, ControllerActivity.moving, reason: '$report');
      expect(
        app.shownTasks.map((task) => task.id),
        isNot(contains(UserTaskIds.transportStale)),
      );
    }
  });

  /// Changes the offsets, the units and the feed override at the
  /// controller with the app away, then connects.
  Future<JourneyApp> connectAfterChange(JourneyTarget target) async {
    final app = await JourneyApp.start(target);
    await target.operator.changeWorkOffsets();
    await app.connect();
    return app;
  }

  /// Reads the controller until [differences] finds the app showing what
  /// it reports, and returns that reading and the differences left.
  Future<(ControllerReport, List<String>)> settle(
    JourneyApp app,
    List<String> Function(JourneyApp app, ControllerReport report) differences,
  ) async {
    final deadline = DateTime.now().add(_changeShownTimeout);
    while (true) {
      final report = await app.target.oracle.report();
      final left = differences(app, report);
      if (left.isEmpty || DateTime.now().isAfter(deadline)) {
        return (report, left);
      }
    }
  }

  journey('a change made at the controller while the app was away shows '
      'once it connects', (target) async {
    // Operator task: with the app away, change the work offsets and the
    // feed override at the controller, then connect.
    // End state: the app shows the work system, the work offset, the work
    // position and the feed override the controller reports, and the
    // controller reports the change.
    final app = await connectAfterChange(target);

    final (report, differences) = await settle(app, _differences);

    expect(differences, isEmpty);
    expect(report.workSystem, _changedSystem, reason: '$report');
    expect(report.feedOverride, _raisedFeedOverride, reason: '$report');
  });

  journey('units changed at the controller while the app was away show once it '
      'connects', (target) async {
    // Operator task: with the app away, change the units and the offsets
    // at the controller, then connect.
    // End state: the app shows the units the controller reports, inches.
    final app = await connectAfterChange(target);

    final (report, differences) = await settle(
      app,
      (app, report) => [
        if (!(_shownCodes(app)?.hasCode(report.units ?? '') ?? false))
          'units: app ${_shownCodes(app)?.gCodes}, controller '
              '${report.units}',
      ],
    );

    expect(differences, isEmpty);
    expect(report.units, _changedUnits, reason: '$report');
  }, needs: {JourneyCapability.modalState});

  journey(
    'stored offsets changed at the controller while the app was away show '
    'in the offset table once it connects',
    (target) async {
      // Operator task: with the app away, change the first two work
      // systems' stored offsets at the controller, then connect.
      // End state: every slot of the app's offset table reads what the
      // controller stores, the changed ones among them.
      final app = await connectAfterChange(target);
      // The change was taken before the app connected, so the table the
      // controller stores stands for the rest of the journey.
      final stored = await target.oracle.storedOffsets();

      final (_, differences) = await settle(
        app,
        (app, _) => _tableDifferences(app, stored),
      );

      expect(differences, isEmpty);
    },
    needs: {JourneyCapability.offsetTable},
  );

  journey('connecting to a jogging machine shows it jogging', (target) async {
    // Operator task: start a jog at the controller, then connect.
    // End state: the link is open and the app shows the machine
    // jogging, as the controller reports it.
    final app = await JourneyApp.start(target);
    await target.operator.startJog();

    await app.openLink();
    await app.waitFor(
      (app) => _activityShown(app) is ActivityJogging,
      'the app to show the machine jogging',
    );

    expect(_linkStatus(app), MachineStatus.jogging);
    final report = await target.oracle.report();
    expect(report.activity, ControllerActivity.jogging, reason: '$report');
  }, needs: {JourneyCapability.jogActivity});

  journey('connecting to a held machine shows the hold', (target) async {
    // Operator task: hold a move at the controller, then connect.
    // End state: the link is open and the app shows the motion held, as
    // the controller reports it.
    final app = await JourneyApp.start(target);
    await target.operator.holdMove();

    await app.openLink();
    await app.waitFor(
      (app) => _activityShown(app) is ActivityHolding,
      'the app to show the hold',
    );

    expect(_linkStatus(app), MachineStatus.hold);
    final report = await target.oracle.report();
    expect(report.activity, ControllerActivity.held, reason: '$report');
  });

  journey(
    'connecting to a machine that refuses motion shows the condition and '
    'offers no motion',
    (target) async {
      // Operator task: leave the controller in the condition it refuses
      // motion in until cleared, then connect.
      // End state: the link is open, the app shows the condition the
      // operator left (an alarm on grblHAL, an emergency stop on LinuxCNC)
      // and offers neither a run nor a jog, and the controller reports
      // itself unsafe.
      final app = await JourneyApp.start(target);
      await target.operator.raiseAlarm();

      await app.openLink();
      await app.waitFor((app) {
        final shown = _safetyShown(app);
        return shown != null && target.showsAlarm(shown);
      }, "the app to show the condition the operator's stop leaves");

      expect(_linkStatus(app), MachineStatus.alarm);
      expect(
        app.lifecycle.state.lifecycle.capabilities,
        isNot(
          anyOf(
            contains(MachineCapability.canRunProgram),
            contains(MachineCapability.canJog),
          ),
        ),
      );
      final report = await target.oracle.report();
      expect(report.safe, isFalse, reason: '$report');
    },
    // The grblHAL sim does not reproduce the scenario: a reset while it
    // reports Run, which alarms a board, most often leaves the sim idle
    // with no alarm. The operator step fails when no alarm comes, so the
    // variant is the sim's gap and runs untagged on a grblHAL machine.
    targetTags: {
      JourneyTargetKind.grblHalSim: [grblHalSimGap],
    },
  );

  journey('disconnecting and connecting again finds the machine at rest', (
    target,
  ) async {
    // Operator task: connect, disconnect, and connect again at once.
    // End state: the second link is open and the app shows the machine at
    // rest, as the controller reports it.
    final app = await JourneyApp.start(target);
    await app.connect();
    await app.disconnect();

    await app.connect();

    expect(_linkStatus(app), MachineStatus.idle);
    expect(_activityShown(app), isA<ActivityIdle>());
    final report = await target.oracle.report();
    expect(report.activity, ControllerActivity.atRest, reason: '$report');
    expect(report.safe, isTrue, reason: '$report');
  });
}
