import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:meta/meta.dart';

import 'active_codes.dart';
import 'feed_state.dart';
import 'machine_configuration.dart';
import 'machine_definition.dart';
import 'machine_state.dart';
import 'machine_status.dart';
import 'machine_update.dart';
import 'spindle_state.dart';

// ── Coordinate System ────────────────────────────────────────────────

/// Protocol-agnostic work coordinate system identifier.
///
/// Maps G54=0, G55=1, ..., G59=5, and the three systems that follow G59
/// to G59.1=6, G59.2=7, G59.3=8, the order of their P numbers.
@immutable
class WorkCoordinateSystem extends Equatable {
  /// System number: G54=0, G55=1, ..., G59=5, G59.1=6, ..., G59.3=8.
  final int systemNumber;

  /// The system number of G59, the last system with a whole code.
  static const int g59SystemNumber = 5;

  /// How many systems there are: G54 to G59, then G59.1 to G59.3.
  static const int systemCount = 9;

  /// The G-code of the first system, G54.
  static const int _firstCode = 54;

  const WorkCoordinateSystem({required this.systemNumber});

  // Named constructors for common systems.
  static const g54 = WorkCoordinateSystem(systemNumber: 0);
  static const g55 = WorkCoordinateSystem(systemNumber: 1);
  static const g56 = WorkCoordinateSystem(systemNumber: 2);
  static const g57 = WorkCoordinateSystem(systemNumber: 3);
  static const g58 = WorkCoordinateSystem(systemNumber: 4);
  static const g59 = WorkCoordinateSystem(systemNumber: 5);

  /// G-code name (e.g. "G54", "G59.3").
  String get gCodeName => nameOf(systemNumber);

  /// Returns the G-code name of [systemNumber]: "G54" for 0, "G59.1" for
  /// 6.
  static String nameOf(int systemNumber) => systemNumber > g59SystemNumber
      ? 'G${_firstCode + g59SystemNumber}.${systemNumber - g59SystemNumber}'
      : 'G${_firstCode + systemNumber}';

  /// Returns the system [word] names ("G54" to "G59.3", exactly as
  /// [gCodeName] writes it), or null when it names none.
  static WorkCoordinateSystem? fromGCodeName(String word) {
    for (var n = 0; n < systemCount; n++) {
      if (nameOf(n) == word) return WorkCoordinateSystem(systemNumber: n);
    }
    return null;
  }

  @override
  List<Object?> get props => [systemNumber];

  @override
  String toString() => 'WorkCoordinateSystem($gCodeName)';
}

// ── Realtime Report Events ───────────────────────────────────────────

/// Coordinate update from a realtime report or `$#` query.
@immutable
class CoordinateUpdate extends Equatable implements MachineUpdate {
  final Point? workPosition;
  final Point? machinePosition;
  final Point? workCoordinateOffsets;
  final WorkCoordinateSystem? workCoordinateSystem;

  const CoordinateUpdate({
    this.workPosition,
    this.machinePosition,
    this.workCoordinateOffsets,
    this.workCoordinateSystem,
  });

  @override
  List<Object?> get props => [
    workPosition,
    machinePosition,
    workCoordinateOffsets,
    workCoordinateSystem,
  ];
}

/// Machine status update from a realtime report.
///
/// Carries decomposed domain state (safety, activity, capabilities)
/// already mapped from the protocol layer.
@immutable
class StatusUpdate extends Equatable implements MachineUpdate {
  final MachineStatus status;
  final SafetyState safetyState;
  final ActivityState activityState;
  final Set<MachineCapability> capabilities;

  /// Machine-level homed status: true when every joint the machine
  /// defines is homed (§spec:first-vertical-slice). Null when this report
  /// does not carry it: grblHAL reports it only when it changes.
  final bool? isHomed;

  /// Whether a pendant (MPG) holds the controller's input, so the
  /// controller ignores the lines this application sends. Null when the
  /// backend has not reported it.
  final bool? mpgMode;

  const StatusUpdate({
    required this.status,
    required this.safetyState,
    required this.activityState,
    this.capabilities = const {},
    this.isHomed,
    this.mpgMode,
  });

  @override
  List<Object?> get props => [
    status,
    safetyState,
    activityState,
    capabilities,
    isHomed,
    mpgMode,
  ];
}

/// Feed rate update from a realtime report.
@immutable
class FeedUpdate extends Equatable implements MachineUpdate {
  final FeedState feedState;

  const FeedUpdate({required this.feedState});

  @override
  List<Object?> get props => [feedState];
}

/// Spindle state update from a realtime report.
@immutable
class SpindleUpdate extends Equatable implements MachineUpdate {
  final SpindleState spindleState;

  const SpindleUpdate({required this.spindleState});

  @override
  List<Object?> get props => [spindleState];
}

/// Buffer availability update from a realtime report (Bf: field).
@immutable
class BufferStatusUpdate extends Equatable implements MachineUpdate {
  final int plannerBlocksAvailable;
  final int rxBytesAvailable;

  const BufferStatusUpdate({
    required this.plannerBlocksAvailable,
    required this.rxBytesAvailable,
  });

  @override
  List<Object?> get props => [plannerBlocksAvailable, rxBytesAvailable];
}

/// Feed/rapid/spindle override percentages from a realtime report (Ov: field).
@immutable
class OverrideUpdate extends Equatable implements MachineUpdate {
  final int feedOverride;
  final int rapidsOverride;
  final int spindleOverride;

  const OverrideUpdate({
    required this.feedOverride,
    required this.rapidsOverride,
    required this.spindleOverride,
  });

  @override
  List<Object?> get props => [feedOverride, rapidsOverride, spindleOverride];
}

/// Backend-neutral safety projection from a realtime report or status
/// snapshot (§spec:safety-systems-projection).
///
/// Each category is a nullable bool: a backend that does not report a
/// category yields `null`, which the Status panel renders as "unknown"
/// rather than a false "OK". `true` means the category is triggered or
/// active; `false` means the backend reports it explicitly clear.
///
/// grblHAL fills these from the realtime report's pin signals (`Pn:`)
/// and accessory status (`A:`). LinuxCNC fills them from its `stat`
/// snapshot — per-axis limit masks and per-spindle state — leaving
/// categories absent on the wire (probe, door, coolant) as `null`.
@immutable
class SafetyProjectionUpdate extends Equatable implements MachineUpdate {
  /// Any limit switch active. Null when the backend does not report it.
  final bool? limitTriggered;

  /// Probe pin triggered. Null when the backend does not report it.
  final bool? probeTriggered;

  /// A door (or safety door) is open. Null when the backend does not
  /// report it.
  final bool? doorOpen;

  /// The spindle is running. Null when the backend does not report it.
  final bool? spindleRunning;

  /// The spindle turns clockwise (M3), or counterclockwise (M4) when
  /// false. Null when the spindle is stopped or the backend does not
  /// report direction (§spec:tool-activity-glyphs).
  final bool? spindleClockwise;

  /// Any coolant (flood or mist) is active. Null when the backend does
  /// not report it. Derived: true when either channel is active.
  final bool? coolantActive;

  /// The flood coolant channel is active. Null when the backend does not
  /// report it. Carried separately from [mistActive] so a per-channel
  /// toggle reflects its own channel rather than the combined signal.
  final bool? floodActive;

  /// The mist coolant channel is active. Null when the backend does not
  /// report it. Carried separately from [floodActive].
  final bool? mistActive;

  const SafetyProjectionUpdate({
    this.limitTriggered,
    this.probeTriggered,
    this.doorOpen,
    this.spindleRunning,
    this.spindleClockwise,
    this.coolantActive,
    this.floodActive,
    this.mistActive,
  });

  @override
  List<Object?> get props => [
    limitTriggered,
    probeTriggered,
    doorOpen,
    spindleRunning,
    spindleClockwise,
    coolantActive,
    floodActive,
    mistActive,
  ];
}

// ── Lifecycle Events ─────────────────────────────────────────────────

/// Alarm raised by the controller.
@immutable
class AlarmUpdate extends Equatable implements MachineUpdate {
  final int alarmCode;
  final String name;
  final String description;

  const AlarmUpdate({
    required this.alarmCode,
    required this.name,
    required this.description,
  });

  @override
  List<Object?> get props => [alarmCode, name, description];
}

/// Error reported by the controller.
@immutable
class ErrorUpdate extends Equatable implements MachineUpdate {
  final int errorCode;
  final String name;
  final String description;

  const ErrorUpdate({
    required this.errorCode,
    required this.name,
    required this.description,
  });

  @override
  List<Object?> get props => [errorCode, name, description];
}

/// Full configuration received from the controller.
///
/// Carries both representations during the §spec:machine-definition-status-split transition: the
/// grbl-shaped `$`-register [configuration] (still read by the settings
/// panel) and the backend-neutral semantic [definition] (read by jog and
/// the Profile panel). Each backend's parser fills [definition] from
/// whatever it exposes — grbl from `$`-settings, LinuxCNC from its INI
/// and status channel.
@immutable
class ConfigurationUpdate extends Equatable implements MachineUpdate {
  final MachineConfiguration configuration;
  final MachineDefinition definition;

  ConfigurationUpdate({
    required this.configuration,
    MachineDefinition? definition,
  }) : definition = definition ?? MachineDefinition();

  @override
  List<Object?> get props => [configuration, definition];
}

/// Single configuration setting update (`$N=value`).
@immutable
class ConfigurationSettingUpdate extends Equatable implements MachineUpdate {
  final int settingNumber;
  final String value;
  final String? description;

  const ConfigurationSettingUpdate({
    required this.settingNumber,
    required this.value,
    this.description,
  });

  @override
  List<Object?> get props => [settingNumber, value, description];
}

/// System information from `[MSG:]` bracket messages.
@immutable
class SystemInfoUpdate extends Equatable implements MachineUpdate {
  final Map<String, String> systemInfo;

  const SystemInfoUpdate({required this.systemInfo});

  @override
  List<Object?> get props => [systemInfo];
}

/// Firmware welcome banner.
@immutable
class FirmwareWelcomeUpdate extends Equatable implements MachineUpdate {
  final String welcomeMessage;
  final String? firmwareVersion;

  const FirmwareWelcomeUpdate({
    required this.welcomeMessage,
    this.firmwareVersion,
  });

  @override
  List<Object?> get props => [welcomeMessage, firmwareVersion];
}

/// Plugins detected from controller build info.
@immutable
class PluginsDetectedUpdate extends Equatable implements MachineUpdate {
  final List<String> plugins;

  const PluginsDetectedUpdate({required this.plugins});

  @override
  List<Object?> get props => [plugins];
}

/// NGC parameter fixture offset from `$#` response.
@immutable
class FixtureOffsetUpdate extends Equatable implements MachineUpdate {
  /// G-code number (e.g. 54 for G54, 28 for G28, 92 for G92). G59.1 to
  /// G59.3 carry 59 here and their sub-index in [subNumber].
  final int gCodeNumber;

  /// The sub-index of G59.1 (1), G59.2 (2), or G59.3 (3); null for every
  /// other code.
  final int? subNumber;

  /// Parsed XYZ offset.
  final Point offset;

  const FixtureOffsetUpdate({
    required this.gCodeNumber,
    this.subNumber,
    required this.offset,
  });

  /// WCS system number (0=G54, ..., 5=G59, 6=G59.1, ..., 8=G59.3). -1 if
  /// not a WCS.
  int get systemNumber =>
      isWorkCoordinateSystem ? gCodeNumber - 54 + (subNumber ?? 0) : -1;

  /// Whether this offset is a work coordinate system (G54–G59.3).
  bool get isWorkCoordinateSystem => gCodeNumber >= 54 && gCodeNumber <= 59;

  @override
  List<Object?> get props => [gCodeNumber, subNumber, offset];
}

/// Tool length offset update from `[TLO:value]` in `$#` response.
@immutable
class TloOffsetUpdate extends Equatable implements MachineUpdate {
  /// TLO value (Z-axis offset).
  final double offset;

  const TloOffsetUpdate({required this.offset});

  @override
  List<Object?> get props => [offset];
}

/// Controller facts a line the controller answered may have changed, so
/// a copy the app holds of them is out of date (§spec:derived-state).
///
/// The backend reads it off the line a reply answers. A consumer asks the
/// controller again for each fact named here rather than guessing the new
/// value from the line.
@immutable
class FactsStaleUpdate extends Equatable implements MachineUpdate {
  /// The settings the line wrote or tried to write. A refused write is
  /// named too: only the controller's answer says what the setting holds.
  final Set<int> settings;

  /// Whether the line may have changed any setting, as a restore of the
  /// defaults does.
  final bool allSettings;

  /// Whether the line may have changed a stored offset or position: a
  /// work offset, G28 or G30, G92, or the tool length offset.
  final bool offsets;

  /// Whether the line may have changed the parser's modal state.
  final bool parserState;

  const FactsStaleUpdate({
    this.settings = const {},
    this.allSettings = false,
    this.offsets = false,
    this.parserState = false,
  });

  /// Whether the update names no fact.
  bool get isEmpty =>
      settings.isEmpty && !allSettings && !offsets && !parserState;

  @override
  List<Object?> get props => [settings, allSettings, offsets, parserState];
}

/// A query whose answer refreshes a cached controller fact.
enum ControllerQuery {
  /// The stored offsets and positions.
  offsets,

  /// The table that describes each setting.
  settingsMetadata,

  /// The table of setting groups.
  settingsGroups,
}

/// The controller answered a query, so every line of its answer has
/// arrived (§spec:derived-state).
///
/// The controller answers lines in order, so the answer reflects every
/// line sent before the query. An offsets query the operator typed is
/// not reported: the app did not send it, so it may predate the change a
/// refresh asks about. A table query is reported whoever sent it, because
/// its answer delimits the table's lines either way.
@immutable
class QueryAnsweredUpdate extends Equatable implements MachineUpdate {
  final ControllerQuery query;

  const QueryAnsweredUpdate(this.query);

  @override
  List<Object?> get props => [query];
}

/// The controller answered a home command (§spec:homing).
///
/// A backend whose controller answers the command when the cycle ends
/// reports it: grblHAL answers `ok` after a cycle it ran and refuses one it
/// cannot run with an error. LinuxCNC's bridge answers a keyed home once
/// the command has finished and no joint is homing, and refuses one the
/// controller refused.
@immutable
class HomeCommandAnswered extends Equatable implements MachineUpdate {
  /// Whether the controller accepted the command.
  final bool accepted;

  /// The controller's error code for a refusal, null for an acceptance.
  final int? code;

  /// The controller's description of a refusal, null when it has none.
  final String? reason;

  /// The homing attempt whose command this answers
  /// ([HomingCommand.attempt]). A home no attempt sent, such as one typed
  /// at the console, is reported by no answer.
  final int attempt;

  const HomeCommandAnswered({
    required this.accepted,
    required this.attempt,
    this.code,
    this.reason,
  });

  @override
  List<Object?> get props => [accepted, code, reason, attempt];
}

/// The tool the controller reports as loaded, from its status report.
/// Zero is no tool.
@immutable
class ToolUpdate extends Equatable implements MachineUpdate {
  final int toolNumber;

  const ToolUpdate({required this.toolNumber});

  @override
  List<Object?> get props => [toolNumber];
}

/// Active G/M codes update from `$G` response.
@immutable
class CodesUpdate extends Equatable implements MachineUpdate {
  final ActiveCodes activeCodes;

  const CodesUpdate({required this.activeCodes});

  @override
  List<Object?> get props => [activeCodes];
}

/// The executing program line from a status report (grbl `Ln:`, LinuxCNC
/// `motion_line`).
@immutable
class LineNumberUpdate extends Equatable implements MachineUpdate {
  /// The 1-based executing line, or null when the controller reports that
  /// no line is executing. A controller that reports every snapshot (LinuxCNC)
  /// sends null rather than nothing, so a cursor it has dropped clears.
  final int? lineNumber;

  /// Whether motion has drained with execution held, without the
  /// controller naming the held line (§spec:program-execution, held line).
  /// The program counter then advances from [lineNumber] to the holding
  /// command after it. LinuxCNC reports it at a program pause; grblHAL
  /// names its held line through planner-drain inference instead.
  final bool held;

  /// Whether the controller's optional-stop switch is on, so an `M1` holds
  /// execution. The program counter lands on an `M1` at a [held] line only
  /// while it is (§spec:program-execution, held line).
  final bool optionalStop;

  const LineNumberUpdate({
    required this.lineNumber,
    this.held = false,
    this.optionalStop = false,
  });

  @override
  List<Object?> get props => [lineNumber, held, optionalStop];
}

/// The program the controller reports open (LinuxCNC `stat.file`)
/// (§spec:linuxcnc-program-execution, §spec:execution-pacing).
///
/// The loaded program is a projection of the controller's reported open-file
/// path, not of Rove's own selection: the controller is the executor, so its
/// status is the authority for what is loaded. Carries the controller-absolute
/// path, or the empty string when the controller reports no program open.
/// Emitted on every snapshot, so a program closed outside Rove (native GUI,
/// pendant, controller restart) stops gating the projection. grblHAL never
/// emits it (Rove is the executor there; it owns the loaded program as local
/// truth).
///
/// It carries the activity of the same snapshot. The activity also reaches
/// the run by the lifecycle, later than this report, so a run judged on the
/// open program reads the activity reported with it, not a copy of an
/// earlier one (§spec:derived-state).
@immutable
class LoadedProgramUpdate extends Equatable implements MachineUpdate {
  /// Controller-absolute path of the open program (LinuxCNC `stat.file`),
  /// empty when none is open.
  final String path;

  /// The machine's activity in the snapshot that reported [path].
  final ActivityState activity;

  const LoadedProgramUpdate({required this.path, required this.activity});

  @override
  List<Object?> get props => [path, activity];
}

/// Whether the controller reported the units its lengths are in
/// (LinuxCNC `linear_units`, §spec:linuxcnc-backend).
///
/// Emitted on every LinuxCNC snapshot. While [reported] is false the
/// backend carries no length the snapshot holds and refuses commands that
/// carry one. grblHAL never emits it: its lengths need no scale.
@immutable
class MachineUnitsUpdate extends Equatable implements MachineUpdate {
  final bool reported;

  const MachineUnitsUpdate({required this.reported});

  @override
  List<Object?> get props => [reported];
}

/// The interpreter read frontier — the line the controller's RS274NGC
/// interpreter is currently reading (§spec:linuxcnc-program-execution).
///
/// Distinct from [LineNumberUpdate], which carries the *executing* line.
/// The interpreter reads ahead of motion by a bounded depth, so the read
/// frontier leads the executing line. Program execution uses it as the
/// end-of-file test: an Idle reached with the frontier short of the last
/// program line is an abort, not completion. grblHAL never emits it (it
/// has no separate read-ahead line on the wire).
@immutable
class InterpreterReadLineUpdate extends Equatable implements MachineUpdate {
  /// The 1-based line the interpreter is reading, or null when the
  /// controller reports that it is reading none.
  final int? readLine;

  const InterpreterReadLineUpdate({required this.readLine});

  @override
  List<Object?> get props => [readLine];
}

/// Display-rate samples of the operator's pinned HAL nodes
/// (§spec:live-introspection, Full-rate value sampling): each pinned HAL
/// node name mapped to its value this frame, as read by the LinuxCNC
/// bridge with `hal.get_value`. The pinned region overlays these so the
/// watched values refresh at display rate while the rest of the Pins &
/// Signals list refreshes only at the slow bulk-walk rate. Empty when
/// nothing HAL-backed is pinned; grblHAL never emits it.
@immutable
class PinnedSampleUpdate extends Equatable implements MachineUpdate {
  final Map<String, String> values;

  const PinnedSampleUpdate({required this.values});

  @override
  List<Object?> get props => [values];
}

/// A controller message the backend parser did not recognize
/// (§spec:seam-correctness-testing).
///
/// A parser reports what it cannot read instead of returning nothing, so
/// a damaged or unexpected message is visible above the seam. [content]
/// is the message as received.
@immutable
class UnrecognizedMessageUpdate extends Equatable implements MachineUpdate {
  final String content;

  const UnrecognizedMessageUpdate({required this.content});

  @override
  List<Object?> get props => [content];
}

// ── Realtime State Types ─────────────────────────────────────────────
//
// Domain equivalents of protocol types used in cubit state. These carry
// the same data as the grblhal_protocol originals but live in the domain
// layer so application-layer cubits need not import the protocol package.

/// Buffer availability state (Bf: field from realtime reports).
@immutable
class BufferStatus extends Equatable {
  final int plannerBlocksAvailable;
  final int rxBytesAvailable;

  const BufferStatus({
    required this.plannerBlocksAvailable,
    required this.rxBytesAvailable,
  });

  @override
  List<Object?> get props => [plannerBlocksAvailable, rxBytesAvailable];

  @override
  String toString() =>
      'BufferStatus(blocks: $plannerBlocksAvailable, bytes: $rxBytesAvailable)';
}

/// Combined feed and spindle status (FS: field from realtime reports).
@immutable
class FeedSpindleStatus extends Equatable {
  final double feedRate;
  final double programmedSpindleRpm;
  final double? actualSpindleRpm;

  const FeedSpindleStatus({
    required this.feedRate,
    required this.programmedSpindleRpm,
    this.actualSpindleRpm,
  });

  @override
  List<Object?> get props => [feedRate, programmedSpindleRpm, actualSpindleRpm];

  @override
  String toString() =>
      'FeedSpindleStatus(feed: $feedRate, prog: $programmedSpindleRpm, '
      'actual: $actualSpindleRpm)';
}

/// Feed/rapid/spindle override percentages (Ov: field from realtime reports).
@immutable
class OverrideStatus extends Equatable {
  final int feedOverride;
  final int rapidsOverride;
  final int spindleOverride;

  const OverrideStatus({
    required this.feedOverride,
    required this.rapidsOverride,
    required this.spindleOverride,
  });

  @override
  List<Object?> get props => [feedOverride, rapidsOverride, spindleOverride];

  @override
  String toString() =>
      'OverrideStatus(feed: $feedOverride%, rapid: $rapidsOverride%, '
      'spindle: $spindleOverride%)';
}
