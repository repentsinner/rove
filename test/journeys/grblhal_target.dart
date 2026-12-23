import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:rove_application/rove_application.dart'
    show
        ProgramExecutionError,
        ProgramExecutionInterrupted,
        ProgramExecutionState,
        ProgramExecutionStopped,
        runOutcomeTaskId;
import 'package:rove_domain/rove_domain.dart'
    show
        ActivityExecuting,
        ActivityState,
        ProgramPacing,
        SafetyAlarm,
        SafetyState,
        TransportService,
        UserTask,
        UserTaskSource;

import '../hardware/controller_test_fixture.dart';
import 'journey_target.dart';

/// How long the operator and the oracle wait on the controller's report.
const Duration _reportTimeout = Duration(seconds: 10);

/// How often a wait on a line the oracle reads looks again.
const Duration _lineWait = Duration(milliseconds: 20);

/// The operator's own move and jog: slow and long, so they outlast a
/// journey, and negative, because home is the positive end of travel.
const String _slowMove = 'G91 G21 G1 X-50 F10';
const String _slowJog = r'$J=G91 G21 X-50 F10';

/// The jog that takes the machine away from home before the operator homes
/// it, far enough that the cycle's seek outlasts the app's connect.
const String _jogAway = r'$J=G91 G21 X-100 F5000';

/// The tool change mode setting, the mode that holds a program at M6 until
/// a cycle start, and the change the operator starts at the controller.
const int _toolChangeModeSetting = 341;
const String _manualToolChange = '1';
const String _toolChange = 'T2 M6';

/// The realtime bytes the operator sends.
const int _softReset = 0x18;
const int _feedHold = 0x21;
const int _jogCancel = 0x85;
const int _feedOverrideReset = 0x90;
const int _feedOverrideCoarsePlus = 0x91;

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

/// The stored work systems by `$#` name, as `G10 L2` numbers them.
const Map<String, int> _workSystems = {
  'G54': 1,
  'G55': 2,
  'G56': 3,
  'G57': 4,
  'G58': 5,
  'G59': 6,
  'G59.1': 7,
  'G59.2': 8,
  'G59.3': 9,
};

/// The units words of the parser state, and the parser state line.
const Set<String> _unitsWords = {'G20', 'G21'};
const String _parserStatePrefix = '[GC:';

/// X, Y and Z lead an offset in the controller's `$#` table.
const int _linearAxes = 3;

/// The `$#` line that gives a work system's offset.
final RegExp _offsetLine = RegExp(r'^\[([A-Z0-9.]+):([-0-9.,]+)');

/// A setting line in the controller's `$$` answer: its number and value.
final RegExp _settingLine = RegExp(r'^\$(\d+)=([-0-9.]+)$');

/// The settings grblHAL places its travel by: hard limits and their
/// enable bit, the homing flags and the force-origin bit, the homing
/// direction mask, the pull-off, the first homing cycle and the last, and
/// each linear axis's maximum travel, with the axis's bit in a mask.
const int _hardLimitsSetting = 21;
const int _hardLimitsEnableBit = 1;
const int _homingFlagsSetting = 22;
const int _forceOriginBit = 8;
const int _homingDirectionSetting = 23;
const int _pullOffSetting = 27;
const int _firstHomingCycleSetting = 44;
const int _lastHomingCycleSetting = 49;
const List<({int travel, int bit})> _axisTravel = [
  (travel: 130, bit: 1),
  (travel: 131, bit: 2),
  (travel: 132, bit: 4),
];

/// The stored G30 position's name in the `$#` table.
const String _g30 = 'G30';

/// The machine position in a status report: X, Y and Z lead it.
final RegExp _machinePositionField = RegExp(
  r'\|MPos:([-0-9.]+),([-0-9.]+),([-0-9.]+)',
);

/// How close, in millimetres, the controller reads a position it has
/// reached or stored: within a few of its motor steps.
const double _atPosition = 0.01;

/// A grblHAL controller. It serves one WebSocket stream, and a second
/// client contends for it (§spec:hardware-testing), so the oracle reads
/// the controller's lines on the app's link and parses them apart from the
/// app, and the operator acts on a link of its own while the app is
/// disconnected.
class GrblHalTarget implements JourneyTarget, JourneyOperator, JourneyOracle {
  final GrblRealtimeReportParser _reports = GrblRealtimeReportParser();
  final List<String> _errors = [];
  final List<Completer<RealtimeReportResult>> _awaitingReport = [];

  Directory? _programs;
  StreamSubscription<String>? _frames;
  TransportService? _appLink;

  /// The last work offset the controller reported. A report gives the
  /// machine position, or the work position this offsets.
  ParsedPosition? _workOffset;

  /// The last work system and overrides the controller reported. A report
  /// carries them every few cycles, and when they change.
  WorkCoordinateSystem? _workSystem;
  OverrideStatus? _overrides;
  bool? _homed;

  String? _units;

  /// The controller's settings from its answers to the app's `$$` query,
  /// by number.
  final Map<int, double> _settings = {};

  /// The restarts the controller announced on the app's link.
  int _restarts = 0;

  /// [_restarts] when the controller last reported every axis homed.
  int _restartsWhenHomed = 0;

  /// The stored offsets of the controller's last `$#` answer on the app's
  /// link, by G-code.
  final Map<String, List<double>> _storedOffsets = {};

  /// The controller's stored offsets, as `X… Y… Z…` by `$#` name, and its
  /// tool change mode, as they stood before the first journey in this
  /// isolate changed them. Recorded once, so a restore that failed does
  /// not become the next journey's original.
  static Map<String, String>? _originalOffsets;
  static String? _originalToolChangeMode;

  /// The controller's stored G30 position in machine millimetres, X, Y, Z,
  /// as it stood before the first journey in this isolate changed it.
  static List<double>? _originalG30;

  /// What this journey changed, which [close] puts back.
  bool _changedOffsets = false;
  bool _changedToolChangeMode = false;
  bool _changedG30 = false;

  @override
  String get address => controllerUrl;

  /// grblHAL holds no program directory the app lists, so the operator's
  /// programs sit in a local folder.
  @override
  String? get programDirectory => _programs?.path;

  /// The app streams a run to grblHAL.
  @override
  ProgramPacing get pacing => .sender;

  /// grblHAL reports in `Ln:` the planner block its stepper is preparing
  /// segments from, not the block in motion. The segment buffer holds up
  /// to a tenth of a second of motion, less than one line of the square
  /// takes at its feed.
  @override
  int get reportedLineLead => 1;

  /// grblHAL reports a commanded move as Run.
  @override
  bool showsMove(ActivityState shown) => shown is ActivityExecuting;

  /// A reset in motion leaves grblHAL in an alarm.
  @override
  bool showsAlarm(SafetyState shown) => shown is SafetyAlarm;

  /// A reset under a run ends it as stopped, or in an error when the
  /// controller raises an alarm for the position it lost. A board whose
  /// reset closes the link ends it as interrupted.
  @override
  bool endedByStopUnderRun(ProgramExecutionState ended) => switch (ended) {
    ProgramExecutionStopped() ||
    ProgramExecutionError() ||
    ProgramExecutionInterrupted() => true,
    _ => false,
  };

  @override
  bool isJog(String frame) => frame.trimLeft().startsWith(r'$J=');

  /// The app ends the run as it ends any other, with the run outcome's
  /// task.
  @override
  bool asksAfterStopUnderRun(UserTask task) =>
      task.id == runOutcomeTaskId &&
      task.source == UserTaskSource.programExecution;

  /// A `grblhal-sim-gap`. The sim has no homing switches, so its profile
  /// homes every axis manually, and grblHAL clears a manual homing at
  /// every restart: each reset keeps only the axes a homing cycle homes
  /// (`limits_set_homing_axes`). A machine with switches keeps its homing
  /// through a reset that loses no position. Leaving check mode is a
  /// reset, so the sim, unlike a machine, is unhomed after a check-mode
  /// validation, and refuses a tool change (error 46).
  @override
  bool get homingLostToRestart =>
      grblHalIsSim && _restarts > _restartsWhenHomed;

  @override
  JourneyOperator get operator => this;

  @override
  JourneyOracle get oracle => this;

  @override
  Future<void> open() async {
    _programs = await Directory.systemTemp.createTemp('rove_journey_programs');
  }

  /// The oracle reads the controller's lines on the app's link, and the
  /// operator resets the controller on it under a run.
  @override
  void joinAppLink(TransportService link) {
    _appLink = link;
    _frames = link.messageStream.listen(wholeLines(_readLine));
  }

  /// Each step runs whatever the one before it threw, because the next
  /// journey would inherit what a skipped restore left.
  @override
  Future<void> close() async {
    await _frames?.cancel();
    await runEach([
      // Whatever the operator left running is stopped first. A machine at
      // rest takes the stop as nothing.
      () => _atController(_stop),
      bringUp,
      if (_changedOffsets) _restoreOffsets,
      if (_changedToolChangeMode) _restoreToolChangeMode,
      if (_changedG30) _restoreG30,
      () async => _programs?.delete(recursive: true),
    ]);
  }

  /// Puts back the tool change mode [enableToolChangePause] changed, and
  /// reads it back.
  Future<void> _restoreToolChangeMode() => _atController((link) async {
    final original = _originalToolChangeMode!;
    await _command(link, '\$$_toolChangeModeSetting=$original');
    final restored = await _toolChangeModeOf(link);
    if (restored != original) {
      fail('\$$_toolChangeModeSetting reads $restored, not $original');
    }
  });

  /// Puts back the stored offsets, the G92 offset, the units, the work
  /// system and the feed override, and reads the offsets back.
  Future<void> _restoreOffsets() => _atController((link) async {
    final originals = _originalOffsets!;
    await _command(link, 'G21 G90 G54');
    await _command(link, 'G92.1');
    for (final MapEntry(key: name, value: offset) in originals.entries) {
      await _command(link, 'G10 L2 P${_workSystems[name]} $offset');
    }
    link.sendRealtime(_feedOverrideReset);
    final restored = await _offsetsOf(link);
    for (final MapEntry(key: name, value: offset) in originals.entries) {
      if (restored[name] != offset) {
        fail('$name reads ${restored[name]}, not $offset, after restore');
      }
    }
  });

  @override
  Future<void> keepStoredOffsets() => _atController(_recordOffsets);

  @override
  Future<void> keepStoredG30() => _atController((link) async {
    _originalG30 ??= await _g30Of(link);
    _changedG30 = true;
  });

  /// Puts back the stored G30 position: the controller stores it where the
  /// machine stands, so the operator moves there and stores it, and reads
  /// it back. A G30 the machine cannot reach fails the step.
  Future<void> _restoreG30() => _atController((link) async {
    final original = _originalG30!;
    await _moveTo(link, original);
    await _command(link, 'G30.1');
    final restored = await _g30Of(link);
    for (final (axis, at) in restored.indexed) {
      if ((at - original[axis]).abs() > _atPosition) {
        fail('G30 reads $restored, not $original, after restore');
      }
    }
  });

  /// The stored G30 position in the controller's `$#` table.
  static Future<List<double>> _g30Of(ControllerTestFixture link) async {
    for (final line in await link.command(r'$#')) {
      final match = _offsetLine.firstMatch(line);
      if (match?.group(1) == _g30) {
        return [
          for (final axis in match!.group(2)!.split(',').take(_linearAxes))
            double.parse(axis),
        ];
      }
    }
    fail('The controller reported no stored G30');
  }

  @override
  Future<void> moveTo({required double x}) =>
      _atController((link) => _moveTo(link, [x, 0, 0]));

  /// Moves the machine to the machine position [at], X, Y, Z, and waits
  /// until the controller reports it at rest there.
  static Future<void> _moveTo(
    ControllerTestFixture link,
    List<double> at,
  ) async {
    await _command(link, 'G21 G53 G0 X${at[0]} Y${at[1]} Z${at[2]}');
    await link.waitUntilIdle();
    final status = await link.statusWith(['MPos']);
    final match = _machinePositionField.firstMatch(status);
    final reached = [
      for (var axis = 1; axis <= _linearAxes; axis++)
        double.parse(match!.group(axis)!),
    ];
    for (final (axis, value) in reached.indexed) {
      if ((value - at[axis]).abs() > _atPosition) {
        fail('The machine rests at $reached, not $at');
      }
    }
  }

  /// Records the stored offsets, once per isolate, and marks them for
  /// [close] to put back.
  Future<void> _recordOffsets(ControllerTestFixture link) async {
    _originalOffsets ??= await _offsetsOf(link);
    _changedOffsets = true;
  }

  /// The operator resets, unlocks and homes the controller on a link of
  /// their own, and lets go of it.
  @override
  Future<void> bringUp() async {
    final link = ControllerTestFixture(address);
    await link.setUp();
    await link.disconnect();
  }

  /// The operator acts on a link of their own and lets go of it. What they
  /// started goes on at the controller.
  Future<void> _atController(
    Future<void> Function(ControllerTestFixture link) act,
  ) async {
    final link = ControllerTestFixture(address);
    await link.connect();
    try {
      await act(link);
    } finally {
      await link.disconnect();
    }
  }

  /// Asks the controller for its status until [reached] holds. Fails,
  /// naming [what], when it does not within the bound.
  Future<void> _awaitStatus(
    ControllerTestFixture link,
    bool Function(MachineStatus status) reached,
    String what,
  ) async {
    final deadline = DateTime.now().add(_reportTimeout);
    while (true) {
      final status = await link.requestStatus();
      if (reached(status)) return;
      if (DateTime.now().isAfter(deadline)) {
        fail('The controller did not $what. It reports ${status.name}');
      }
    }
  }

  /// Ends a move or a jog, so the reset that follows finds the machine
  /// stopped and its position kept.
  Future<void> _stop(ControllerTestFixture link) async {
    link
      ..sendRealtime(_jogCancel)
      ..sendRealtime(_feedHold);
    await _awaitStatus(
      link,
      (status) => status != .running && status != .jogging,
      'stop moving',
    );
  }

  Future<void> _move(ControllerTestFixture link) async {
    link.send(_slowMove);
    await _awaitStatus(link, (status) => status == .running, 'start moving');
  }

  @override
  Future<void> startMove() => _atController(_move);

  @override
  Future<void> startJog() => _atController((link) async {
    link.send(_slowJog);
    await _awaitStatus(link, (status) => status == .jogging, 'start jogging');
  });

  @override
  Future<void> holdMove() => _atController((link) async {
    await _move(link);
    link.sendRealtime(_feedHold);
    await _awaitStatus(link, (status) => status == .hold, 'hold the move');
  });

  /// A reset while the machine moves loses its position, which grblHAL
  /// answers with an alarm.
  @override
  Future<void> raiseAlarm() => _atController((link) async {
    await _move(link);
    link.sendRealtime(_softReset);
    await _awaitStatus(link, (status) => status == .alarm, 'raise an alarm');
  });

  /// The controller serves one stream, so the reset goes out on the app's
  /// link, as the operator's reset button acts on the board under the
  /// sender.
  @override
  Future<void> stopUnderRun() async {
    final link = _appLink;
    if (link == null) fail('The app has not joined the controller');
    final mark = stopMark();
    link.sendRawBytes([_softReset]);
    await awaitStopTaken(mark);
  }

  /// A stop on grblHAL is a reset, so the restarts the controller has
  /// announced on the app's link mark it.
  @override
  int stopMark() => _restarts;

  /// grblHAL reports Idle through a dwell and between lines, so a report
  /// at rest is no evidence of a stop. The restart a reset announces on
  /// the app's link is.
  @override
  Future<void> awaitStopTaken(int mark) async {
    final deadline = DateTime.now().add(_reportTimeout);
    while (_restarts <= mark) {
      if (DateTime.now().isAfter(deadline)) {
        fail('The controller announced no restart within $_reportTimeout');
      }
      await Future<void>.delayed(_lineWait);
    }
  }

  @override
  Future<void> startHoming() => _atController((link) async {
    link.send(_jogAway);
    await _awaitStatus(link, (status) => status == .jogging, 'start jogging');
    await link.waitUntilIdle();
    link.send(r'$H');
    await _awaitStatus(link, (status) => status == .homing, 'start homing');
  });

  /// The controller serves one stream, so the reset goes out on the app's
  /// link.
  @override
  Future<void> interruptHoming() => stopUnderRun();

  @override
  Future<void> enableToolChangePause() => _atController((link) async {
    _originalToolChangeMode ??= await _toolChangeModeOf(link);
    _changedToolChangeMode = true;
    await _command(link, '\$$_toolChangeModeSetting=$_manualToolChange');
  });

  /// The controller's tool change mode.
  static Future<String> _toolChangeModeOf(ControllerTestFixture link) async {
    final reply = await link.command('\$$_toolChangeModeSetting');
    final setting = reply.firstWhere(
      (line) => line.startsWith('\$$_toolChangeModeSetting='),
      orElse: () => fail('The controller has no tool change mode: $reply'),
    );
    return setting.substring(setting.indexOf('=') + 1);
  }

  @override
  Future<void> startToolChange() async {
    await enableToolChangePause();
    await _atController((link) async {
      link.send(_toolChange);
      await _awaitStatus(link, (status) => status == .tool, 'hold for a tool');
    });
  }

  @override
  Future<void> changeWorkOffsets() => _atController((link) async {
    await _recordOffsets(link);
    for (final line in _offsetChange) {
      await _command(link, line);
    }
    link.sendRealtime(_feedOverrideCoarsePlus);
    // The override takes on the controller's next cycle, which a status
    // report shows.
    final deadline = DateTime.now().add(_reportTimeout);
    while (!(await link.statusWith(['Ov'])).contains('|Ov:110,')) {
      if (DateTime.now().isAfter(deadline)) {
        fail('The controller did not take the feed override');
      }
    }
  });

  /// Sends [line] and fails unless the controller accepts it.
  static Future<void> _command(ControllerTestFixture link, String line) async {
    final reply = await link.command(line);
    if (reply.last != 'ok') fail('$line was answered ${reply.last}');
  }

  /// The stored work systems' offsets in the controller's `$#` table, as
  /// `X… Y… Z…` by name.
  static Future<Map<String, String>> _offsetsOf(
    ControllerTestFixture link,
  ) async {
    final offsets = <String, String>{};
    for (final line in await link.command(r'$#')) {
      final match = _offsetLine.firstMatch(line);
      if (match == null || !_workSystems.containsKey(match.group(1))) {
        continue;
      }
      final axes = match.group(2)!.split(',');
      offsets[match.group(1)!] = 'X${axes[0]} Y${axes[1]} Z${axes[2]}';
    }
    if (offsets.isEmpty) fail('The controller reported no stored offsets');
    return offsets;
  }

  @override
  Future<String> putProgram(String name, String content) async {
    await File('${_programs!.path}/$name').writeAsString(content);
    return name;
  }

  @override
  Future<ControllerReport> report() async {
    final deadline = DateTime.now().add(_reportTimeout);
    while (true) {
      final next = Completer<RealtimeReportResult>();
      _awaitingReport.add(next);
      final remaining = deadline.difference(DateTime.now());
      final report = await next.future.timeout(
        remaining.isNegative ? Duration.zero : remaining,
        onTimeout: () => fail(
          'The controller sent no status report with a machine position '
          'on the app\'s link within $_reportTimeout',
        ),
      );
      final at = _machinePosition(report);
      if (at == null) continue;
      final offset = _workOffset;
      return ControllerReport(
        activity: switch (report.status) {
          .running => ControllerActivity.moving,
          .homing => ControllerActivity.homing,
          .tool => ControllerActivity.toolChange,
          .jogging => ControllerActivity.jogging,
          .hold || .paused || .door => ControllerActivity.held,
          _ => ControllerActivity.atRest,
        },
        safe: report.status != .alarm && report.status != .error,
        machinePosition: [at.x, at.y, at.z],
        workOffset: offset == null ? null : [offset.x, offset.y, offset.z],
        workSystem: _workSystem?.gCodeName,
        feedOverride: _overrides?.feedOverride,
        homed: _homed,
        units: _units,
      );
    }
  }

  @override
  List<String> get errors => List.unmodifiable(_errors);

  /// Read from the controller's last answer to the app's `$#` queries.
  @override
  Future<Map<String, List<double>>> storedOffsets() async {
    if (_storedOffsets.isEmpty) {
      fail("The controller has answered no offsets query on the app's link");
    }
    return Map.unmodifiable(_storedOffsets);
  }

  /// Placed from the controller's own settings, read on the app's link, as
  /// grblHAL's soft limits place it: from the homed end, the pull-off in
  /// from either end where hard limits are on, and the far end at zero
  /// where the homing flags force the origin and the axis homes toward
  /// its minimum. An axis no homing cycle homes has no travel, and fails
  /// the step.
  @override
  Future<List<({double min, double max})>> travel() async {
    int flag(int setting) => (_settings[setting] ?? 0).toInt();
    final hardLimits = flag(_hardLimitsSetting) & _hardLimitsEnableBit != 0;
    final pullOff = hardLimits ? _settings[_pullOffSetting] ?? 0.0 : 0.0;
    final forceOrigin = flag(_homingFlagsSetting) & _forceOriginBit != 0;
    final towardMinimum = flag(_homingDirectionSetting);
    final cycles = [
      for (
        var setting = _firstHomingCycleSetting;
        setting <= _lastHomingCycleSetting;
        setting++
      )
        flag(setting),
    ].fold(0, (mask, cycle) => mask | cycle);
    return [
      for (final axis in _axisTravel)
        if (_settings[axis.travel]?.abs() case final travel?
            when cycles & axis.bit != 0)
          forceOrigin && towardMinimum & axis.bit != 0
              ? (min: 0.0, max: travel - pullOff)
              : (min: -travel + pullOff, max: forceOrigin ? 0.0 : -pullOff)
        else
          fail(
            'The controller reports no travel for the axis of '
            '\$${axis.travel}: $_settings',
          ),
    ];
  }

  /// grblHAL lists its pins by role description (`$pins`), and the app
  /// names each by a rule of its own and adds the inputs a status report
  /// carries, so the oracle has no list to compare the app's with.
  @override
  Future<Set<String>?> signalNames() async => null;

  /// Read from the controller's last answer to the app's `$#` queries.
  @override
  Future<List<double>> storedG30() async =>
      _storedOffsets[_g30] ??
      fail("The controller has answered no offsets query on the app's link");

  ParsedPosition? _machinePosition(RealtimeReportResult report) {
    final machine = report.machinePosition;
    if (machine != null) return machine;
    final work = report.workPosition;
    final offset = _workOffset;
    if (work == null || offset == null) return null;
    return ParsedPosition(
      x: work.x + offset.x,
      y: work.y + offset.y,
      z: work.z + offset.z,
    );
  }

  void _readLine(String line) {
    if (GrblStringMessage.classify(line) == GrblStringMessageType.welcome) {
      _restarts++;
      return;
    }
    // The app asks for the parser state on connect and after a change.
    if (line.startsWith(_parserStatePrefix)) {
      _units = line
          .substring(_parserStatePrefix.length, line.length - 1)
          .split(' ')
          .where(_unitsWords.contains)
          .firstOrNull;
      return;
    }
    if (_settingLine.firstMatch(line) case final match?) {
      _settings[int.parse(match.group(1)!)] = double.parse(match.group(2)!);
      return;
    }
    final report = _reports.parseRealtimeReport(line);
    if (report != null) {
      _workOffset = report.workCoordinateOffsets ?? _workOffset;
      _workSystem = report.workCoordinateSystem ?? _workSystem;
      _overrides = report.overrides ?? _overrides;
      _homed = report.homed ?? _homed;
      if (report.homed ?? false) _restartsWhenHomed = _restarts;
      final awaiting = List.of(_awaitingReport);
      _awaitingReport.clear();
      for (final next in awaiting) {
        next.complete(report);
      }
      return;
    }
    // The app asks for the table on connect and after a change, so the
    // controller's answers on its link keep the oracle's copy current.
    if (_offsetLine.firstMatch(line) case final match?) {
      _storedOffsets[match.group(1)!] = [
        for (final axis in match.group(2)!.split(',').take(_linearAxes))
          double.parse(axis),
      ];
      return;
    }
    // The catalogue of codes the controller can raise parses to the same
    // result as a code it raised, so the prefix tells them apart.
    if (GrblMessagePrefix.error.matches(line) ||
        GrblMessagePrefix.alarm.matches(line)) {
      _errors.add(line);
    }
  }
}
