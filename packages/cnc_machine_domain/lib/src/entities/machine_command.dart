import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:meta/meta.dart';

import 'distributor_events.dart' show WorkCoordinateSystem;

/// Domain-level command abstraction for CNC machine operations.
///
/// Protocol-agnostic sealed hierarchy. Infrastructure adapters translate
/// these into protocol-specific wire formats (e.g. grblHAL bytes/strings).
///
/// The hierarchy mirrors CNC controller execution semantics:
/// - [RealtimeCommand]: immediate execution, interrupts current operation.
/// - [BufferedCommand]: queued, processed sequentially, flow-controlled.
@immutable
sealed class MachineCommand extends Equatable {
  const MachineCommand();
}

// ── Realtime commands ─────────────────────────────────────────────────

/// Immediate-execution command that bypasses the buffer.
sealed class RealtimeCommand extends MachineCommand {
  const RealtimeCommand();
}

/// Request current machine status report.
///
/// [pinnedHalNames] carries the operator's pinned HAL node names down to
/// the backend so the LinuxCNC bridge samples each by value on this
/// display-rate poll (SPEC §spec:live-introspection, Full-rate value
/// sampling). Empty for grblHAL (no HAL value-read command) and whenever
/// nothing HAL-backed is pinned.
final class StatusRequestCommand extends RealtimeCommand {
  final List<String> pinnedHalNames;

  const StatusRequestCommand({this.pinnedHalNames = const []});

  @override
  List<Object?> get props => [pinnedHalNames];
}

/// Feed hold — decelerate to stop.
final class FeedHoldCommand extends RealtimeCommand {
  const FeedHoldCommand();

  @override
  List<Object?> get props => [];
}

/// Cycle start / resume from hold.
final class CycleStartCommand extends RealtimeCommand {
  const CycleStartCommand();

  @override
  List<Object?> get props => [];
}

/// Soft reset — reinitialize the controller.
final class SoftResetCommand extends RealtimeCommand {
  const SoftResetCommand();

  @override
  List<Object?> get props => [];
}

/// Cancel active jog motion.
final class JogCancelCommand extends RealtimeCommand {
  const JogCancelCommand();

  @override
  List<Object?> get props => [];
}

/// Safety door — pause and retract for door open.
final class SafetyDoorCommand extends RealtimeCommand {
  const SafetyDoorCommand();

  @override
  List<Object?> get props => [];
}

/// Request complete status report (all fields).
final class CompleteReportCommand extends RealtimeCommand {
  const CompleteReportCommand();

  @override
  List<Object?> get props => [];
}

// ── Buffered commands ─────────────────────────────────────────────────

/// Queued command processed sequentially by the controller.
sealed class BufferedCommand extends MachineCommand {
  const BufferedCommand();
}

/// Unlock machine after alarm state.
final class UnlockCommand extends BufferedCommand {
  const UnlockCommand();

  @override
  List<Object?> get props => [];
}

/// Run homing cycle.
final class HomingCommand extends BufferedCommand {
  const HomingCommand({this.attempt});

  /// The homing attempt that sends this command, which the controller's
  /// answer carries back ([HomeCommandAnswered.attempt], §spec:homing).
  /// Null from a sender that follows no answer.
  final int? attempt;

  @override
  List<Object?> get props => [attempt];
}

/// Override the limit-switch inhibit for one recovery move off a tripped
/// limit (§spec:linuxcnc-display-supplant).
///
/// LinuxCNC maps it to the bridge's `override_limits` frame, clearing the
/// soft-limit inhibit so the operator can jog back inside the envelope;
/// the flag re-arms on the next homing. grblHAL recovers from a limit via
/// its own unlock/soft-reset flow and leaves this unsupported by omission.
final class OverrideLimitsCommand extends BufferedCommand {
  const OverrideLimitsCommand();

  @override
  List<Object?> get props => [];
}

/// Clear a software E-stop, transitioning the machine out of the
/// emergency-stop state (§spec:machine-enable-power-control).
///
/// One of three 1:1 machine-power primitives. The per-backend translator
/// owns the wire form: LinuxCNC maps it to the bridge's `estop_reset`
/// frame; grblHAL has no separate power state and leaves it unsupported by
/// omission (never dispatched — grbl advertises no power capability).
final class EStopResetCommand extends BufferedCommand {
  const EStopResetCommand();

  @override
  List<Object?> get props => [];
}

/// Power on (energize the drives), bringing the machine to its operable
/// state (§spec:machine-enable-power-control). LinuxCNC maps it to the bridge's `machine_on` frame;
/// grblHAL leaves it unsupported by omission.
final class MachineOnCommand extends BufferedCommand {
  const MachineOnCommand();

  @override
  List<Object?> get props => [];
}

/// Power off (de-energize the drives) without asserting E-stop — the
/// routine disable (§spec:machine-enable-power-control). LinuxCNC maps it to the bridge's
/// `machine_off` frame; grblHAL leaves it unsupported by omission.
final class MachineOffCommand extends BufferedCommand {
  const MachineOffCommand();

  @override
  List<Object?> get props => [];
}

/// Jog one axis a fixed distance at a feed rate (§spec:linuxcnc-jog-control).
///
/// Typed replacement for the grbl `$J=` string the movement repository
/// used to build itself. The per-backend translator owns wire
/// construction: grbl rebuilds the identical `$J=G91…` line, LinuxCNC
/// emits a native increment-jog frame. [distance] is millimetres
/// (signed); [feedRate] carries its own unit.
final class DiscreteJogCommand extends BufferedCommand {
  const DiscreteJogCommand({
    required this.axis,
    required this.distance,
    required this.feedRate,
  });

  /// Axis to move.
  final Axis axis;

  /// Signed travel distance in millimetres.
  final double distance;

  /// Feed rate for the move.
  final FeedRate feedRate;

  @override
  List<Object?> get props => [axis, distance, feedRate];
}

/// Jog continuously along one or more axes at a feed rate (§spec:linuxcnc-jog-control).
///
/// grblHAL has no continuous-jog primitive, so the movement repository
/// computes a per-axis travel toward the envelope edge and the grbl
/// translator emits a single multi-axis `$J=G91…` line (cancelled on
/// release via [JogCancelCommand]). LinuxCNC maps this to its native
/// continuous-jog primitive instead. Distances are millimetres; a zero
/// (or absent Z) axis is omitted from the move. [feedRate] is mm/min.
final class ContinuousJogCommand extends BufferedCommand {
  const ContinuousJogCommand({
    required this.xDistance,
    required this.yDistance,
    required this.feedRate,
    this.zDistance,
  });

  /// X-axis travel in millimetres (0 omits X).
  final double xDistance;

  /// Y-axis travel in millimetres (0 omits Y).
  final double yDistance;

  /// Z-axis travel in millimetres (null or 0 omits Z).
  final double? zDistance;

  /// Feed rate in mm/min.
  final double feedRate;

  @override
  List<Object?> get props => [xDistance, yDistance, zDistance, feedRate];
}

/// Open a program file already resident on the controller for execution
/// (§spec:linuxcnc-program-execution).
///
/// The per-backend translator owns the wire form: LinuxCNC maps it to the
/// bridge's `program_open` frame carrying the controller-absolute [path]
/// (the value a prior file upload returned). grblHAL owns and paces its
/// programs by streaming, so it has no resident-file open — unsupported by
/// omission (the grbl executor streams instead, never dispatching this).
final class ProgramOpenCommand extends BufferedCommand {
  const ProgramOpenCommand(this.path);

  /// Controller-absolute path of the opened program.
  final String path;

  @override
  List<Object?> get props => [path];
}

/// Run (or resume from a line) the open program (§spec:linuxcnc-program-execution).
///
/// LinuxCNC maps it to the bridge's `auto` RUN frame, optionally from
/// [fromLine] (1-based; §spec:resume-from-line). grblHAL streams its program, so the run
/// gesture is the streaming executor's job, not a typed command —
/// unsupported by omission.
final class ProgramRunCommand extends BufferedCommand {
  const ProgramRunCommand({this.fromLine});

  /// 1-based line to start from, or null to run from the top.
  final int? fromLine;

  @override
  List<Object?> get props => [fromLine];
}

/// Pause the running program (§spec:linuxcnc-program-execution).
///
/// LinuxCNC maps it to the bridge's `auto` PAUSE frame; grblHAL maps it to
/// its realtime feed hold (the existing pause control). Presents
/// identically to the operator on both backends.
final class ProgramPauseCommand extends BufferedCommand {
  const ProgramPauseCommand();

  @override
  List<Object?> get props => [];
}

/// Resume the paused program (§spec:linuxcnc-program-execution).
///
/// LinuxCNC maps it to the bridge's `auto` RESUME frame; grblHAL maps it to
/// its realtime cycle start.
final class ProgramResumeCommand extends BufferedCommand {
  const ProgramResumeCommand();

  @override
  List<Object?> get props => [];
}

/// Stop (abort) the running program (§spec:linuxcnc-program-execution).
///
/// LinuxCNC maps it to the bridge's `abort` frame; grblHAL maps it to its
/// realtime soft reset (the existing stop control).
final class ProgramStopCommand extends BufferedCommand {
  const ProgramStopCommand();

  @override
  List<Object?> get props => [];
}

/// Reset the interpreter to a clean state after an abort or error (§spec:linuxcnc-program-execution).
///
/// LinuxCNC maps it to the bridge's `abort` frame (which also resets the
/// interpreter task); grblHAL has no separate interpreter — unsupported by
/// omission.
final class InterpreterResetCommand extends BufferedCommand {
  const InterpreterResetCommand();

  @override
  List<Object?> get props => [];
}

/// Set the work-coordinate offset ("zero the workpiece") for the named
/// [axes] in work-coordinate system [wcs] (§spec:work-coordinate-control).
///
/// Typed replacement for the `G10 L20` grbl string the Work Coordinates UI
/// hand-built and shipped through `SystemCommand`. The per-backend
/// translator owns wire construction: grbl rebuilds the identical
/// `G10 L20 P{n} …` text line; LinuxCNC routes the same RS274 G-code
/// through its MDI interpreter (§spec:bridge-daemon). The new offset
/// reaches the app on the next live status report (grbl `WCO:`, LinuxCNC
/// `g5x_offset`), so no follow-up fixture-table query is issued.
final class SetWorkZeroCommand extends BufferedCommand {
  const SetWorkZeroCommand({required this.axes, required this.wcs});

  /// Axes to zero. Emitted in canonical X→Y→Z order by the translator.
  final Set<Axis> axes;

  /// Work-coordinate system the offset is written to (the `P` parameter).
  final WorkCoordinateSystem wcs;

  @override
  List<Object?> get props => [axes, wcs];
}

/// Make work-coordinate system [wcs] (G54–G59) active
/// (§spec:work-coordinate-control).
///
/// Typed replacement for the `G54`–`G59` grbl string the WCS selector
/// hand-built. The per-backend translator emits the modal G-code: grbl as
/// a text line, LinuxCNC through its MDI interpreter. The active WCS
/// reaches the app on the next live status report.
final class SelectWorkCoordinateSystemCommand extends BufferedCommand {
  const SelectWorkCoordinateSystemCommand(this.wcs);

  /// Work-coordinate system to activate.
  final WorkCoordinateSystem wcs;

  @override
  List<Object?> get props => [wcs];
}

/// Request all machine settings.
final class SettingsRequestCommand extends BufferedCommand {
  const SettingsRequestCommand();

  @override
  List<Object?> get props => [];
}

/// Request build info and plugin information.
final class BuildInfoRequestCommand extends BufferedCommand {
  const BuildInfoRequestCommand();

  @override
  List<Object?> get props => [];
}

/// Request current parser state (active modal groups).
final class ParserStateRequestCommand extends BufferedCommand {
  const ParserStateRequestCommand();

  @override
  List<Object?> get props => [];
}

/// Request work-coordinate (fixture) offsets — the connect-time and
/// post-gap re-sync query for fixture-table state
/// (§spec:work-coordinate-control, §spec:residual-grblhal-leakage).
///
/// Typed replacement for the grbl `$#` string the lifecycle cubit
/// hand-built. The per-backend translator owns wire construction: grbl
/// renders `$#`; LinuxCNC re-syncs through its whole-state poll and emits
/// no query, so it is unsupported by omission.
final class FixtureOffsetsRequestCommand extends BufferedCommand {
  const FixtureOffsetsRequestCommand();

  @override
  List<Object?> get props => [];
}

/// Toggle check mode (parser-only validation without motion).
final class CheckModeToggleCommand extends BufferedCommand {
  const CheckModeToggleCommand();

  @override
  List<Object?> get props => [];
}

/// Set a specific machine setting.
final class SettingUpdateCommand extends BufferedCommand {
  final int settingNumber;
  final String value;

  const SettingUpdateCommand({
    required this.settingNumber,
    required this.value,
  });

  @override
  List<Object?> get props => [settingNumber, value];
}

/// Query a specific setting value.
final class SettingQueryCommand extends BufferedCommand {
  final int settingNumber;

  const SettingQueryCommand(this.settingNumber);

  @override
  List<Object?> get props => [settingNumber];
}

/// Generic system command string.
final class SystemCommand extends BufferedCommand {
  final String command;

  const SystemCommand(this.command);

  @override
  List<Object?> get props => [command];
}

/// Extension metadata request (settings metadata, groups, alarms, errors).
final class ExtensionSettingsRequestCommand extends BufferedCommand {
  final ExtensionCode extensionCode;

  const ExtensionSettingsRequestCommand(this.extensionCode);

  @override
  List<Object?> get props => [extensionCode];
}

// ── Override commands ──────────────────────────────────────────────────

// Each override command carries the relative [adjustment] (grblHAL's
// model: the controller holds the override register and steps it) and
// the resolved absolute [targetPercent] (LinuxCNC's model: `c.feedrate`
// sets an absolute scale, so Rove holds the target and computes it from
// the reported current value). A translator uses whichever its backend
// needs — grblHAL the adjustment, LinuxCNC the target — so one command
// vocabulary serves both seams (§spec:backend-seam,
// §spec:linuxcnc-display-supplant). [targetPercent] is null when the
// sender has no current value to resolve against (grblHAL never needs it).

/// Feed rate override adjustment.
final class FeedOverrideCommand extends RealtimeCommand {
  final OverrideAdjustment adjustment;
  final int? targetPercent;

  const FeedOverrideCommand(this.adjustment, {this.targetPercent});

  @override
  List<Object?> get props => [adjustment, targetPercent];
}

/// Rapid rate override adjustment.
final class RapidOverrideCommand extends RealtimeCommand {
  final OverrideAdjustment adjustment;
  final int? targetPercent;

  const RapidOverrideCommand(this.adjustment, {this.targetPercent});

  @override
  List<Object?> get props => [adjustment, targetPercent];
}

/// Spindle speed override adjustment.
final class SpindleOverrideCommand extends RealtimeCommand {
  final OverrideAdjustment adjustment;
  final int? targetPercent;

  const SpindleOverrideCommand(this.adjustment, {this.targetPercent});

  @override
  List<Object?> get props => [adjustment, targetPercent];
}

// ── Manual setup commands ──────────────────────────────────────────────

/// Manual spindle direction for [ManualSpindleCommand]
/// (§spec:linuxcnc-display-supplant).
enum SpindleDirection { clockwise, counterClockwise, off }

/// Start or stop the spindle manually for tool setup and warm-up
/// (§spec:linuxcnc-display-supplant). [rpm] is required when starting and
/// null when stopping. LinuxCNC maps it to the bridge's `spindle` frame;
/// grblHAL leaves it unsupported by omission (manual setup goes through its
/// own MDI/console path).
final class ManualSpindleCommand extends BufferedCommand {
  final SpindleDirection direction;
  final double? rpm;

  const ManualSpindleCommand(this.direction, {this.rpm});

  @override
  List<Object?> get props => [direction, rpm];
}

/// Acknowledge a pending manual tool change, completing the M6 handshake
/// (§spec:linuxcnc-display-supplant).
///
/// LinuxCNC's interpreter owns M6 and stalls on the io handshake; the
/// command maps to the bridge's `tool_changed` frame, which drives the HAL
/// acknowledgement so the interpreter advances past M6. grblHAL's sender
/// owns M6 and pauses on it, so the acknowledgement is a cycle-start that
/// resumes the stream — one operator gesture, two backend mechanisms.
final class ToolChangedCommand extends BufferedCommand {
  const ToolChangedCommand();

  @override
  List<Object?> get props => [];
}

/// Coolant output a [CoolantCommand] toggles (§spec:linuxcnc-display-supplant).
enum CoolantChannel { flood, mist }

/// Turn a coolant output on or off manually (§spec:linuxcnc-display-supplant).
/// LinuxCNC maps it to the bridge's `flood`/`mist` frame; grblHAL leaves it
/// unsupported by omission.
final class CoolantCommand extends BufferedCommand {
  final CoolantChannel channel;
  final bool on;

  const CoolantCommand(this.channel, {required this.on});

  @override
  List<Object?> get props => [channel, on];
}

/// Override adjustment actions.
///
/// Shared by feed, rapid, and spindle overrides. Not all values
/// apply to all override types (e.g. rapid has no fine adjustments),
/// but the infrastructure translator maps only valid combinations.
enum OverrideAdjustment {
  reset,
  coarseIncrease,
  coarseDecrease,
  fineIncrease,
  fineDecrease,
  half,
  quarter,
  stop,
}

/// Extension command codes for metadata and configuration requests.
enum ExtensionCode {
  settingsMetadata('ES', 'Settings Metadata'),
  settingsGroups('EG', 'Settings Groups'),
  alarmMetadata('EA', 'Alarm Metadata'),
  errorMetadata('EE', 'Error Metadata');

  const ExtensionCode(this.code, this.description);

  final String code;
  final String description;
}
