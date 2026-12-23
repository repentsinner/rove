import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart' as domain;
import 'package:grblhal_protocol/grblhal_protocol.dart' as grblhal;

/// grblHAL implementation of [BackendCommandTranslator] (§spec:backend-seam seam).
///
/// Owns grbl serialization end to end: a domain command becomes a
/// [grblhal.GrblCommandMessage], then its realtime bytes or buffered
/// text — the grbl wire form never leaves this class. Lives in
/// infrastructure because it bridges the domain/protocol boundary.
final class GrblCommandTranslator implements BackendCommandTranslator {
  const GrblCommandTranslator();

  /// grblHAL has no machine-power state, clears a limit through its own
  /// unlock flow, drives spindle and coolant through G-code, and is fed its
  /// program by streaming, so none of these has a typed command.
  @override
  Set<Type> get unsupportedCommands => const {
    domain.EStopResetCommand,
    domain.MachineOnCommand,
    domain.MachineOffCommand,
    domain.OverrideLimitsCommand,
    domain.ManualSpindleCommand,
    domain.CoolantCommand,
    domain.ProgramOpenCommand,
    domain.ProgramRunCommand,
    domain.InterpreterResetCommand,
  };

  /// grblHAL reads G-code in its own modal units and takes no machine-unit
  /// lengths on the wire, so [context] changes nothing here.
  @override
  BackendWireCommand? translate(
    domain.MachineCommand command, [
    TranslationContext context = const TranslationContext(),
  ]) {
    final grblCommand = toGrbl(command);
    if (grblCommand == null) return null;

    final rawBytes = grblCommand.toRawBytes();
    if (grblCommand.isRealTimeCommand && rawBytes != null) {
      return BinaryWireCommand(rawBytes);
    }
    final grblString = grblCommand.toGrblString();
    if (grblCommand.isTextCommand && grblString != null) {
      return TextWireCommand(
        grblString,
        admission: _admissionOf(command, grblString),
      );
    }
    return null;
  }

  /// Console lines that command motion or a state change, by their
  /// opening: a jog, a homing cycle, an unlock.
  static const List<String> _nowOrNeverConsoleOpenings = [r'$J=', r'$H', r'$X'];

  /// The characters grblHAL takes as real-time commands, as an operator
  /// types them, with the command each stands for.
  static const Map<String, grblhal.GrblCommandMessage> _typedRealtime = {
    '?': grblhal.GrblStatusRequest(),
    '!': grblhal.GrblFeedHoldCommand(),
    '~': grblhal.GrblCycleStartCommand(),
  };

  /// Jog, homing, and unlock lines are sent at once or refused. Held
  /// behind a full receive buffer, a jog would move the machine after the
  /// operator let go, with the jog cancel already spent.
  static LineAdmission _admissionOf(
    domain.MachineCommand command,
    String line,
  ) => switch (command) {
    domain.DiscreteJogCommand() ||
    domain.ContinuousJogCommand() ||
    domain.HomingCommand() ||
    domain.UnlockCommand() => LineAdmission.nowOrNever,
    domain.SystemCommand() =>
      _nowOrNeverConsoleOpenings.any(line.trim().toUpperCase().startsWith)
          ? LineAdmission.nowOrNever
          : LineAdmission.mayWait,
    _ => LineAdmission.mayWait,
  };

  /// The opening of every jog line: millimetres, incremental.
  ///
  /// grblHAL runs a jog in the parser's current units unless the line
  /// names its own, and leaves the parser's modes as they were after it
  /// (`gcode.c`, `gc_execute_block`). A program that ends in G20 would
  /// otherwise turn a 1 mm jog into 25.4 mm (§spec:jogging).
  static const String _jogOpening = r'$J=G21G91';

  /// Builds the grbl discrete-jog line `$J=G21G91{AXIS}{dist}F{rate}`,
  /// distance and feed rate to one decimal place.
  static String _buildDiscreteJog(domain.DiscreteJogCommand cmd) {
    final axisLetter = cmd.axis.name.toUpperCase();
    final distance = cmd.distance.toStringAsFixed(1);
    final feed = cmd.feedRate.value.toStringAsFixed(1);
    return '$_jogOpening$axisLetter${distance}F$feed';
  }

  /// Builds the grbl continuous-jog line
  /// `$J=G21G91[X..][Y..][Z..]F{rate}`.
  ///
  /// Each axis with magnitude above the 0.0001 mm threshold is emitted
  /// to four decimal places; the feed rate to one.
  static String _buildContinuousJog(domain.ContinuousJogCommand cmd) {
    final buffer = StringBuffer(_jogOpening);
    if (cmd.xDistance.abs() > 0.0001) {
      buffer.write('X${cmd.xDistance.toStringAsFixed(4)}');
    }
    if (cmd.yDistance.abs() > 0.0001) {
      buffer.write('Y${cmd.yDistance.toStringAsFixed(4)}');
    }
    final z = cmd.zDistance;
    if (z != null && z.abs() > 0.0001) {
      buffer.write('Z${z.toStringAsFixed(4)}');
    }
    buffer.write('F${cmd.feedRate.toStringAsFixed(1)}');
    return buffer.toString();
  }

  /// Translate a domain command to a grblHAL command message.
  ///
  /// Returns null for the commands in [unsupportedCommands], which have no
  /// grblHAL equivalent.
  static grblhal.GrblCommandMessage? toGrbl(
    domain.MachineCommand command,
  ) => switch (command) {
    // Realtime commands
    domain.StatusRequestCommand() => const grblhal.GrblStatusRequest(),
    domain.FeedHoldCommand() => const grblhal.GrblFeedHoldCommand(),
    domain.CycleStartCommand() => const grblhal.GrblCycleStartCommand(),
    domain.SoftResetCommand() => const grblhal.GrblSoftResetCommand(),
    domain.JogCancelCommand() => const grblhal.GrblJogCancelCommand(),
    domain.SafetyDoorCommand() => const grblhal.GrblSafetyDoorCommand(),
    domain.CompleteReportCommand() => const grblhal.GrblCompleteReportCommand(),

    // Buffered commands
    domain.UnlockCommand() => const grblhal.GrblUnlockCommand(),
    domain.HomingCommand() => const grblhal.GrblHomingCommand(),

    // Machine-power commands have no grblHAL equivalent: grblHAL has no
    // separate machine-power state, advertises no power capability, and
    // never dispatches these (§spec:machine-enable-power-control).
    domain.EStopResetCommand() ||
    domain.MachineOnCommand() ||
    domain.MachineOffCommand() => null,
    // Limit-override recovery and manual spindle/coolant are LinuxCNC-only
    // (§spec:linuxcnc-display-supplant): grblHAL clears a limit through its
    // own unlock/soft-reset flow and drives spindle/coolant through its
    // MDI/console path, not typed commands.
    domain.OverrideLimitsCommand() ||
    domain.ManualSpindleCommand() ||
    domain.CoolantCommand() => null,
    // Program execution (§spec:linuxcnc-program-execution): grbl owns and paces its program by
    // streaming, so open / run-from-line / interpreter-reset have no
    // typed-command equivalent (the streaming executor drives them).
    // Pause / resume / stop map to the existing
    // realtime hold / cycle-start / soft-reset controls.
    domain.ProgramPauseCommand() => const grblhal.GrblFeedHoldCommand(),
    domain.ProgramResumeCommand() => const grblhal.GrblCycleStartCommand(),
    domain.ProgramStopCommand() => const grblhal.GrblSoftResetCommand(),
    // M6 tool-change acknowledgement (§spec:linuxcnc-display-supplant):
    // grblHAL pauses its stream on M6, so confirming is a cycle-start that
    // resumes it — the same realtime control as a hold resume.
    domain.ToolChangedCommand() => const grblhal.GrblCycleStartCommand(),
    domain.ProgramOpenCommand() ||
    domain.ProgramRunCommand() ||
    domain.InterpreterResetCommand() => null,
    domain.DiscreteJogCommand() => grblhal.GrblSystemCommand(
      _buildDiscreteJog(command),
    ),
    domain.ContinuousJogCommand() => grblhal.GrblSystemCommand(
      _buildContinuousJog(command),
    ),
    domain.SettingsRequestCommand() => const grblhal.GrblSettingsRequest(),
    domain.BuildInfoRequestCommand() => const grblhal.GrblBuildInfoRequest(),
    domain.FixtureOffsetsRequestCommand() =>
      const grblhal.GrblFixtureOffsetsRequest(),
    domain.ParserStateRequestCommand() =>
      const grblhal.GrblParserStateRequest(),
    domain.CheckModeToggleCommand() => const grblhal.GrblCheckModeToggle(),
    domain.SettingUpdateCommand(:final settingNumber, :final value) =>
      grblhal.GrblSettingUpdate(settingNumber: settingNumber, value: value),
    domain.SettingQueryCommand(:final settingNumber) =>
      grblhal.GrblSettingQuery(settingNumber),
    // Work-offset commands (§spec:work-coordinate-control): grbl sends the
    // shared RS274 G-code through its unified text channel, byte-identical
    // to the string the Work Coordinates UI used to hand-build.
    domain.SetWorkZeroCommand() => grblhal.GrblSystemCommand(
      WorkOffsetGcode.setWorkZero(command),
    ),
    domain.SelectWorkCoordinateSystemCommand() => grblhal.GrblSystemCommand(
      WorkOffsetGcode.selectWcs(command),
    ),
    // A lone real-time character typed in the console goes out as the
    // real-time command it is: sent as a line it would wait for room in
    // the receive buffer, and a feed hold cannot wait.
    domain.SystemCommand(:final command) =>
      _typedRealtime[command.trim()] ?? grblhal.GrblSystemCommand(command),
    domain.ExtensionSettingsRequestCommand(:final extensionCode) =>
      grblhal.GrblExtensionSettingsRequest(
        _translateExtensionCode(extensionCode),
      ),

    // Override commands
    domain.FeedOverrideCommand(:final adjustment) => _translateFeedOverride(
      adjustment,
    ),
    domain.RapidOverrideCommand(:final adjustment) => _translateRapidOverride(
      adjustment,
    ),
    domain.SpindleOverrideCommand(:final adjustment) =>
      _translateSpindleOverride(adjustment),
  };

  static grblhal.GrblExtensionCode _translateExtensionCode(
    domain.ExtensionCode code,
  ) => switch (code) {
    domain.ExtensionCode.settingsMetadata =>
      grblhal.GrblExtensionCode.settingsMetadata,
    domain.ExtensionCode.settingsGroups =>
      grblhal.GrblExtensionCode.settingsGroups,
    domain.ExtensionCode.alarmMetadata =>
      grblhal.GrblExtensionCode.alarmMetadata,
    domain.ExtensionCode.errorMetadata =>
      grblhal.GrblExtensionCode.errorMetadata,
  };

  static grblhal.GrblCommandMessage _translateFeedOverride(
    domain.OverrideAdjustment adj,
  ) => switch (adj) {
    domain.OverrideAdjustment.reset => const grblhal.GrblFeedOverrideReset(),
    domain.OverrideAdjustment.coarseIncrease =>
      const grblhal.GrblFeedOverrideCoarseIncrease(),
    domain.OverrideAdjustment.coarseDecrease =>
      const grblhal.GrblFeedOverrideCoarseDecrease(),
    domain.OverrideAdjustment.fineIncrease =>
      const grblhal.GrblFeedOverrideFineIncrease(),
    domain.OverrideAdjustment.fineDecrease =>
      const grblhal.GrblFeedOverrideFineDecrease(),
    _ => const grblhal.GrblFeedOverrideReset(), // unused for feed
  };

  static grblhal.GrblCommandMessage _translateRapidOverride(
    domain.OverrideAdjustment adj,
  ) => switch (adj) {
    domain.OverrideAdjustment.reset => const grblhal.GrblRapidOverrideReset(),
    domain.OverrideAdjustment.half => const grblhal.GrblRapidOverrideHalf(),
    domain.OverrideAdjustment.quarter =>
      const grblhal.GrblRapidOverrideQuarter(),
    _ => const grblhal.GrblRapidOverrideReset(), // unused for rapid
  };

  static grblhal.GrblCommandMessage _translateSpindleOverride(
    domain.OverrideAdjustment adj,
  ) => switch (adj) {
    domain.OverrideAdjustment.reset => const grblhal.GrblSpindleOverrideReset(),
    domain.OverrideAdjustment.coarseIncrease =>
      const grblhal.GrblSpindleOverrideCoarseIncrease(),
    domain.OverrideAdjustment.coarseDecrease =>
      const grblhal.GrblSpindleOverrideCoarseDecrease(),
    domain.OverrideAdjustment.fineIncrease =>
      const grblhal.GrblSpindleOverrideFineIncrease(),
    domain.OverrideAdjustment.fineDecrease =>
      const grblhal.GrblSpindleOverrideFineDecrease(),
    domain.OverrideAdjustment.stop => const grblhal.GrblSpindleOverrideStop(),
    _ => const grblhal.GrblSpindleOverrideReset(), // unused for spindle
  };
}
