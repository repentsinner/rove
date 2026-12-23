@Tags(['linuxcnc-sim'])
library;

import 'dart:async';
import 'dart:convert';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart' as lcnc;
import 'package:rove_domain/rove_domain.dart';
import 'package:gcode_core/gcode_core.dart'
    show Axis, FeedRate, millimetreUnits;
import 'package:rove_backend_linuxcnc/src/linuxcnc_command_translator.dart';
import 'package:test/test.dart';

import '../utils/session_trace.dart';
import 'linuxcnc_sim_fixture.dart';

const _programName = 'trace_square.ngc';

/// How far the square travels from its start, per axis. The sim homes to
/// the positive end of travel, so negative moves of this size stay inside
/// its envelope.
const int _squareSideMm = 5;

/// A small square in relative moves that ends where it started.
const String _program =
    'G21\n'
    'G91\n'
    '(square)\n'
    'G1 X-$_squareSideMm F600\n'
    'G1 Y-$_squareSideMm\n'
    'G1 X$_squareSideMm\n'
    'G1 Y$_squareSideMm\n'
    'G90\n'
    'M2\n';

const Duration _pollInterval = Duration(milliseconds: 150);
const Duration _stepTimeout = Duration(seconds: 20);
const Duration _runTimeout = Duration(seconds: 60);

/// @spec §spec:linuxcnc-program-execution — a controller-paced run on the
/// LinuxCNC sim: Rove uploads a program, asks the controller to open and
/// run it, and observes the run from status alone. The interpreter read
/// frontier reaches the program's last line before the controller returns
/// to idle, which is the fact the completion rule depends on.
void main() {
  final sim = LinuxCncSimFixture();
  setUpAll(LinuxCncSimFixture.registerFallbacks);
  setUp(sim.setUp);
  tearDown(sim.tearDown);

  test('runs an uploaded program to its end', () async {
    await sim.connect();

    // Bring the machine up. Homing an already-homed sim is harmless.
    await sim.sendCommand('estop_reset');
    await sim.sendCommand('machine_on');
    await sim.sendCommand('home', args: {'joint': -1});
    await sim.pollUntil<StatusUpdate>(
      (s) => s.isHomed == true && s.activityState is ActivityIdle,
      interval: _pollInterval,
      timeout: _stepTimeout,
    );

    final controllerPath = await LinuxCncSimFixture.upload(
      _programName,
      _program,
    );

    // Records what the controller sends, for the replay test. Recording
    // starts after the handshake, so the trace carries no controller
    // identity, and before the run, so it holds the position the machine
    // started from.
    final recorder = SessionTraceRecorder(
      backend: ControllerBackend.linuxCnc.name,
      program: _program,
    );
    final traceSub = sim.protocol.messageStream.listen(recorder.message);

    await sim.sendCommand('program_open', args: {'path': controllerPath});
    await sim.pollUntil<LoadedProgramUpdate>(
      (p) => p.path == controllerPath,
      interval: _pollInterval,
      timeout: _stepTimeout,
    );

    recorder.mark(runStartMark);

    final programLines = _program.split('\n');
    int? frontier;
    void advanceFrontier() {
      for (final update in sim.updates.whereType<InterpreterReadLineUpdate>()) {
        frontier =
            ProgramExecutionPolicy.advancedReadFrontier(
              current: frontier,
              reportedReadLine: update.readLine,
            ) ??
            frontier;
      }
    }

    await sim.sendCommand('auto', args: {'mode': 'run'});

    // The run is confirmed once the controller is seen executing, and is
    // over when it returns to idle after that.
    var sawExecuting = false;
    final deadline = DateTime.now().add(_runTimeout);
    while (true) {
      if (DateTime.now().isAfter(deadline)) {
        fail('Run did not finish within $_runTimeout');
      }
      await sim.pollStatus();
      advanceFrontier();
      final status = sim.updates.whereType<StatusUpdate>().lastOrNull;
      if (status == null) continue;
      if (status.activityState is! ActivityIdle) {
        sawExecuting = true;
      } else if (sawExecuting) {
        break;
      }
    }

    // At Idle the controller reports no read line, and the app receives
    // that as none. The run's frontier stays where it got, which the
    // completion check below reads.
    expect(
      sim.updates.whereType<InterpreterReadLineUpdate>().last.readLine,
      isNull,
    );

    recorder.mark(runEndMark);
    await traceSub.cancel();

    expect(sawExecuting, isTrue);
    expect(
      ProgramExecutionPolicy.readFrontierReachedEnd(frontier, programLines),
      isTrue,
      reason:
          'read frontier $frontier, last line '
          '${ProgramExecutionPolicy.lastProgramLineIndex(programLines)}',
    );

    recorder.writeIfRequested('linuxcnc_square');
  });

  /// @spec §spec:linuxcnc-backend — what the app sends moves the machine
  /// the millimetres it asked for, whatever units the interpreter is in.
  test('moves the distances the app sends', () async {
    const translator = LinuxCncCommandTranslator();
    const moveMm = 2.0;
    const jogMm = 1.0;
    const tolerance = 1e-3;

    await sim.connect();
    await sim.sendCommand('estop_reset');
    await sim.sendCommand('machine_on');
    await sim.sendCommand('home', args: {'joint': -1});
    await sim.pollUntil<StatusUpdate>(
      (s) => s.isHomed == true && s.activityState is ActivityIdle,
      interval: _pollInterval,
      timeout: _stepTimeout,
    );

    // The units the controller reports, read as the message plane reads them.
    final snapshots = <lcnc.StatusSnapshot>[];
    final sub = sim.protocol.messageStream.listen((raw) {
      if (lcnc.LinuxCncMessageParser.parse(raw)
          case final lcnc.StatusSnapshot f) {
        snapshots.add(f);
      }
    });
    addTearDown(sub.cancel);
    final start = await sim.pollUntil<CoordinateUpdate>(
      (u) => u.machinePosition != null,
    );
    final context = TranslationContext(
      millimetresPerMachineUnit: snapshots.last.stat.millimetresPerMachineUnit,
    );
    final x0 = start.machinePosition!.x;

    /// Machine X once the move has reached [target] and the machine has
    /// come to rest: a move that overshoots passes through the target, so
    /// the position is read again at rest.
    Future<double> settledXAfterReaching(double target) async {
      await sim.pollUntil<CoordinateUpdate>(
        (u) => (u.machinePosition!.x - target).abs() < tolerance,
        interval: _pollInterval,
        timeout: _stepTimeout,
      );
      await sim.pollUntil<StatusUpdate>(
        (s) => s.activityState is ActivityIdle,
        interval: _pollInterval,
        timeout: _stepTimeout,
      );
      final at = await sim.pollUntil<CoordinateUpdate>(
        (u) => u.machinePosition != null,
      );
      return at.machinePosition!.x;
    }

    void send(MachineCommand command) => sim.transport.sendMessage(
      (translator.translate(command, context)! as TextWireCommand).text,
    );

    // An operator leaves the interpreter in inches; the app's line still
    // moves millimetres, because the generator names G21 on it
    // (§spec:motionplan-hierarchy) and the translator sends it as written.
    await sim.sendCommand('mdi', args: {'command': 'G20'});
    send(SystemCommand('$millimetreUnits G53 G0 X${x0 - moveMm}'));
    expect(
      await settledXAfterReaching(x0 - moveMm),
      closeTo(x0 - moveMm, tolerance),
    );

    send(
      DiscreteJogCommand(
        axis: Axis.x,
        distance: -jogMm,
        feedRate: FeedRate.mmPerMin(600),
      ),
    );
    expect(
      await settledXAfterReaching(x0 - moveMm - jogMm),
      closeTo(x0 - moveMm - jogMm, tolerance),
    );
  });
}
