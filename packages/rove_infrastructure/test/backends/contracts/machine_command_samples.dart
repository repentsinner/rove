import 'dart:io';

import 'package:gcode_core/gcode_core.dart' show Axis, FeedRate;
import 'package:rove_domain/rove_domain.dart';

/// One representative instance of every concrete [MachineCommand] subtype.
///
/// Dart cannot list a sealed type's subtypes at run time, so the list is
/// written out and [declaredMachineCommandSubtypes] checks it against the
/// declarations: a subtype added to the hierarchy and not listed here fails
/// the contract suite.
///
/// Override commands carry a resolved target, the form a sender produces
/// once the controller has reported a current value. A backend that sets an
/// absolute scale cannot translate an override that has no target.
final List<MachineCommand> machineCommandSamples = [
  const StatusRequestCommand(pinnedHalNames: ['halui.machine.is-on']),
  const FeedHoldCommand(),
  const CycleStartCommand(),
  const SoftResetCommand(),
  const JogCancelCommand(),
  const SafetyDoorCommand(),
  const CompleteReportCommand(),
  const UnlockCommand(),
  const HomingCommand(),
  const OverrideLimitsCommand(),
  const EStopResetCommand(),
  const MachineOnCommand(),
  const MachineOffCommand(),
  DiscreteJogCommand(
    axis: Axis.x,
    distance: _jogDistanceMm,
    feedRate: FeedRate.mmPerMin(_jogFeedMmPerMin),
  ),
  const ContinuousJogCommand(
    xDistance: _jogDistanceMm,
    yDistance: -_jogDistanceMm,
    zDistance: _jogDistanceMm,
    feedRate: _jogFeedMmPerMin,
  ),
  const ProgramOpenCommand('/programs/part.ngc'),
  const ProgramRunCommand(),
  const ProgramPauseCommand(),
  const ProgramResumeCommand(),
  const ProgramStopCommand(),
  const InterpreterResetCommand(),
  SetWorkZeroCommand(axes: {Axis.x, Axis.y}, wcs: WorkCoordinateSystem.g54),
  const SelectWorkCoordinateSystemCommand(WorkCoordinateSystem.g54),
  const SettingsRequestCommand(),
  const BuildInfoRequestCommand(),
  const ParserStateRequestCommand(),
  const FixtureOffsetsRequestCommand(),
  const CheckModeToggleCommand(),
  const SettingUpdateCommand(settingNumber: _settingNumber, value: '250'),
  const SettingQueryCommand(_settingNumber),
  const SystemCommand('G0 X1'),
  const ExtensionSettingsRequestCommand(ExtensionCode.settingsMetadata),
  const FeedOverrideCommand(
    OverrideAdjustment.coarseIncrease,
    targetPercent: _overrideTargetPercent,
  ),
  const RapidOverrideCommand(
    OverrideAdjustment.half,
    targetPercent: _overrideTargetPercent,
  ),
  const SpindleOverrideCommand(
    OverrideAdjustment.coarseIncrease,
    targetPercent: _overrideTargetPercent,
  ),
  const ManualSpindleCommand(SpindleDirection.clockwise, rpm: _spindleRpm),
  const ToolChangedCommand(),
  const CoolantCommand(CoolantChannel.flood, on: true),
];

const double _jogDistanceMm = 10;
const double _jogFeedMmPerMin = 1000;
const int _settingNumber = 110;
const int _overrideTargetPercent = 110;
const double _spindleRpm = 12000;

/// The names of the concrete [MachineCommand] subtypes, read from the
/// library that declares them.
///
/// A sealed type's subtypes all live in its own library, so the classes
/// that file declares without `sealed` are the whole hierarchy.
Set<String> declaredMachineCommandSubtypes() {
  final source = _machineCommandSource().readAsStringSync();
  return {
    for (final match in _concreteSubtypeDeclaration.allMatches(source))
      match.group(1)!,
  };
}

final RegExp _concreteSubtypeDeclaration = RegExp(
  r'^(?:final\s+)?class\s+(\w+)\s+extends\s+\w+',
  multiLine: true,
);

const String _machineCommandLibrary =
    'packages/cnc_machine_domain/lib/src/entities/machine_command.dart';

/// Finds the declaring library from wherever the test runner started: the
/// package directory under `flutter test`, the workspace root elsewhere.
File _machineCommandSource() {
  for (
    var dir = Directory.current;
    dir.path != dir.parent.path;
    dir = dir.parent
  ) {
    final candidate = File('${dir.path}/$_machineCommandLibrary');
    if (candidate.existsSync()) return candidate;
  }
  throw StateError('Cannot locate $_machineCommandLibrary');
}
