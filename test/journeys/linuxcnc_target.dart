import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart' as lcnc;
import 'package:rove_application/rove_application.dart'
    show ProgramExecutionError, ProgramExecutionState;
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_backend_linuxcnc/src/http_program_directory_source.dart';
import 'package:rove_presentation/rove_presentation.dart';

import '../hardware/linuxcnc_sim_fixture.dart';
import 'journey_app.dart';
import 'journey_target.dart';

const Duration _bringUpTimeout = Duration(seconds: 20);

/// X, Y and Z lead the controller's position.
const int _linearAxes = 3;

/// How far, in millimetres, and at what feed, in millimetres a minute, the
/// operator's own move goes: about half a minute, so it outlasts a journey
/// and stays near where it began.
const double _slowMoveMm = 5;
const int _slowFeed = 10;

/// How far from home, in millimetres, the operator moves the machine
/// before homing it, so the cycle's seek outlasts the app's connect.
const double _homingDistanceMm = 20;

/// The operator's jog: the X axis, slowly, in machine units a second, and
/// negative because home is the positive end of travel.
const int _xAxis = 0;
const double _jogUnitsPerSecond = 0.02;

/// The units, distance mode and work system bring-up and every seeded
/// program assume, with no G92 offset.
const String _modalDefaults = 'G21 G90 G54 G92.1';

/// The lines with which the operator changes the controller's work
/// offsets and units: G54's and G55's offsets so the machine reads X1 Y2
/// Z3 and X4 Y5 Z6 in them, G55 made active, a G92 offset on X, and inches.
/// The offsets are given before the units change, so they are millimetres.
const List<String> _offsetChange = [
  'G21 G90',
  'G10 L20 P1 X1 Y2 Z3',
  'G10 L20 P2 X4 Y5 Z6',
  'G55',
  'G92 X0.5',
  'G20',
];

/// The feed override scale the operator sets: one step of ten percent up.
/// The bridge takes an absolute scale, 1.0 for no override.
const double _raisedFeedScale = 1.1;
const double _neutralFeedScale = 1;

/// Percent in a unit of the controller's override scale.
const int _percentPerScale = 100;

/// The work systems by the controller's `g5x_index` and by `G10 L2`
/// number, from 1, and in the order the bridge's parameters list them.
const List<String> _workSystems = [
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

/// The controller's status of its last command (`RCS_EXEC`, `RCS_ERROR`).
const int _rcsExecuting = 2;
const int _rcsError = 3;

/// The program the operator runs to hold it.
const String _heldProgram = 'journey_held_move.nc';

/// The program the operator runs to start a tool change: a change to a
/// tool in the sim's tool table, which its configuration holds for the
/// operator to confirm.
const String _toolChangeProgram = 'journey_tool_change.nc';
const String _toolChange = 'G21\nT2 M6\nM2\n';

/// Records the spindle empty, with no tool change.
const String _emptySpindle = 'M61 Q0';

/// The interpreter's own tool-change request and its acknowledgement, the
/// HAL pins of LinuxCNC's I/O controller that the bridge's handshake
/// reads, and the value HAL samples a high bit as.
const String _toolChangeRequest = 'iocontrol.0.tool-change';
const String _toolChangeAcknowledged = 'iocontrol.0.tool-changed';
const Set<String> _highBit = {'1', 'TRUE', 'true', 'True'};

/// How close, in millimetres, the machine is to a position it has reached.
const double _atPosition = 1e-3;

/// The G words of the units modal group.
const Set<String> _unitsCodes = {'G20', 'G21'};

/// X, Y and Z of [axes], given in machine units, in millimetres.
List<double> _millimetres(List<double> axes, double mmPerUnit) => [
  for (final axis in axes.take(_linearAxes)) axis * mmPerUnit,
];

/// Millimetres per machine unit of [reply]. Parameters in no known units
/// fail the step.
double _parametersScale(lcnc.ParametersReply reply) =>
    reply.millimetresPerMachineUnit ??
    fail('The bridge reported parameters in no known units');

/// A work system's stored offset in millimetres, X, Y, Z, and its rotation
/// in degrees.
typedef _StoredOffset = ({List<double> offset, double rotation});

/// The programs seeded at the top of the sim's program directory, where an
/// operator's own files sit (`bridge/linuxcnc_ws/conformance_ci/programs`).
abstract final class SimPrograms {
  /// One slow feed move of about four seconds, under a comment with a
  /// character outside ASCII.
  static const String slowMove = 'sim_slow_move.nc';

  /// One feed move of about twenty seconds, to stop or cut the link
  /// partway.
  static const String longMove = 'sim_long_move.nc';

  /// A feed move, then a probe move that touches nothing, so the
  /// interpreter faults partway through the program.
  static const String probeMiss = 'sim_probe_miss.nc';

  /// One slow feed move of about four seconds in increments from wherever
  /// the machine stands.
  static const String incrementalMove = 'sim_incremental_move.nc';

  /// Five pauses at X0, on file lines 8, 11, 14, 17 and 20, each after a
  /// short move away and back, whose callouts the scene stacks.
  static const String stackedPauses = 'sim_stacked_pauses.nc';
}

/// LinuxCNC behind the bridge (§spec:sim-development-loop). The operator
/// and the oracle share a second session on the bridge, [session], as the
/// controller's own GUI holds one beside the app's.
///
/// [moveToShown] and [fetchProgram] are steps no journey shares with
/// grblHAL. A test of this backend keeps the target it built and
/// calls them on it.
class LinuxCncTarget implements JourneyTarget, JourneyOperator, JourneyOracle {
  /// The second session on the bridge.
  final LinuxCncSimFixture session = LinuxCncSimFixture();

  @override
  String get address => linuxCncSimUrl;

  /// The controller holds the program directory, and the bridge serves it.
  @override
  String? get programDirectory => null;

  /// LinuxCNC runs the program it holds.
  @override
  ProgramPacing get pacing => .controller;

  /// LinuxCNC reports the line in motion (`motion_line`).
  @override
  int get reportedLineLead => 0;

  /// LinuxCNC reports a move in progress as executing, or as waiting on
  /// the motion it has queued.
  @override
  bool showsMove(ActivityState shown) => switch (shown) {
    ActivityExecuting() => true,
    ActivityWaiting(waitReason: WaitReason.motion) => true,
    _ => false,
  };

  /// The operator's stop on LinuxCNC is the emergency stop.
  @override
  bool showsAlarm(SafetyState shown) => shown is SafetyEStop;

  /// An emergency stop ends a run in an error that names it. LinuxCNC
  /// reports the machine off for a frame on its way into the emergency
  /// stop, which is not the machine turned off.
  @override
  bool endedByStopUnderRun(ProgramExecutionState ended) => switch (ended) {
    ProgramExecutionError(eStopped: true, machineOff: false) => true,
    _ => false,
  };

  /// The bridge's command frame names the command, so a jog is a command
  /// frame named `jog`.
  @override
  bool isJog(String frame) {
    final Object? decoded;
    try {
      decoded = jsonDecode(frame);
    } on FormatException {
      return false;
    }
    return decoded is Map<String, Object?> &&
        decoded['type'] == 'command' &&
        decoded['name'] == 'jog';
  }

  /// The controller reports the abort, and the app raises the e-stop's own
  /// task for it rather than the run outcome's.
  @override
  bool asksAfterStopUnderRun(UserTask task) =>
      task.id == UserTaskIds.programExecutionAborted &&
      task.title == 'Program Stopped by E-Stop';

  /// LinuxCNC homes its joints in a cycle of its own, which is no manual
  /// homing a restart clears.
  @override
  bool get homingLostToRestart => false;

  @override
  JourneyOperator get operator => this;

  @override
  JourneyOracle get oracle => this;

  @override
  Future<void> open() async {
    LinuxCncSimFixture.registerFallbacks();
    session
      ..setUp()
      ..pinnedNames = const [_toolChangeRequest, _toolChangeAcknowledged];
    await session.connect();
  }

  /// Every work system's stored offset, by `G10 L2` number, as it stood
  /// before the first journey in this isolate changed it. Recorded once,
  /// so a restore that failed does not become the next journey's original.
  static Map<int, _StoredOffset>? _originalOffsets;

  /// Whether this journey changed the offsets, which [close] puts back.
  bool _changedOffsets = false;

  /// The stored G30 position in machine millimetres, as it stood before
  /// the first journey in this isolate changed it. Recorded once, as
  /// [_originalOffsets] is.
  static List<double>? _originalG30;

  /// Whether this journey may have changed the stored G30, which [close]
  /// puts back.
  bool _changedG30 = false;

  /// The operator and the oracle have a session of their own.
  @override
  void joinAppLink(TransportService link) {}

  /// Leaves the machine on, homed, at rest, in millimetres and absolute
  /// mode. Two things stay behind: the programs the operator uploaded,
  /// in the bridge's upload folder, and the last program opened, which
  /// the controller keeps loaded because the bridge has no command that
  /// closes one. The task mode is left at MDI. The bridge sets the mode
  /// each command needs before it sends it.
  /// Each step runs whatever the one before it threw, because the next
  /// journey would inherit what a skipped restore left.
  @override
  Future<void> close() => runEach([
    () => session.sendCommand('abort'),
    // Whatever the operator left it in, the machine comes back up.
    bringUp,
    if (_changedOffsets) _restoreOffsets,
    if (_changedG30) _restoreG30,
    () => session.sendCommand(
      'feed_override',
      args: {'scale': _neutralFeedScale},
    ),
    _restoreModalDefaults,
    session.tearDown,
  ]);

  /// An abort puts back the modal state of the last move the controller
  /// ran, so one after a program that moved in increments leaves the
  /// controller in G91 though the program ended in G90. LinuxCNC has no
  /// reset that restores its defaults, so the operator sets the units, the
  /// distance mode and the work system the next journey starts from, and
  /// clears G92.
  Future<void> _restoreModalDefaults() async {
    final after = await _mdi(_modalDefaults);
    if (after.state == _rcsError || !_isOn(after) || !after.allJointsHomed) {
      fail(
        'The controller is not as the next journey needs it after '
        '$_modalDefaults. state: ${after.state}, task_state: '
        '${after.taskState}, estop: ${after.estop}, homed: ${after.homed}, '
        'errors: $errors',
      );
    }
  }

  /// Every work system's stored offset, by `G10 L2` number, from the
  /// bridge's parameters on the operator's session.
  Future<Map<int, _StoredOffset>> _offsetsOf() async {
    final reply = await session.parameters();
    final mmPerUnit = _parametersScale(reply);
    return {
      for (final (index, system) in reply.workOffsets.indexed)
        index + 1: (
          offset: _millimetres(system.offset, mmPerUnit),
          rotation: system.rotation,
        ),
    };
  }

  /// Puts back every work system's offset and rotation, and reads them
  /// back.
  Future<void> _restoreOffsets() async {
    final originals = _originalOffsets!;
    for (final MapEntry(key: number, value: (:offset, :rotation))
        in originals.entries) {
      final line =
          'G21 G10 L2 P$number X${offset[0]} Y${offset[1]} Z${offset[2]} '
          'R$rotation';
      _expectTaken(await _mdi(line), line);
    }
    final restored = await _offsetsOf();
    for (final MapEntry(key: number, value: original) in originals.entries) {
      final at = restored[number];
      if (at == null ||
          !_samePosition(at.offset, original.offset) ||
          (at.rotation - original.rotation).abs() > _atPosition) {
        fail(
          '${_workSystems[number - 1]} reads $at, not $original, after '
          'restore',
        );
      }
    }
  }

  /// The stored G30 position in machine millimetres, from the bridge's
  /// parameters on the operator's session.
  Future<List<double>> _g30Of() async {
    final reply = await session.parameters();
    return _millimetres(reply.g30, _parametersScale(reply));
  }

  /// Puts back the stored G30 position: the controller stores it where the
  /// machine stands, so the operator moves there and stores it, and reads
  /// it back. A G30 the machine cannot reach fails the step.
  Future<void> _restoreG30() async {
    final original = _originalG30!;
    final move = 'G21 G53 G0 X${original[0]} Y${original[1]} Z${original[2]}';
    _expectTaken(await _mdi(move), move);
    _expectTaken(await _mdi('G30.1'), 'G30.1');
    final restored = await _g30Of();
    if (!_samePosition(restored, original)) {
      fail('G30 reads $restored, not $original, after restore');
    }
  }

  /// Whether [a] and [b] are one position, X, Y, Z, within [_atPosition].
  static bool _samePosition(List<double> a, List<double> b) =>
      a.length == b.length &&
      a.indexed.every((axis) => (axis.$2 - b[axis.$1]).abs() <= _atPosition);

  /// The operator clears E-stop, turns the machine on and homes it at the
  /// controller, each step once the controller reports the one before.
  /// A machine already homed is not homed again, so no check can pass on
  /// the homed state an earlier cycle left while a new cycle is starting.
  @override
  Future<void> bringUp() async {
    await session.sendCommand('estop_reset');
    await session.pollStatUntil(
      (stat) => stat.estop == 0,
      'leave the emergency stop',
    );
    await session.sendCommand('machine_on');
    final on = await session.pollStatUntil(_isOn, 'turn on');
    if (!on.allJointsHomed) {
      await session.sendCommand('home', args: {'joint': -1});
    }
    await session.pollStatUntil(
      (stat) => _isOn(stat) && stat.allJointsHomed && _isAtRest(stat),
      'come up homed and at rest',
      timeout: _bringUpTimeout,
    );
  }

  /// Runs [line] at the controller, and returns the stat once the
  /// controller has taken it: run to its end.
  Future<lcnc.LinuxCncStat> _mdi(String line) async {
    await session.sendCommand('mdi', args: {'command': line});
    return session.pollStatUntil(
      (stat) => _isAtRest(stat) && stat.state != _rcsExecuting,
      'take $line',
      timeout: _bringUpTimeout,
    );
  }

  /// Fails, naming [line], unless [stat] shows the controller took it with
  /// no error.
  void _expectTaken(lcnc.LinuxCncStat stat, String line) {
    if (stat.state == _rcsError) fail('$line failed: $errors');
  }

  @override
  Future<void> stopUnderRun() => raiseAlarm();

  /// LinuxCNC announces no restart, so the mark is the interpreter's state
  /// alone.
  @override
  int stopMark() => 0;

  /// An interpreter at rest has stopped: a dwelling or running program's is
  /// not idle.
  @override
  Future<void> awaitStopTaken(int mark) async {
    await session.pollStatUntil(
      _isAtRest,
      'come to rest',
      timeout: _bringUpTimeout,
    );
  }

  @override
  Future<void> keepStoredOffsets() async {
    _originalOffsets ??= await _offsetsOf();
    _changedOffsets = true;
  }

  @override
  Future<void> keepStoredG30() async {
    _originalG30 ??= await _g30Of();
    _changedG30 = true;
  }

  @override
  Future<void> moveTo({required double x}) async {
    final line = 'G21 G53 G0 X$x Y0 Z0';
    final at = await _mdi(line);
    _expectTaken(at, line);
    final mmPerUnit = at.millimetresPerMachineUnit!;
    final reached = [
      for (final axis in at.actualPosition.take(_linearAxes)) axis * mmPerUnit,
    ];
    for (final (axis, value) in reached.indexed) {
      if ((value - [x, 0, 0][axis]).abs() > _atPosition) {
        fail('The machine rests at $reached after $line');
      }
    }
  }

  /// The sim's configuration holds a program at a tool change for the
  /// operator to confirm. LinuxCNC holds nothing for a change to the tool
  /// already in the spindle, which an earlier test may have confirmed, so
  /// the operator records the spindle empty and every change is a real
  /// one. The controller is left with no tool recorded.
  @override
  Future<void> enableToolChangePause() async {
    _expectTaken(await _mdi(_emptySpindle), _emptySpindle);
  }

  @override
  Future<void> startToolChange() async {
    await enableToolChangePause();
    final path = await LinuxCncSimFixture.upload(
      _toolChangeProgram,
      _toolChange,
    );
    await session.sendCommand('program_open', args: {'path': path});
    await session.pollStatUntil(
      (stat) => stat.file == path,
      'open the program',
      timeout: _bringUpTimeout,
    );
    await session.sendCommand('auto', args: {'mode': 'run'});
    await session.pollStatUntil(
      (_) => _toolChangePending,
      'hold for a tool',
      timeout: _bringUpTimeout,
    );
  }

  /// Whether the interpreter waits on a tool change, read from the I/O
  /// controller's own request and acknowledgement pins in the snapshot the
  /// bridge sent last, not from the pending change the bridge derives from
  /// them, which the app reads.
  bool get _toolChangePending {
    final pins = session.lastSnapshot?.sampledValues ?? const {};
    return _highBit.contains(pins[_toolChangeRequest]) &&
        !_highBit.contains(pins[_toolChangeAcknowledged]);
  }

  @override
  Future<void> startHoming() async {
    final from = (await report()).machinePosition.first;
    _expectTaken(
      await _mdi('G21 G53 G0 X${from - _homingDistanceMm}'),
      'the move away from home',
    );
    await session.sendCommand('home', args: {'joint': -1});
    await _awaitActivity(ControllerActivity.homing, 'start homing');
  }

  @override
  Future<void> interruptHoming() async {
    await session.sendCommand('abort');
    await session.pollStatUntil(
      (stat) => _activityOf(stat) != ControllerActivity.homing,
      'end the homing cycle',
      timeout: _bringUpTimeout,
    );
  }

  @override
  Future<void> changeWorkOffsets() async {
    await keepStoredOffsets();
    for (final line in _offsetChange) {
      _expectTaken(await _mdi(line), line);
    }
    await session.sendCommand(
      'feed_override',
      args: {'scale': _raisedFeedScale},
    );
    await session.pollStatUntil(
      (stat) => (stat.feedrate - _raisedFeedScale).abs() < _atPosition,
      'take the feed override',
    );
  }

  /// Out of the emergency stop and switched on, from the controller's own
  /// task state.
  static bool _isOn(lcnc.LinuxCncStat stat) =>
      stat.estop == 0 && stat.taskStateValue == lcnc.LinuxCncTaskState.on;

  /// No program, MDI line or homing cycle in progress, and none paused.
  static bool _isAtRest(lcnc.LinuxCncStat stat) =>
      _activityOf(stat) == ControllerActivity.atRest;

  @override
  Future<String> putProgram(String name, String content) async {
    await LinuxCncSimFixture.upload(name, content);
    return '${LinuxCncSimFixture.uploadFolder}/$name';
  }

  /// A slow feed move in machine coordinates and stated in millimetres,
  /// so a machine set up in inches reads the same distance and feed. It
  /// leaves no distance mode behind, and an abort ends it.
  Future<String> _slowMove() async {
    final from = (await report()).machinePosition.first;
    return 'G21 G53 G1 X${from - _slowMoveMm} F$_slowFeed';
  }

  /// Polls until the controller's own stat shows the [activity] the step
  /// wants. Fails, naming [what], with the stat it shows instead.
  Future<void> _awaitActivity(ControllerActivity activity, String what) =>
      session.pollStatUntil(
        (stat) => _activityOf(stat) == activity,
        what,
        timeout: _bringUpTimeout,
      );

  @override
  Future<void> startMove() async {
    await session.sendCommand('mdi', args: {'command': await _slowMove()});
    await _awaitActivity(ControllerActivity.moving, 'start moving');
  }

  /// The controller reports the jog in its own stat, which the oracle
  /// reads.
  @override
  Future<void> startJog() async {
    await session.sendCommand(
      'jog',
      args: {
        'mode': 'continuous',
        'axes': [
          {'index': _xAxis, 'velocity': -_jogUnitsPerSecond},
        ],
      },
    );
    await _awaitActivity(ControllerActivity.jogging, 'start jogging');
  }

  /// LinuxCNC pauses a program, not a move typed at the controller, so the
  /// operator runs the move as a program and pauses that.
  @override
  Future<void> holdMove() async {
    final path = await LinuxCncSimFixture.upload(
      _heldProgram,
      '${await _slowMove()}\nM2\n',
    );
    await session.sendCommand('program_open', args: {'path': path});
    await session.pollStatUntil(
      (stat) => stat.file == path,
      'open the program',
      timeout: _bringUpTimeout,
    );
    await session.sendCommand('auto', args: {'mode': 'run'});
    await _awaitActivity(ControllerActivity.moving, 'run the program');
    await session.sendCommand('auto', args: {'mode': 'pause'});
    await _awaitActivity(ControllerActivity.held, 'pause the program');
  }

  @override
  Future<void> raiseAlarm() async {
    await session.sendCommand('estop');
    await session.pollStatUntil(
      (stat) =>
          stat.estop != 0 &&
          stat.taskStateValue == lcnc.LinuxCncTaskState.estop,
      'enter the emergency stop',
      timeout: _bringUpTimeout,
    );
  }

  /// What the controller is doing, from its own interpreter state, pause
  /// flag, homing flags, task mode and axis velocities. A jog runs with
  /// the interpreter idle, so it shows as an axis moving in manual mode.
  static ControllerActivity _activityOf(lcnc.LinuxCncStat stat) {
    if (stat.paused != 0 ||
        stat.interpStateValue == lcnc.LinuxCncInterpState.paused) {
      return ControllerActivity.held;
    }
    if (stat.joint.any((joint) => joint.homing != 0)) {
      return ControllerActivity.homing;
    }
    if (stat.interpStateValue != lcnc.LinuxCncInterpState.idle) {
      return ControllerActivity.moving;
    }
    if (stat.taskModeValue == lcnc.LinuxCncTaskMode.manual &&
        stat.axis.any((axis) => axis.velocity != 0)) {
      return ControllerActivity.jogging;
    }
    return ControllerActivity.atRest;
  }

  /// Read from the stat block as the bridge sent it, not from the
  /// app's parse of it, so a fault in the app's mapping does not agree
  /// with itself.
  @override
  Future<ControllerReport> report() async {
    final stat = await session.pollStat();
    final mmPerUnit = stat.millimetresPerMachineUnit;
    if (mmPerUnit == null || stat.actualPosition.length < _linearAxes) {
      fail('The controller reported no position in known units');
    }
    final g5x = _millimetres(stat.g5xOffset, mmPerUnit);
    final g92 = _millimetres(stat.g92Offset, mmPerUnit);
    final tool = _millimetres(stat.toolOffset, mmPerUnit);
    final index = stat.g5xIndex;
    return ControllerReport(
      activity: _toolChangePending
          ? ControllerActivity.toolChange
          : _activityOf(stat),
      safe: _isOn(stat),
      machinePosition: _millimetres(stat.actualPosition, mmPerUnit),
      workOffset: [
        for (var axis = 0; axis < _linearAxes; axis++)
          g5x[axis] + g92[axis] + tool[axis],
      ],
      workSystem: index >= 1 && index <= _workSystems.length
          ? _workSystems[index - 1]
          : null,
      feedOverride: (stat.feedrate * _percentPerScale).round(),
      homed: stat.allJointsHomed,
      units: stat.activeGCodes?.where(_unitsCodes.contains).firstOrNull,
    );
  }

  /// The errors this session drew. The bridge hands each error to the
  /// session whose status request drains it, so one the app's session drew
  /// first is not here.
  @override
  List<String> get errors => [
    for (final error in session.errors) error.description,
  ];

  /// Read from the bridge's parameters on the oracle's own session.
  @override
  Future<Map<String, List<double>>> storedOffsets() async => {
    for (final MapEntry(key: number, value: (:offset, rotation: _))
        in (await _offsetsOf()).entries)
      if (number <= _workSystems.length) _workSystems[number - 1]: offset,
  };

  /// The axis limits of the controller's INI, from the stat block as the
  /// bridge sent it.
  @override
  Future<List<({double min, double max})>> travel() async {
    final stat = await session.pollStat();
    final mmPerUnit = stat.millimetresPerMachineUnit;
    if (mmPerUnit == null || stat.axis.length < _linearAxes) {
      fail('The controller reported no axis limits in known units');
    }
    return [
      for (final axis in stat.axis.take(_linearAxes))
        (
          min: axis.minPositionLimit * mmPerUnit,
          max: axis.maxPositionLimit * mmPerUnit,
        ),
    ];
  }

  /// The HAL graph the bridge lists on the oracle's own session.
  @override
  Future<Set<String>> signalNames() => session.halNames();

  /// Read from the bridge's parameters on the oracle's own session.
  @override
  Future<List<double>> storedG30() => _g30Of();

  /// The operator moves the machine to machine X [x], Y and Z at home, at
  /// the controller with the app connected, and the step waits until [app]
  /// shows it there.
  Future<void> moveToShown(JourneyApp app, {required double x}) async {
    await moveTo(x: x);
    await app.waitFor((app) {
      final at = app.getIt<DROViewCubit>().state.machinePosition;
      return at != null &&
          (at.x - x).abs() < _atPosition &&
          at.y.abs() < _atPosition &&
          at.z.abs() < _atPosition &&
          app.lifecycle.state.lifecycle.activityState is ActivityIdle;
    }, 'the machine to reach X $x');
  }

  /// The bytes the controller holds at [name], relative to its program
  /// directory.
  Future<List<int>> fetchProgram(String name) async {
    final response = await ioHttpGet(Uri.parse('$linuxCncSimFilesUrl/$name'));
    expect(
      response.statusCode,
      HttpStatus.ok,
      reason: utf8.decode(response.body),
    );
    return response.body;
  }
}
