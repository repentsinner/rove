import 'generated/linuxcnc_ws.pb.dart';
import 'linuxcnc_constants.dart';

/// Typed views over the verbatim stat transcription: named NML values
/// and machine-level derivations the wire carries as raw integers
/// (SPEC §spec:wire-protocol — the bridge does not translate; naming happens here).
extension LinuxCncStatView on LinuxCncStat {
  /// [taskState] as a named value, or null if unknown.
  LinuxCncTaskState? get taskStateValue =>
      LinuxCncTaskState.fromValue(taskState);

  /// [taskMode] as a named value, or null if unknown.
  LinuxCncTaskMode? get taskModeValue => LinuxCncTaskMode.fromValue(taskMode);

  /// [interpState] as a named value, or null if unknown.
  LinuxCncInterpState? get interpStateValue =>
      LinuxCncInterpState.fromValue(interpState);

  /// [execState] as a named value, or null if unknown.
  ///
  /// `EMC_TASK_EXEC` (`emc.hh`) — why the task executor is blocked while
  /// the interpreter runs (§road:execution-wait-reason).
  LinuxCncExecState? get execStateValue =>
      LinuxCncExecState.fromValue(execState);

  /// The line the RS274NGC interpreter is currently READING — its read
  /// frontier. Leads [currentLine] (executing) and [motionLine] (motion
  /// executing): the interpreter reads ahead of execution. Distinct from
  /// both; abort-aware completion compares it against the program's last
  /// line to tell an abort from a clean finish (§road:expose-read-line-queue).
  int get interpreterReadLine => readLine;

  /// Millimetres per machine linear unit: 1.0 on a millimetre machine,
  /// 25.4 on an inch one, or null when the units are unknown. Every length
  /// the stat and the INI definition carry is in machine units
  /// (`[TRAJ] LINEAR_UNITS`), and [linearUnits] is machine units per
  /// millimetre. A zero [linearUnits] is the proto3 default of a frame that
  /// lacks the field, so it, like a negative or non-finite value, reads as
  /// unknown rather than as millimetres.
  double? get millimetresPerMachineUnit =>
      _millimetresPerMachineUnit(linearUnits);

  /// The interpreter's active G-codes, one per modal group that has one,
  /// as G words (`G21`, `G91.1`), or null when the snapshot carries none.
  ///
  /// The LinuxCNC Python interface documents [gcodes] as "Active G-codes
  /// for each modal group", whose "integer values reflect the nominal
  /// G-code numbers multiplied by 10". Slot 0 is the interpreter's
  /// sequence number, and -1 marks a group with no active code
  /// (`write_g_codes`, `interp_write.cc`). An empty list is the proto3
  /// default of a frame that lacks the field.
  List<String>? get activeGCodes {
    if (gcodes.isEmpty) return null;
    return [
      for (final code in gcodes.skip(_firstCodeSlot))
        if (code >= 0) _gWord(code),
    ];
  }

  /// The interpreter's active M-codes as M words (`M5`, `M9`).
  ///
  /// The LinuxCNC Python interface documents [mcodes] as "currently active
  /// M-codes", unscaled. Slot 0 is the sequence number, -1 marks a slot
  /// with no active code, and the interpreter writes slots 1 to 8 alone
  /// (`write_m_codes`, `interp_write.cc`), so a later slot is never read.
  List<String> get activeMCodes => [
    for (final code in mcodes.take(_mCodeSlotEnd).skip(_firstCodeSlot))
      if (code >= 0) 'M$code',
  ];

  /// The interpreter's feed rate (`settings[1]`) in program units, or null
  /// when the snapshot carries no settings.
  double? get interpreterFeedRate =>
      settings.length > _feedSetting ? settings[_feedSetting] : null;

  /// The interpreter's spindle speed (`settings[2]`), or null when the
  /// snapshot carries no settings.
  double? get interpreterSpindleSpeed =>
      settings.length > _speedSetting ? settings[_speedSetting] : null;

  /// Whether every joint the machine defines is homed.
  bool get allJointsHomed {
    if (joints <= 0 || homed.length < joints) return false;
    return homed.take(joints).every((flag) => flag != 0);
  }
}

/// Millimetres per machine unit for [linearUnits], machine units per
/// millimetre, or null when they are unknown: missing (0), negative, or
/// not finite.
double? _millimetresPerMachineUnit(double linearUnits) {
  if (!linearUnits.isFinite || linearUnits <= 0) return null;
  final mm = 1.0 / linearUnits;
  return mm.isFinite ? mm : null;
}

/// Machine-level derivations over the bridge's stored parameters.
extension ParametersReplyView on ParametersReply {
  /// Millimetres per machine linear unit when the bridge read the
  /// parameters, or null when the units are unknown. Read as
  /// [LinuxCncStatView.millimetresPerMachineUnit] reads the stat's.
  double? get millimetresPerMachineUnit =>
      _millimetresPerMachineUnit(linearUnits);
}

/// The first slot of `stat.gcodes` and `stat.mcodes` that holds a code;
/// slot 0 is the sequence number.
const int _firstCodeSlot = 1;

/// The end of the `stat.mcodes` slots the interpreter writes.
const int _mCodeSlotEnd = 9;

/// The `stat.settings` slots of the feed rate and the spindle speed.
const int _feedSetting = 1;
const int _speedSetting = 2;

/// The scale of a `stat.gcodes` value: the G number times ten.
const int _gCodeScale = 10;

/// [code], a G number times ten, as a G word: 210 is G21, 911 is G91.1.
String _gWord(int code) {
  final number = code ~/ _gCodeScale;
  final decimal = code % _gCodeScale;
  return decimal == 0 ? 'G$number' : 'G$number.$decimal';
}

/// Error classification for drained error-channel messages.
extension LinuxCncErrorMessageView on LinuxCncErrorMessage {
  /// Whether this is an error (as opposed to informational text).
  bool get isError => LinuxCncErrorKind.isError(kind);
}
