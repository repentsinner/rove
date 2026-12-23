// Each test homes the machine before it runs, and restores and homes it
// after.
@Timeout(Duration(minutes: 5))
@Tags(['hardware'])
library;

import 'dart:io';

import 'package:gcode_core/gcode_core.dart' show Axis, FeedRate, Point;
import 'package:logging/logging.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

import '../utils/test_mocks.dart';
import 'controller_test_fixture.dart';
import 'live_app_stack.dart';

// ── Bench envelope ─────────────────────────────────────────────────────
//
// Home is the positive end of travel, so every program moves negative of
// the post-homing pull-off, and each program's moves sum to under 5 mm.

/// The feed every program moves at, under the bench ceiling of 300 mm/min.
const int _feedMmPerMin = 200;

/// Slow enough that the square takes about ten seconds.
const int _squareFeedMmPerMin = 120;

// ── Controller registers the tests change and restore ──────────────────

/// Step idle delay: a setting with no effect on motion or safety.
const int _idleDelaySetting = 1;
const String _idleDelayTrial = '30';

/// The status report mask, which the app writes on every connect.
const int _statusReportMaskSetting = 10;

/// grblHAL's refusal of a `$` command outside the idle state.
const int _notIdleError = 8;

/// grblHAL realtime bytes.
const int _feedOverrideReset = 0x90;
const int _rapidOverrideReset = 0x95;
const int _spindleOverrideReset = 0x99;

/// Work coordinate systems G54 to G59, by `$#` name, as `G10 L2 P` numbers.
const Map<String, int> _workSystems = {
  'G54': 1,
  'G55': 2,
  'G56': 3,
  'G57': 4,
  'G58': 5,
  'G59': 6,
};

/// The value an override register holds when nothing has changed it.
const int _overrideNeutral = 100;

/// Positions agree when within the controller's three reported decimals.
const double _positionTolerance = 0.0015;

/// Runs the tests of defects the roadmap tracks, which skip otherwise.
/// The hardware tag already needs `--run-skipped`, so a `skip:` argument
/// cannot keep them out of a bench run.
const bool _runKnownDefects = bool.fromEnvironment('RUN_KNOWN_DEFECTS');

const Duration _settle = Duration(milliseconds: 500);

/// Long enough for several status cycles to reach the app.
const Duration _statusCycles = Duration(seconds: 2);

const Duration _runTimeout = Duration(seconds: 60);
const Duration _stateTimeout = Duration(seconds: 15);

// ── Programs ───────────────────────────────────────────────────────────

/// A small square in relative moves that ends where it started.
final String _squareProgram = () {
  const segments = 20;
  const side = 4.0;
  const step = side / segments;
  String edge(String axis, double delta) =>
      List.filled(segments, 'G1 $axis$delta').join('\n');
  return [
    'G21',
    'G91',
    'G1 F$_squareFeedMmPerMin',
    edge('X', -step),
    edge('Y', -step),
    edge('X', step),
    edge('Y', step),
    'G90',
    '',
  ].join('\n');
}();

/// 0-based file line of the square's first move.
const int _squareFirstMove = 3;

/// A program that changes the controller's state as it runs: both work
/// offsets, the active system, a G92 offset, and the units. Its moves sum
/// to 1.5 mm in X and 1 mm in Y.
const String _stateChangingProgram =
    '''
G21 G90 G54
G91 G1 X-0.5 F$_feedMmPerMin
G10 L20 P1 X0 Y0 Z0
G1 Y-0.5
G10 L20 P2 X1 Y1 Z1
G55
G1 X-0.5
G92 X0 Y0
G1 Y-0.5
G20
G1 X-0.02
G4 P3
G1 Y-0.02
''';

/// 0-based file line of the dwell, during which the overrides change.
const int _stateChangingDwellLine = 11;

/// A program whose second line the controller refuses, before anything
/// moves, followed by moves that shall not run.
const String _refusedLineProgram =
    '''
G21 G91
G1 X
G1 X-0.2 F$_feedMmPerMin
G1 X-0.2
G1 X-0.2
''';

/// 0-based file line of the line [_refusedLineProgram] has refused.
const int _refusedLineIndex = 1;

/// The soft reset as the recording transport writes it.
const String _softResetFrame = '0x18';

// ── What the controller held before the suite ──────────────────────────

/// The controller registers the suite changes, as read before it ran.
class _Baseline {
  _Baseline(this.state);

  final ControllerState state;

  String? get tool => state.modalWords
      .where((w) => w.startsWith('T'))
      .map((w) => w.substring(1))
      .firstOrNull;
}

_Baseline? _baseline;

String _axes(List<double> values) =>
    'X${values[0]} Y${values[1]} Z${values[2]}';

bool _same(List<double> a, List<double> b) =>
    a.length == b.length &&
    [
      for (var i = 0; i < a.length; i++) (a[i] - b[i]).abs(),
    ].every((d) => d <= _positionTolerance);

/// Resets and homes the controller, then puts back every register the
/// suite changes and reads each one back. Throws when one does not match
/// the baseline, because a later test or the operator would inherit it.
Future<void> _restoreController() async {
  final baseline = _baseline;
  final fixture = ControllerTestFixture(controllerUrl);
  await fixture.setUp();
  await fixture.disconnect();
  if (baseline == null) return;

  final link = ControllerTestFixture(controllerUrl);
  await link.connect();
  try {
    Future<void> send(String line) async {
      final reply = await link.command(line);
      if (reply.last != 'ok') {
        throw StateError('Restore line $line answered ${reply.last}');
      }
    }

    // Units first: G10 L2 values are read in the active units.
    await send('G21 G90 G54');
    await send('G92.1');
    for (final MapEntry(key: name, value: p) in _workSystems.entries) {
      await send('G10 L2 P$p ${_axes(baseline.state.offsets[name]!)}');
    }
    final tool = baseline.tool;
    if (tool != null) await send('M61 Q$tool');
    for (final MapEntry(key: number, value: value)
        in baseline.state.settings.entries) {
      await send('\$$number=$value');
    }
    link
      ..sendRealtime(_feedOverrideReset)
      ..sendRealtime(_rapidOverrideReset)
      ..sendRealtime(_spindleOverrideReset);
    await Future<void>.delayed(_settle);

    final now = await ControllerState.readOn(
      link,
      settingNumbers: baseline.state.settings.keys.toList(),
    );
    final mismatches = [
      for (final name in [..._workSystems.keys, 'G92'])
        if (!_same(now.offsets[name]!, baseline.state.offsets[name]!))
          '$name ${now.offsets[name]} != ${baseline.state.offsets[name]}',
      if (now.modalWords.where((w) => w.startsWith('T')).firstOrNull !=
          baseline.state.modalWords.where((w) => w.startsWith('T')).firstOrNull)
        'tool ${now.parserState}',
      if (!now.modalWords.contains('G21')) 'units ${now.parserState}',
      if (!now.modalWords.contains('G54')) 'system ${now.parserState}',
      for (final MapEntry(key: number, value: value)
          in baseline.state.settings.entries)
        if (now.settings[number] != value)
          '\$$number=${now.settings[number]} != $value',
      if (now.overrides.any((o) => o != _overrideNeutral))
        'overrides ${now.overrides}',
    ];
    if (mismatches.isNotEmpty) {
      throw StateError('Controller not restored: ${mismatches.join('; ')}');
    }
  } finally {
    await link.disconnect();
  }
}

/// Every difference between what the app [shown] and what the
/// [controller] reports, as readable lines. Empty when they agree.
List<String> _differences(_Shown shown, ControllerState controller) {
  final words = controller.modalWords;
  final units = words.firstWhere((w) => w == 'G20' || w == 'G21');
  final system = words.firstWhere(_workSystems.containsKey);
  final codes = shown.codes;
  final overrides = shown.overrides;

  return [
    if (!_same(shown.workPosition ?? const [], controller.workPosition))
      'work position: app ${shown.workPosition}, '
          'controller ${controller.workPosition}',
    if (!_same(shown.workOffset ?? const [], controller.workOffset))
      'work offset: app ${shown.workOffset}, '
          'controller ${controller.workOffset}',
    if (shown.system != controller.workCoordinateSystem)
      'active system: app ${shown.system}, '
          'controller ${controller.workCoordinateSystem}',
    for (final MapEntry(key: name, value: p) in _workSystems.entries)
      if (!_same(
        shown.fixtureTable[p - 1] ?? const [],
        controller.offsets[name]!,
      ))
        'fixture table $name: app ${shown.fixtureTable[p - 1]}, '
            'controller ${controller.offsets[name]}',
    if (codes == null || !codes.hasCode(units))
      'units: app ${codes?.gCodes}, controller $units',
    if (codes == null || !codes.hasCode(system))
      'modal system: app ${codes?.gCodes}, controller $system',
    if (overrides == null ||
        overrides.length != controller.overrides.length ||
        [
          for (var i = 0; i < overrides.length; i++)
            overrides[i] == controller.overrides[i],
        ].contains(false))
      'overrides: app $overrides, controller ${controller.overrides}',
    for (final MapEntry(key: number, value: value)
        in controller.settings.entries)
      if (shown.settings[number] != value)
        '\$$number: app ${shown.settings[number]}, controller $value',
  ];
}

/// @spec §spec:derived-state — the controller owns its offsets, modal
/// state, overrides, settings, and activity, and the app shows what the
/// controller reports. Each test drives the real application stack against
/// a live grblHAL controller through a case of grblHAL's own: a `$`
/// setting changed while the app was away, console queries grblHAL
/// refuses during a run, and a reply its jog cancel discards. The cases
/// both backends share are journeys (test/journeys). A program that
/// changes the controller's state is one of them, and stays here, skipped,
/// until the app refreshes what a program line changes
/// (§road:program-run-state-refresh), which hoists it.
///
/// The controller serves one WebSocket client: a second connection is
/// accepted and closed at once with no reply, and the first stays open. So
/// every out-of-band change is made while the app is disconnected.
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

  LiveApp? app;
  var reachable = true;

  setUpAll(() async {
    RealConnectionStack.registerFallbacks();
    final fixture = ControllerTestFixture(controllerUrl);
    try {
      await fixture.connect();
    } on Object catch (error) {
      if (!ControllerTestFixture.isUnreachable(error)) rethrow;
      reachable = false;
      return;
    }
    await fixture.reset();
    await fixture.disconnect();
    _baseline = _Baseline(
      await ControllerState.read(
        settingNumbers: [_idleDelaySetting, _statusReportMaskSetting],
      ),
    );
    if (!_same(_baseline!.state.offsets['G92']!, const [0, 0, 0])) {
      throw StateError('The controller starts with a G92 offset set');
    }
  });

  setUp(() async {
    if (!reachable) return;
    final fixture = ControllerTestFixture(controllerUrl);
    await fixture.setUp();
    await fixture.disconnect();
    await Future<void>.delayed(_settle);
  });

  tearDown(() async {
    // The restore runs even when the app fails to let go, because a later
    // test or the operator would inherit what the test changed.
    try {
      await app?.dispose();
    } finally {
      app = null;
      await Future<void>.delayed(_settle);
      if (reachable) await _restoreController();
      await Future<void>.delayed(_settle);
    }
  });

  /// Declares a test that skips when the controller is unreachable. A
  /// skip marked in setUp leaves the body to run, so the body checks.
  void benchTest(
    String description,
    Future<void> Function() body, {
    Object? tags,
  }) => test(description, () async {
    if (!reachable) {
      markTestSkipped('Controller unreachable');
      return;
    }
    await body();
  }, tags: tags);

  Future<LiveApp> connectApp({String program = ''}) async {
    final live = app = LiveApp(program: program);
    await live.connect();
    await live.awaitConnectSequence();
    return live;
  }

  /// Disconnects the app, reads the controller on a raw link, and returns
  /// what the app showed just before against what the controller holds.
  Future<List<String>> compareAfterDisconnect(LiveApp live) async {
    // Long enough for the last change to show in the app.
    await Future<void>.delayed(_statusCycles);
    final shown = _Shown.of(live);
    await live.dispose();
    app = null;
    await Future<void>.delayed(_settle);
    final controller = await ControllerState.read(
      settingNumbers: [_idleDelaySetting],
    );
    return _differences(shown, controller);
  }

  group('a change the app did not make', () {
    benchTest(
      'to a setting, made while the app is disconnected, shows once the app '
      'connects',
      () async {
        // Defined end state: after the connect sequence, the app shows the
        // setting the controller holds. The offsets, units and overrides
        // the same change covers on both backends are a journey
        // (test/journeys/connect_journeys_test.dart); a `$` setting is
        // grblHAL's own.
        final link = ControllerTestFixture(controllerUrl);
        await link.connect();
        try {
          final line = '\$$_idleDelaySetting=$_idleDelayTrial';
          expect((await link.command(line)).last, 'ok', reason: line);
        } finally {
          await link.disconnect();
        }
        final controller = await ControllerState.read(
          settingNumbers: [_idleDelaySetting],
        );
        expect(controller.settings[_idleDelaySetting], _idleDelayTrial);

        final live = await connectApp();
        await within(
          () =>
              _Shown.of(live).settings[_idleDelaySetting] ==
              controller.settings[_idleDelaySetting],
          _stateTimeout,
        );

        expect(
          _Shown.of(live).settings[_idleDelaySetting],
          controller.settings[_idleDelaySetting],
        );
      },
    );
  });

  group('a program that changes controller state as it runs', () {
    benchTest(
      'leaves the app showing the state the controller ends in',
      // The fixture table and the modal state keep their start-of-run
      // values: the app asks for them only on connect and after a report
      // gap. The DRO, the work offset, the active system, and the
      // overrides follow the controller.
      () async {
        if (!_runKnownDefects) {
          markTestSkipped(
            'The app does not re-query offsets and modal state after a run '
            '(§road:program-run-state-refresh)',
          );
          return;
        }
        // Defined end state: the run completes, and the app shows the
        // controller's end state, not the state the run started from.
        final live = await connectApp(program: _stateChangingProgram);
        await live.awaitReady();
        live.stack.bloc.add(const ProgramExecutionStartRequested());
        await until(
          () => switch (live.execution) {
            ProgramExecutionRunning(:final currentLineIndex?) =>
              currentLineIndex >= _stateChangingDwellLine,
            _ => false,
          },
          _runTimeout,
          'the run to reach its dwell',
        );
        for (final command in const [
          FeedOverrideCommand(OverrideAdjustment.coarseIncrease),
          RapidOverrideCommand(OverrideAdjustment.half),
          SpindleOverrideCommand(OverrideAdjustment.coarseDecrease),
        ]) {
          await live.repository.sendCommand(command);
        }
        await until(
          () => live.runEnd is ProgramExecutionCompleted,
          _runTimeout,
          'the run to complete; it ended ${live.runEnd.runtimeType}',
        );

        expect(await compareAfterDisconnect(live), isEmpty);
      },
    );
  });

  group('status reports and queries during a run', () {
    benchTest(
      'console queries during a run are answered to the console',
      () async {
        // Defined end state: the run completes with every line acknowledged
        // and no error of its own, and each query is answered to the
        // console. grblHAL refuses `$$` while it runs a program (error:8),
        // so that query's answer is the dump or the refusal, whichever
        // state the controller was in when it read the line.
        final live = await connectApp(program: _squareProgram);
        final errorMark = live.errors.length;
        await live.startAndFeed(5, firstMoveLine: _squareFirstMove);
        final consoleMark = live.consoleMessages.length;

        final sent = <String, bool>{};
        for (final query in const [r'$G', r'$#', r'$$']) {
          sent[query] = await live.console.sendCommand(query);
        }
        await until(
          () => live.runEnd is ProgramExecutionCompleted,
          _runTimeout,
          'the run to complete; it ended ${live.runEnd.runtimeType}',
        );
        await Future<void>.delayed(_settle);

        final replies = live.consoleMessages
            .skip(consoleMark)
            .where((m) => !m.isOutgoing)
            .map((m) => m.value)
            .toList();
        print('Console replies to the queries: $replies');
        expect(sent.values, everyElement(isTrue), reason: '$sent');
        expect(
          live.errors.skip(errorMark).map((e) => e.errorCode),
          everyElement(_notIdleError),
          reason: 'console replies: $replies',
        );
        expect(
          (live.runEnd! as ProgramExecutionCompleted).streamingErrors,
          isEmpty,
          reason: 'the refusal is the console\'s, not the run\'s',
        );
        expect(
          replies.any((r) => r.startsWith('[GC:')),
          isTrue,
          reason: '$replies',
        );
        expect(
          replies.any((r) => r.startsWith('[G54:')),
          isTrue,
          reason: '$replies',
        );
        expect(
          replies.any(
            (r) =>
                r.startsWith('\$$_idleDelaySetting=') ||
                // The console adds the controller's description when it
                // has read the error catalogue.
                r == 'error:$_notIdleError' ||
                r.startsWith('error:$_notIdleError:'),
          ),
          isTrue,
          reason: '$replies',
        );
      },
    );
  });

  group('a line the controller refuses during a run', () {
    benchTest('ends the run in error at that line, resets the controller, '
        'and runs none of the lines after it', () async {
      // Defined end state: the run ends in error at the refused line, the
      // app sends one soft reset, the controller restarts, and the moves
      // after the refused line never run, so the work position is where
      // the run started.
      final live = await connectApp(program: _refusedLineProgram);
      await live.awaitReady();
      await Future<void>.delayed(_statusCycles);
      final before = _Shown.of(live).workPosition;
      final startMark = live.written.length;
      final restartMark = live.restarts;
      live.stack.bloc.add(const ProgramExecutionStartRequested());
      await until(
        () => live.runEnd is ProgramExecutionError,
        _stateTimeout,
        'the run to end in error; it ended ${live.runEnd.runtimeType}',
      );
      await until(
        () => live.restarts > restartMark,
        _stateTimeout,
        'the controller to restart after the reset',
      );
      await until(
        () => live.lifecycle.activityState is ActivityIdle,
        _stateTimeout,
        'the machine to be idle',
      );
      await Future<void>.delayed(_statusCycles);

      print(
        'Refused line during the run: errors ${live.errors}, written '
        '${live.written.skip(startMark).toList()}, status '
        '${live.lastStatusReport}',
      );
      expect(
        (live.runEnd! as ProgramExecutionError).lineReached,
        _refusedLineIndex,
      );
      expect(
        live.written.skip(startMark).where((f) => f == _softResetFrame),
        hasLength(1),
      );
      expect(_Shown.of(live).workPosition, before);
      expect(live.lifecycle.safetyState, isA<SafetyOk>());
    });
  });

  group('a reply the controller discards', () {
    // grblHAL sim gap: the sim reads the jog before the cancel.
    benchTest('a jog line cancelled before it is read is recovered', () async {
      // grblHAL's jog cancel empties the receive buffer, so a line that
      // arrived with the cancel is dropped unanswered. Defined end state:
      // the record proves the reply lost, the jog ends, and a later query
      // is answered to the console.
      final live = await connectApp();
      await live.awaitReady();
      final errorMark = live.errors.length;
      final jogMark = live.written.length;
      final jog = live.repository.sendCommand(
        DiscreteJogCommand(
          axis: Axis.x,
          distance: -0.5,
          feedRate: FeedRate.mmPerMin(_feedMmPerMin.toDouble()),
        ),
      );
      await live.repository.sendCommand(const JogCancelCommand());
      expect(await jog, isTrue);

      final recovered = await within(
        () => !live.linkMotion.jogInMotion,
        _stateTimeout,
      );
      expect(recovered, isTrue, reason: 'the jog shows ended');
      // The record proves a lost reply with a parser-state query of its
      // own, so one on the wire shows the reply was lost and recovered.
      final sinceJog = live.written
          .skip(jogMark)
          .where((f) => f != '0x80')
          .map((f) => f.trim())
          .toList();
      expect(
        sinceJog,
        contains(r'$G'),
        reason: 'wire after the jog: $sinceJog',
      );

      final mark = live.consoleMessages.length;
      expect(await live.console.sendCommand(r'$G'), isTrue);
      await until(
        () => live.consoleMessages
            .skip(mark)
            .any((m) => !m.isOutgoing && m.value.startsWith('[GC:')),
        _stateTimeout,
        'the query to be answered to the console',
      );
      expect(live.errors.skip(errorMark), isEmpty);
    }, tags: grblHalSimGap);
  });
}

/// What the app shows of the controller's state at one moment, copied so
/// it can be compared after the app has let go of the controller.
class _Shown {
  _Shown.of(LiveApp app)
    : workPosition = _coordinatesOf(app, (c) => c.workPosition),
      workOffset = _coordinatesOf(app, (c) => c.workCoordinateOffsets),
      system = switch (app.coordinates.state) {
        MachineCoordinatesUpdated(:final workCoordinateSystem) =>
          workCoordinateSystem?.systemNumber,
        _ => null,
      },
      fixtureTable = {
        for (final MapEntry(:key, :value)
            in app.fixtureTable.state.slots.entries)
          key: _listOf(value.offset),
      },
      codes = app.activeCodes?.activeCodes,
      overrides = switch (app.performance.state) {
        MachinePerformanceUpdated(:final overrides?) => [
          overrides.feedOverride,
          overrides.rapidsOverride,
          overrides.spindleOverride,
        ],
        _ => null,
      },
      settings = {
        for (final MapEntry(:key, :value)
            in app.configuration.currentConfiguration?.settings.entries ??
                const <MapEntry<int, ConfigurationEntry>>[])
          key: value.value,
      };

  final List<double>? workPosition;
  final List<double>? workOffset;
  final int? system;
  final Map<int, List<double>?> fixtureTable;
  final ActiveCodes? codes;
  final List<int>? overrides;
  final Map<int, String> settings;

  static List<double>? _listOf(Point? p) => p == null ? null : [p.x, p.y, p.z];

  static List<double>? _coordinatesOf(
    LiveApp app,
    Point? Function(MachineCoordinatesUpdated) field,
  ) => switch (app.coordinates.state) {
    final MachineCoordinatesUpdated c => _listOf(field(c)),
    _ => null,
  };
}
