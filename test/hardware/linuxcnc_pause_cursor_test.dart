@Tags(['linuxcnc-sim'])
library;

import 'dart:convert';

import 'package:gcode_core/gcode_core.dart' show GCodeParser;
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

import 'linuxcnc_sim_fixture.dart';

/// A rapid, then a program pause. The sim homes to the positive end of
/// travel, so the relative move stays inside its envelope.
const String _pauseProgram =
    'G21\n'
    'G91\n'
    'G0 X-5\n'
    'M0\n'
    'G0 X5\n'
    'G90\n'
    'M2\n';

/// The 1-based line of the rapid before the pause, and the 0-based index
/// of the pause.
const int _rapidLine = 3;
const int _pauseLineIndex = 3;

/// A rapid, then a manual tool change to a tool in the sim's table.
const String _toolChangeProgram =
    'G21\n'
    'G91\n'
    'G0 X-5\n'
    'T2 M6\n'
    'G0 X5\n'
    'G90\n'
    'M2\n';

/// The 0-based index of the tool change.
const int _toolChangeLineIndex = 3;

/// One slow feed move, long enough to pause partway along it.
const String _slowMoveProgram =
    'G21\n'
    'G91\n'
    'G1 X-20 F60\n'
    'M0\n'
    'G90\n'
    'M2\n';

/// The 1-based line of the slow move.
const int _slowMoveLine = 3;

const Duration _pollInterval = Duration(milliseconds: 150);
const Duration _stepTimeout = Duration(seconds: 20);

/// @spec §spec:linuxcnc-program-execution — the cursor at a program pause
/// on the LinuxCNC sim: the controller holds `motion_line` on the move
/// before an `M0` and reports a hold with motion drained, which the
/// program counter's held-line search moves onto the `M0`
/// (§spec:program-execution). A pending tool change holds the same way
/// and lands on its `M6`. A pause mid-move reports no hold.
void main() {
  final sim = LinuxCncSimFixture();
  setUpAll(LinuxCncSimFixture.registerFallbacks);
  setUp(sim.setUp);
  tearDown(sim.tearDown);

  /// Brings the machine up, then uploads, opens, and runs [program].
  Future<void> run(String name, String program) async {
    await sim.connect();
    // Homing an already-homed sim is harmless.
    await sim.sendCommand('estop_reset');
    await sim.sendCommand('machine_on');
    await sim.sendCommand('home', args: {'joint': -1});
    await sim.pollUntil<StatusUpdate>(
      (s) => s.isHomed == true && s.activityState is ActivityIdle,
      interval: _pollInterval,
      timeout: _stepTimeout,
    );

    final path = await LinuxCncSimFixture.upload(name, program);

    await sim.sendCommand('program_open', args: {'path': path});
    await sim.pollUntil<LoadedProgramUpdate>(
      (p) => p.path == path,
      interval: _pollInterval,
      timeout: _stepTimeout,
    );
    await sim.sendCommand('auto', args: {'mode': 'run'});
  }

  test('a hold at an M0 after a rapid lands the cursor on the M0', () async {
    await run('pause_cursor.ngc', _pauseProgram);

    final held = await sim.pollUntil<LineNumberUpdate>(
      (u) => u.held,
      interval: _pollInterval,
      timeout: _stepTimeout,
    );
    expect(held.lineNumber, _rapidLine);

    final lines = _pauseProgram.split('\n');
    final motionIndex = motionIndexByFileLine(
      GCodeParser().parseString(_pauseProgram),
      lines.length,
    );
    expect(
      ProgramExecutionPolicy.heldLineIndex(
        motionLineIndex: held.lineNumber! - 1,
        programLines: lines,
        motionIndexByFileLine: motionIndex.byFileLine,
      ),
      _pauseLineIndex,
    );

    await sim.sendCommand('abort');
  });

  test(
    'a pending tool change after a rapid lands the cursor on the M6',
    () async {
      await run('tool_change_cursor.ngc', _toolChangeProgram);

      final held = await sim.pollUntil<LineNumberUpdate>(
        (u) => u.held,
        interval: _pollInterval,
        timeout: _stepTimeout,
      );
      expect(held.lineNumber, _rapidLine);
      expect(
        sim.updates.whereType<StatusUpdate>().last.activityState,
        isA<ActivityToolChanging>(),
      );

      final lines = _toolChangeProgram.split('\n');
      final motionIndex = motionIndexByFileLine(
        GCodeParser().parseString(_toolChangeProgram),
        lines.length,
      );
      expect(
        ProgramExecutionPolicy.heldLineIndex(
          motionLineIndex: held.lineNumber! - 1,
          programLines: lines,
          motionIndexByFileLine: motionIndex.byFileLine,
        ),
        _toolChangeLineIndex,
      );

      // Confirming the change releases the hold and the program runs on.
      await sim.sendCommand('tool_changed');
      await sim.pollUntil<LineNumberUpdate>(
        (u) => !u.held && (u.lineNumber ?? 0) > _rapidLine,
        interval: _pollInterval,
        timeout: _stepTimeout,
      );

      await sim.sendCommand('abort');
    },
  );

  test('a pause mid-move reports no hold', () async {
    await run('pause_mid_move.ngc', _slowMoveProgram);

    await sim.pollUntil<LineNumberUpdate>(
      (u) => u.lineNumber == _slowMoveLine,
      interval: _pollInterval,
      timeout: _stepTimeout,
    );
    await sim.sendCommand('auto', args: {'mode': 'pause'});
    await sim.pollUntil<StatusUpdate>(
      (s) => s.activityState is ActivityHolding,
      interval: _pollInterval,
      timeout: _stepTimeout,
    );
    await sim.pollStatus();

    final line = sim.updates.whereType<LineNumberUpdate>().last;
    expect(line.lineNumber, _slowMoveLine);
    expect(line.held, isFalse);

    await sim.sendCommand('abort');
  });
}

/// Longer than a paused feed move at 60 mm/min takes to come to rest.
const Duration _settle = Duration(seconds: 2);
