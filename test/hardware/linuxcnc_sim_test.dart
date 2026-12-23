@Tags(['linuxcnc-sim'])
library;

import 'dart:io';

import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    hide Result, MachineConfiguration;
import 'package:test/test.dart';

import 'linuxcnc_sim_fixture.dart';

/// @spec §spec:first-vertical-slice — live verification against the §spec:sim-development-loop dev-mode sim
/// (YYXZ, 4 joints / 3 axes): the real Dart stack
/// (transport → probe → session framer and handshake →
/// backend parser/adapters) connects by address with no
/// controller-type input, and envelope, live position, and machine
/// state flow end to end — including SafetyEStop distinct from alarm
/// and machine-level homed after homing.
///
/// Boot the sim first: `tools/linuxcnc-sim.sh`. The test homes the
/// machine and asserts it starts unhomed, so it needs a freshly booted
/// sim: restart the sim between runs.
void main() {
  final sim = LinuxCncSimFixture();
  setUpAll(LinuxCncSimFixture.registerFallbacks);
  setUp(sim.setUp);
  tearDown(sim.tearDown);

  test('connect, e-stop distinction, envelope, position, homing', () async {
    // 1. Connect by address with no controller-type input (§spec:backend-detection).
    final connected = await sim.connect();

    expect(connected.backend, ControllerBackend.linuxCnc);
    expect(connected.deviceInfo, contains('LinuxCNC'));

    // 2. E-stop presents as SafetyEStop, distinct from alarm (§spec:machine-state-abstraction).
    await sim.sendCommand('estop');
    final estopStatus = await sim.pollUntil<StatusUpdate>(
      (u) => u.safetyState is SafetyEStop,
    );
    expect(estopStatus.safetyState, isNot(isA<SafetyAlarm>()));
    expect(
      estopStatus.isHomed,
      isFalse,
      reason:
          'The sim is already homed. An earlier run of this test homes '
          'it, so restart the sim (tools/linuxcnc-sim.sh) before '
          'running again.',
    );

    // 3. Envelope from per-axis limits — the reference machine's shape.
    final config = await sim.pollUntil<ConfigurationUpdate>((_) => true);
    expect(config.configuration.hasWorkEnvelope, isTrue);
    expect(config.configuration.xMaxTravel, 1235.0);
    expect(config.configuration.yMaxTravel, 1235.0);
    expect(config.configuration.zMaxTravel, 150.0);

    // The envelope is the soft-limit range the sim's INI configures, not
    // a range placed from the span (§spec:work-envelope-protection).
    final limits = _simAxisLimits();
    final envelope = WorkEnvelope.fromConfiguration(config.configuration)!;
    expect((
      envelope.bounds.minBounds.x,
      envelope.bounds.maxBounds.x,
    ), limits['X']);
    expect((
      envelope.bounds.minBounds.y,
      envelope.bounds.maxBounds.y,
    ), limits['Y']);
    expect((
      envelope.bounds.minBounds.z,
      envelope.bounds.maxBounds.z,
    ), limits['Z']);

    // 4. Live machine position with active WCS.
    final coords = await sim.pollUntil<CoordinateUpdate>(
      (u) => u.machinePosition != null,
    );
    expect(coords.workPosition, isNotNull);
    expect(coords.workCoordinateSystem, isNotNull);

    // 5. A freshly booted sim has no program open and no line active. The
    //    app receives that as an explicit none on every snapshot, so a
    //    program or cursor the controller drops clears
    //    (§spec:linuxcnc-program-execution).
    await sim.pollStatus();
    expect(sim.updates.whereType<LoadedProgramUpdate>().single.path, isEmpty);
    expect(sim.updates.whereType<LineNumberUpdate>().single.lineNumber, isNull);
    expect(
      sim.updates.whereType<InterpreterReadLineUpdate>().single.readLine,
      isNull,
    );

    // 6. Homed appears after homing — machine-level over all four
    //    joints (gantry squaring sequence runs in sim, §spec:sim-development-loop).
    await sim.sendCommand('estop_reset');
    await sim.sendCommand('machine_on');
    await sim.sendCommand('home', args: {'joint': -1});
    final homedStatus = await sim.pollUntil<StatusUpdate>(
      (u) => u.isHomed == true,
    );
    expect(homedStatus.safetyState, isA<SafetyOk>());
  });
}

/// The INI the sim boots from, relative to the repository root that
/// `flutter test` runs in.
const _simMachineIni = 'bridge/linuxcnc_ws/conformance_ci/sim_machine.inc';

/// Returns each `[AXIS_n]` section's `MIN_LIMIT`..`MAX_LIMIT` from the
/// sim's INI, keyed by axis letter. The sim's linear units are
/// millimetres, so the values compare with the envelope unscaled.
Map<String, (double, double)> _simAxisLimits() {
  final section = RegExp(r'^\[AXIS_(\w)\]$');
  final entry = RegExp(r'^(MIN_LIMIT|MAX_LIMIT)\s*=\s*(\S+)$');
  final mins = <String, double>{};
  final maxes = <String, double>{};
  String? axis;
  for (final line in File(_simMachineIni).readAsLinesSync()) {
    final trimmed = line.trim();
    if (trimmed.startsWith('[')) {
      axis = section.firstMatch(trimmed)?.group(1);
      continue;
    }
    final match = entry.firstMatch(trimmed);
    if (axis == null || match == null) continue;
    final value = double.parse(match.group(2)!);
    (match.group(1) == 'MIN_LIMIT' ? mins : maxes)[axis] = value;
  }
  return {for (final a in mins.keys) a: (mins[a]!, maxes[a]!)};
}
