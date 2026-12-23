import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart' as domain;
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart' as lcnc;

import 'linuxcnc_home_request.dart';

/// LinuxCNC implementation of [BackendCommandTranslator] (§spec:backend-seam seam,
/// peer of [GrblCommandTranslator]).
///
/// Status polling, jog, Home-All, machine-power (§spec:machine-enable-power-control),
/// program execution (§spec:linuxcnc-program-execution), work-offset
/// (§spec:work-coordinate-control), overrides (§spec:linuxcnc-display-supplant),
/// and operator MDI console send (§spec:mdi-console) are translated. The
/// rest are declared in [unsupportedCommands], and the capability sets the
/// LinuxCNC state adapter emits gate those features off, so untranslatable
/// commands are not reachable from the UI.
///
/// **MDI console mapping** (§spec:mdi-console): the console's raw operator
/// line crosses the seam as a [domain.SystemCommand] and routes to the bridge
/// `mdi` frame — peer of the work-offset commands, which take the same path.
/// The line goes in verbatim: no $-guard, no syntax inspection (grbl owns $).
/// A grbl $-command typed at a LinuxCNC machine becomes an MDI frame the
/// interpreter rejects, surfacing in the console via the error channel.
///
/// **Program mapping** (§spec:linuxcnc-program-execution): the typed program commands become the
/// bridge's `program_open` (with the controller path), `auto` (run / pause
/// / resume), and `abort` (stop / interpreter reset) frames. LinuxCNC owns
/// and paces the program; Rove opens it and observes.
///
/// **Machine-power mapping** (§spec:machine-enable-power-control): the typed EStopReset / MachineOn /
/// MachineOff commands become the bridge's existing `estop_reset` /
/// `machine_on` / `machine_off` command frames (no args). The bridge owns
/// the task-state machine; single-gesture Enable sequencing lives in the
/// Dart MachinePowerService, not here.
///
/// **Jog mapping** (§spec:linuxcnc-jog-control): typed jog commands become native LinuxCNC
/// axis-jog frames — discrete → `JOG_INCREMENT`, continuous →
/// `JOG_CONTINUOUS` (LinuxCNC's own continuous primitive, not grbl's
/// edge-distance emulation), cancel → `JOG_STOP`. The bridge issues one
/// `command.jog` per axis. Velocity-unit translation lives here: Rove's
/// mm/min becomes LinuxCNC's machine-units/sec, and the sign of the
/// velocity carries jog direction (LinuxCNC convention).
final class LinuxCncCommandTranslator implements BackendCommandTranslator {
  const LinuxCncCommandTranslator();

  /// LinuxCNC has no feed-hold, cycle-start, reset, door, or unlock
  /// primitive apart from its program and machine-power commands, and it
  /// reports its configuration in status snapshots instead of answering
  /// settings queries. The offsets query is the one query it answers, from
  /// the bridge's stored parameters.
  @override
  Set<Type> get unsupportedCommands => const {
    domain.FeedHoldCommand,
    domain.CycleStartCommand,
    domain.SoftResetCommand,
    domain.SafetyDoorCommand,
    domain.CompleteReportCommand,
    domain.UnlockCommand,
    domain.SettingsRequestCommand,
    domain.BuildInfoRequestCommand,
    domain.ParserStateRequestCommand,
    domain.CheckModeToggleCommand,
    domain.SettingUpdateCommand,
    domain.SettingQueryCommand,
    domain.ExtensionSettingsRequestCommand,
  };

  /// Sub-threshold axis magnitude (mm) below which a continuous-jog
  /// axis is omitted — matches the grbl translator's threshold so a
  /// near-zero component never produces a spurious axis frame.
  static const double _axisThreshold = 0.0001;

  @override
  BackendWireCommand? translate(
    domain.MachineCommand command, [
    TranslationContext context = const TranslationContext(),
  ]) {
    final frame = toBridgeRequest(command, context);
    return frame == null ? null : TextWireCommand(frame);
  }

  /// Translate a domain command to a bridge request frame string, or
  /// null for the commands in [unsupportedCommands], for an override
  /// that carries no target percent, and for a jog while [context] holds
  /// no controller units.
  static String? toBridgeRequest(
    domain.MachineCommand command,
    TranslationContext context,
  ) => switch (command) {
    domain.StatusRequestCommand() => lcnc.BridgeRequests.status(
      pinnedNames: command.pinnedHalNames,
    ),
    // A jog carries a distance and a rate in machine units, so it waits
    // until the controller has reported which units those are.
    domain.DiscreteJogCommand() => switch (context.millimetresPerMachineUnit) {
      final mmPerUnit? => _discreteJog(command, mmPerUnit),
      null => null,
    },
    domain.ContinuousJogCommand() =>
      switch (context.millimetresPerMachineUnit) {
        final mmPerUnit? => _continuousJog(command, mmPerUnit),
        null => null,
      },
    domain.JogCancelCommand() => _jogStop(),
    // The stored offsets and positions (§spec:linuxcnc-backend): the status
    // snapshot carries the active work offset alone, so the offsets query
    // asks the bridge for every work offset and the stored G28 and G30.
    domain.FixtureOffsetsRequestCommand() => lcnc.BridgeRequests.parameters(),
    domain.HomingCommand(:final attempt) => _homeAll(attempt),
    domain.EStopResetCommand() => lcnc.BridgeRequests.command('estop_reset'),
    domain.MachineOnCommand() => lcnc.BridgeRequests.command('machine_on'),
    domain.MachineOffCommand() => lcnc.BridgeRequests.command('machine_off'),
    // Limit-override recovery (§spec:linuxcnc-display-supplant): clears the
    // soft-limit inhibit for one jog off a tripped limit. The bridge
    // re-asserts MODE_MANUAL before dispatch.
    domain.OverrideLimitsCommand() => lcnc.BridgeRequests.command(
      'override_limits',
    ),
    // M6 tool-change acknowledgement (§spec:linuxcnc-display-supplant): the
    // interpreter owns M6 and the bridge only completes the io handshake,
    // so confirming maps to the `tool_changed` frame that drives the HAL
    // acknowledgement — not a program resume.
    domain.ToolChangedCommand() => lcnc.BridgeRequests.command('tool_changed'),
    // Manual spindle and coolant (§spec:linuxcnc-display-supplant): the bridge
    // re-asserts MODE_MANUAL before dispatch.
    domain.ManualSpindleCommand() => _spindle(command),
    domain.CoolantCommand(:final channel, :final on) =>
      lcnc.BridgeRequests.command(
        channel == domain.CoolantChannel.flood ? 'flood' : 'mist',
        args: {'on': on},
      ),
    domain.ProgramOpenCommand(:final path) => lcnc.BridgeRequests.command(
      'program_open',
      args: {'path': path},
    ),
    domain.ProgramRunCommand(:final fromLine) => lcnc.BridgeRequests.command(
      'auto',
      args: {'mode': 'run', 'line': ?fromLine},
    ),
    domain.ProgramPauseCommand() => lcnc.BridgeRequests.command(
      'auto',
      args: {'mode': 'pause'},
    ),
    domain.ProgramResumeCommand() => lcnc.BridgeRequests.command(
      'auto',
      args: {'mode': 'resume'},
    ),
    // Stop and interpreter-reset both map to the bridge `abort` frame:
    // LinuxCNC's task abort halts the running program and resets the
    // interpreter to a clean state (§spec:linuxcnc-program-execution).
    domain.ProgramStopCommand() ||
    domain.InterpreterResetCommand() => lcnc.BridgeRequests.command('abort'),
    // Work-offset commands (§spec:work-coordinate-control): LinuxCNC sets
    // work offsets by executing the RS274 G-code through its interpreter,
    // so the typed commands route to the bridge `mdi` frame. The bridge
    // re-asserts MODE_MDI before dispatch (§spec:bridge-daemon).
    domain.SetWorkZeroCommand() => _mdi(WorkOffsetGcode.setWorkZero(command)),
    domain.SelectWorkCoordinateSystemCommand() => _mdi(
      WorkOffsetGcode.selectWcs(command),
    ),
    // A SystemCommand line goes in verbatim, whether the operator typed it
    // at the console (§spec:mdi-console) or the app generated it: no
    // $-guard, no syntax inspection (grbl owns $). A grbl $-command typed
    // here becomes an MDI frame the interpreter rejects, and the rejection
    // surfaces via the error channel → neutral console stream.
    //
    // A generated line that carries a length already names G21
    // (§spec:motionplan-hierarchy). Adding another would put two words
    // from the units modal group on one line, which the interpreter
    // rejects whole.
    domain.SystemCommand(:final command) => _mdi(command),
    // Override setters (§spec:linuxcnc-display-supplant): LinuxCNC's
    // `c.feedrate`/`rapidrate`/`spindleoverride` take an absolute scale
    // (1.0 = 100%), so the bridge command carries the resolved target
    // percent the OverrideService computed from the reported current value.
    // grblHAL steps its own register from the relative adjustment instead.
    domain.FeedOverrideCommand(:final targetPercent?) => _override(
      'feed_override',
      targetPercent,
    ),
    domain.RapidOverrideCommand(:final targetPercent?) => _override(
      'rapid_override',
      targetPercent,
    ),
    domain.SpindleOverrideCommand(:final targetPercent?) => _override(
      'spindle_override',
      targetPercent,
    ),
    // An override with no resolved target has no absolute scale to send.
    domain.FeedOverrideCommand() ||
    domain.RapidOverrideCommand() ||
    domain.SpindleOverrideCommand() => null,
    domain.FeedHoldCommand() ||
    domain.CycleStartCommand() ||
    domain.SoftResetCommand() ||
    domain.SafetyDoorCommand() ||
    domain.CompleteReportCommand() ||
    domain.UnlockCommand() ||
    domain.SettingsRequestCommand() ||
    domain.BuildInfoRequestCommand() ||
    domain.ParserStateRequestCommand() ||
    domain.CheckModeToggleCommand() ||
    domain.SettingUpdateCommand() ||
    domain.SettingQueryCommand() ||
    domain.ExtensionSettingsRequestCommand() => null,
  };

  /// Build an override-setter frame from a target percent. The bridge
  /// command takes an absolute scale where 1.0 = 100%
  /// (§spec:linuxcnc-display-supplant).
  static String _override(String name, int targetPercent) =>
      lcnc.BridgeRequests.command(name, args: {'scale': targetPercent / 100.0});

  /// Build a manual spindle frame. Direction is the native EMC value
  /// (clockwise 1, counter-clockwise -1, off 0); RPM is carried only when
  /// starting, so an off command omits speed and `c.spindle` defaults it
  /// (§spec:linuxcnc-display-supplant).
  static String _spindle(domain.ManualSpindleCommand cmd) {
    final direction = switch (cmd.direction) {
      domain.SpindleDirection.clockwise => 1,
      domain.SpindleDirection.counterClockwise => -1,
      domain.SpindleDirection.off => 0,
    };
    return lcnc.BridgeRequests.command(
      'spindle',
      args: {'direction': direction, 'speed': ?cmd.rpm},
    );
  }

  /// Wrap an RS274 G-code line in a bridge `mdi` frame
  /// (§spec:work-coordinate-control). The bridge executes it in MODE_MDI,
  /// which it re-asserts before dispatch.
  static String _mdi(String gcode) =>
      lcnc.BridgeRequests.command('mdi', args: {'command': gcode});

  /// Home-All: home every joint. The bridge `home` dispatcher reads
  /// `joint: -1` as "all joints" (§spec:linuxcnc-jog-control); the sim homes them with
  /// `NO_FORCE_HOMING`. This is the typed homing path that replaces the
  /// leaked grbl `$H` string the shared use case emitted (§spec:residual-grblhal-leakage).
  ///
  /// An [attempt]'s home carries its key, which the bridge echoes when the
  /// command completes (§spec:homing).
  static String _homeAll(int? attempt) => lcnc.BridgeRequests.command(
    'home',
    args: {'joint': -1},
    requestId: attempt == null ? null : LinuxCncHomeRequest.idFor(attempt),
  );

  static const double _secondsPerMinute = 60.0;

  /// mm/min → machine-units/sec (LinuxCNC's jog velocity unit), with
  /// [mmPerUnit] millimetres per machine unit.
  static double _mmPerMinToUnitsPerSec(double mmPerMin, double mmPerUnit) =>
      mmPerMin / _secondsPerMinute / mmPerUnit;

  /// Apply [distance]'s sign to [speed] — LinuxCNC's jog convention is
  /// that the velocity sign carries direction (§spec:linuxcnc-jog-control).
  static double _directedSpeed(double speed, double distance) =>
      distance.isNegative ? -speed : speed;

  /// Discrete jog: one axis, signed distance, fixed feed. Velocity sign
  /// carries direction; increment is the positive magnitude (§spec:linuxcnc-jog-control).
  static String _discreteJog(domain.DiscreteJogCommand cmd, double mmPerUnit) {
    final speed = _mmPerMinToUnitsPerSec(cmd.feedRate.mmPerMin, mmPerUnit);
    return lcnc.BridgeRequests.command(
      'jog',
      args: {
        'mode': 'increment',
        'axes': [
          {
            'index': cmd.axis.index,
            'velocity': _directedSpeed(speed, cmd.distance),
            'increment': cmd.distance.abs() / mmPerUnit,
          },
        ],
      },
    );
  }

  /// Continuous jog: each non-zero axis runs at the feed rate toward the
  /// pressed direction (velocity sign), stopping on release (§spec:linuxcnc-jog-control).
  static String _continuousJog(
    domain.ContinuousJogCommand cmd,
    double mmPerUnit,
  ) {
    final speed = _mmPerMinToUnitsPerSec(cmd.feedRate, mmPerUnit);
    final axes = <Map<String, Object?>>[
      for (final (index, distance) in [
        (0, cmd.xDistance),
        (1, cmd.yDistance),
        (2, cmd.zDistance ?? 0.0),
      ])
        if (distance.abs() > _axisThreshold)
          {'index': index, 'velocity': _directedSpeed(speed, distance)},
    ];
    return lcnc.BridgeRequests.command(
      'jog',
      args: {'mode': 'continuous', 'axes': axes},
    );
  }

  /// Cancel: stop the three linear axes (X, Y, Z). LinuxCNC stops per
  /// axis, so cancellation covers each one Rove can jog (§spec:linuxcnc-jog-control).
  static String _jogStop() => lcnc.BridgeRequests.command(
    'jog',
    args: {
      'mode': 'stop',
      'axes': [
        {'index': 0},
        {'index': 1},
        {'index': 2},
      ],
    },
  );
}
