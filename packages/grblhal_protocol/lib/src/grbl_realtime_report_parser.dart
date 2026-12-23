import 'package:equatable/equatable.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import 'machine_status.dart';
import 'parsed_position.dart';
import 'status_subcode.dart';

final _log = Logger('GrblRealtimeReportParser');

/// Dedicated parser for grblHAL realtime reports
///
/// Handles comprehensive parsing of all grblHAL realtime report fields according to:
/// https://github.com/grblHAL/core/wiki/Report-extensions#realtime-report
class GrblRealtimeReportParser {
  /// Parse a complete grblHAL realtime report
  /// Format: &lt;Status|MPos:x,y,z|WPos:x,y,z|{optional fields}&gt;
  RealtimeReportResult? parseRealtimeReport(String content) {
    // Validate realtime report format
    if (!content.startsWith('<') || !content.endsWith('>')) {
      return null;
    }

    try {
      final reportContent = content.substring(1, content.length - 1);
      final parts = reportContent.split('|');

      if (parts.isEmpty) {
        return null;
      }

      // Parse machine status (required first field)
      final statusString = parts[0];
      final statusRecord = _parseStatusString(statusString);

      if (statusRecord == null) {
        _log.warning(
          'Failed to parse machine status from realtime report: $statusString',
        );

        return null;
      }

      final (machineStatus, statusSubcode) = statusRecord;

      // Parse all optional fields
      ParsedPosition? machinePosition;
      ParsedPosition? workPosition;
      ParsedPosition? workCoordinateOffsets;
      BufferStatus? bufferStatus;
      FeedSpindleStatus? feedSpindleStatus;
      int? lineNumber;
      PinSignals? pinSignals;
      WorkCoordinateSystem? workCoordinateSystem;
      OverrideStatus? overrides;
      AccessoryStatus? accessoryStatus;
      bool? mpgMode;
      bool? homed;
      bool? diameterMode;
      String? scaledAxes;
      bool? toolLengthReference;
      String? firmware;
      String? inputResult;
      int? toolNumber;

      // Parse each field based on its prefix using enhanced enum
      for (int i = 1; i < parts.length; i++) {
        final part = parts[i];
        final fieldType = GrblRealtimeField.fromPrefix(part);

        switch (fieldType) {
          case .machinePosition:
            machinePosition = _parseCoordinates(part, 'MPos:');
          case .workPosition:
            workPosition = _parseCoordinates(part, 'WPos:');
          case .workCoordinateOffsets:
            workCoordinateOffsets = _parseCoordinates(part, 'WCO:');
          case .bufferStatus:
            bufferStatus = _parseBufferStatus(part);
          case .feedSpindleStatus:
            feedSpindleStatus = _parseFeedSpindleStatus(part);
          case .lineNumber:
            lineNumber = _parseLineNumber(part);
          case .pinSignals:
            pinSignals = _parsePinSignals(part);
          case .workCoordinateSystem:
            workCoordinateSystem = _parseWorkCoordinateSystem(part);
          case .overrides:
            overrides = _parseOverrides(part);
          case .accessoryStatus:
            accessoryStatus = _parseAccessoryStatus(part);
          case .mpgMode:
            mpgMode = _parseBooleanField(part, 'MPG:');
          case .homed:
            // `H:1,7` follows the flag with the per-axis homed mask when
            // single-axis homing is enabled; the flag covers every axis
            // the homing cycle homes.
            homed = _parseBooleanField(part.split(',').first, 'H:');
          case .diameterMode:
            diameterMode = _parseBooleanField(part, 'D:');
          case .scaledAxes:
            scaledAxes = _parseStringField(part, 'Sc:');
          case .toolLengthReference:
            toolLengthReference = _parseBooleanField(part, 'TLR:');
          case .firmware:
            firmware = _parseStringField(part, 'FW:');
          case .inputResult:
            inputResult = _parseStringField(part, 'In:');
          case .toolNumber:
            toolNumber = int.tryParse(part.substring('T:'.length));
          case null:
          // Unknown field
        }
      }

      return RealtimeReportResult(
        status: machineStatus,
        subcode: statusSubcode,
        machinePosition: machinePosition,
        workPosition: workPosition,
        workCoordinateOffsets: workCoordinateOffsets,
        bufferStatus: bufferStatus,
        feedSpindleStatus: feedSpindleStatus,
        lineNumber: lineNumber,
        pinSignals: pinSignals,
        workCoordinateSystem: workCoordinateSystem,
        overrides: overrides,
        accessoryStatus: accessoryStatus,
        mpgMode: mpgMode,
        homed: homed,
        diameterMode: diameterMode,
        scaledAxes: scaledAxes,
        toolLengthReference: toolLengthReference,
        firmware: firmware,
        inputResult: inputResult,
        toolNumber: toolNumber,
      );
    } on Exception catch (e) {
      _log.severe('Failed to parse realtime report: $content', e);

      return null;
    }
  }

  /// Parse machine status string handling substatus parameters.
  ///
  /// Returns a record of (MachineStatus, StatusSubcode?) or null if the
  /// status string is unrecognized. The subcode is extracted from formats
  /// like `Alarm:11`, `Hold:0`, `Door:3`.
  (MachineStatus, StatusSubcode?)? _parseStatusString(String statusString) {
    final parts = statusString.split(':');
    final baseStatus = parts[0].toLowerCase();
    final subcodeInt = parts.length > 1 ? int.tryParse(parts[1]) : null;

    final MachineStatus? status;
    switch (baseStatus) {
      case 'idle':
        status = .idle;
      case 'run':
        status = .running;
      case 'hold':
        status = .hold;
      case 'jog':
        status = .jogging;
      case 'alarm':
        status = .alarm;
      case 'door':
        status = .door;
      case 'check':
        status = .check;
      case 'home':
        status = .homing;
      case 'sleep':
        status = .sleep;
      case 'tool':
        status = .tool;
      default:
        _log.warning('Unknown machine status: $statusString');
        return null;
    }

    final StatusSubcode? subcode;
    if (subcodeInt != null) {
      subcode = switch (status) {
        .alarm => AlarmSubcode.fromCode(subcodeInt),
        .hold => switch (HoldPhase.fromCode(subcodeInt)) {
          final phase? => HoldSubcode(phase),
          null => null,
        },
        .door => switch (DoorPhase.fromCode(subcodeInt)) {
          final phase? => DoorSubcode(phase),
          null => null,
        },
        _ => null,
      };
    } else {
      subcode = null;
    }

    return (status, subcode);
  }

  /// Parse coordinate values from MPos:, WPos:, or WCO: fields
  ParsedPosition? _parseCoordinates(String part, String prefix) {
    if (!part.startsWith(prefix)) {
      return null;
    }

    final coordString = part.substring(prefix.length);
    final coords = coordString.split(',');

    if (coords.length >= 2) {
      try {
        final x = double.parse(coords[0]);
        final y = double.parse(coords[1]);
        final z = coords.length >= 3 ? double.parse(coords[2]) : 0.0;

        return ParsedPosition(x: x, y: y, z: z);
      } on FormatException catch (e) {
        _log.warning('Failed to parse coordinates from $part: $e');

        return null;
      }
    }

    return null;
  }

  /// Parse buffer status (Bf:blocks,bytes)
  BufferStatus? _parseBufferStatus(String part) {
    if (!part.startsWith('Bf:')) {
      return null;
    }

    try {
      final values = part.substring(3).split(',');
      if (values.length >= 2) {
        final blocks = int.parse(values[0]);
        final bytes = int.parse(values[1]);

        return BufferStatus(
          plannerBlocksAvailable: blocks,
          rxBytesAvailable: bytes,
        );
      }
    } on FormatException catch (e) {
      _log.warning('Failed to parse buffer status from $part: $e');
    }

    return null;
  }

  /// Parse feed and spindle status (FS:feed,prog_rpm,actual_rpm)
  FeedSpindleStatus? _parseFeedSpindleStatus(String part) {
    if (!part.startsWith('FS:')) {
      return null;
    }

    try {
      final values = part.substring(3).split(',');
      if (values.length >= 2) {
        final feedRate = double.parse(values[0]);
        final programmedRpm = double.parse(values[1]);
        final actualRpm = values.length >= 3
            ? double.tryParse(values[2])
            : null;

        return FeedSpindleStatus(
          feedRate: feedRate,
          programmedSpindleRpm: programmedRpm,
          actualSpindleRpm: actualRpm,
        );
      }
    } on FormatException catch (e) {
      _log.warning('Failed to parse feed/spindle status from $part: $e');
    }

    return null;
  }

  /// Parse line number (Ln:number)
  int? _parseLineNumber(String part) {
    if (!part.startsWith('Ln:')) {
      return null;
    }

    try {
      return int.parse(part.substring(3));
    } on FormatException catch (e) {
      _log.warning('Failed to parse line number from $part: $e');

      return null;
    }
  }

  /// Parse pin signals (Pn:XYZPDHRS...) using factory constructor
  PinSignals? _parsePinSignals(String part) {
    if (!part.startsWith('Pn:')) {
      return null;
    }

    return PinSignals.fromSignals(part.substring(3));
  }

  /// Parse work coordinate system (`WCS:G54` to `WCS:G59.3`).
  ///
  /// A word that names no system yields null, so the report carries no
  /// system and the last reported one stands.
  WorkCoordinateSystem? _parseWorkCoordinateSystem(String part) {
    final word = part.substring(
      GrblRealtimeField.workCoordinateSystem.prefix.length,
    );
    final systemNumber = WorkCoordinateSystem.names.indexOf(word);
    if (systemNumber < 0) {
      _log.warning('Unknown work coordinate system in $part');
      return null;
    }
    return WorkCoordinateSystem(systemNumber: systemNumber);
  }

  /// Parse override percentages (Ov:feed,rapids,spindle)
  OverrideStatus? _parseOverrides(String part) {
    if (!part.startsWith('Ov:')) {
      return null;
    }

    try {
      final values = part.substring(3).split(',');
      if (values.length >= 3) {
        return OverrideStatus(
          feedOverride: int.parse(values[0]),
          rapidsOverride: int.parse(values[1]),
          spindleOverride: int.parse(values[2]),
        );
      }
    } on FormatException catch (e) {
      _log.warning('Failed to parse overrides from $part: $e');
    }

    return null;
  }

  /// Parse accessory status (A:SCFM) using enhanced enum for type safety
  AccessoryStatus? _parseAccessoryStatus(String part) {
    if (!part.startsWith('A:')) return null;

    return AccessoryStatus.fromStatus(part.substring(2));
  }

  /// Parse boolean field (0|1)
  bool? _parseBooleanField(String part, String prefix) {
    if (!part.startsWith(prefix)) {
      return null;
    }

    final value = part.substring(prefix.length);

    return value == '1' || value.toLowerCase() == 'true';
  }

  /// Parse string field
  String? _parseStringField(String part, String prefix) {
    if (!part.startsWith(prefix)) {
      return null;
    }

    return part.substring(prefix.length);
  }
}

/// Enhanced enum for GRBL realtime report field types with exhaustive matching
enum GrblRealtimeField {
  machinePosition('MPos:'),
  workPosition('WPos:'),
  workCoordinateOffsets('WCO:'),
  bufferStatus('Bf:'),
  feedSpindleStatus('FS:'),
  lineNumber('Ln:'),
  pinSignals('Pn:'),
  workCoordinateSystem('WCS:'),
  overrides('Ov:'),
  accessoryStatus('A:'),
  mpgMode('MPG:'),
  homed('H:'),
  diameterMode('D:'),
  scaledAxes('Sc:'),
  toolLengthReference('TLR:'),
  firmware('FW:'),
  inputResult('In:'),
  toolNumber('T:');

  const GrblRealtimeField(this.prefix);

  /// The string prefix that identifies this field type in GRBL reports
  final String prefix;

  /// Identifies the field type from a report part string
  /// Returns null if the prefix is not recognized
  static GrblRealtimeField? fromPrefix(String part) {
    for (final field in GrblRealtimeField.values) {
      if (part.startsWith(field.prefix)) {
        return field;
      }
    }

    return null;
  }
}

/// Buffer status information from realtime reports (Bf: field)
class BufferStatus {
  final int plannerBlocksAvailable;
  final int rxBytesAvailable;

  const BufferStatus({
    required this.plannerBlocksAvailable,
    required this.rxBytesAvailable,
  });

  @override
  String toString() =>
      'BufferStatus(blocks: $plannerBlocksAvailable, bytes: $rxBytesAvailable)';
}

/// Feed and spindle status information from realtime reports (FS: field)
class FeedSpindleStatus {
  final double feedRate;
  final double programmedSpindleRpm;
  final double? actualSpindleRpm; // Optional 3rd value

  const FeedSpindleStatus({
    required this.feedRate,
    required this.programmedSpindleRpm,
    this.actualSpindleRpm,
  });

  @override
  String toString() =>
      'FeedSpindleStatus(feed: $feedRate, prog: $programmedSpindleRpm, actual: $actualSpindleRpm)';
}

/// Pin signal types for PinSignals class
/// Reference: https://github.com/grblHAL/core/wiki/Report-extensions
enum _PinSignalType {
  // Axis limit switches
  xLimit('X', 'X-axis limit switch'),
  yLimit('Y', 'Y-axis limit switch'),
  zLimit('Z', 'Z-axis limit switch'),
  aLimit('A', 'A-axis limit switch'),
  bLimit('B', 'B-axis limit switch'),
  cLimit('C', 'C-axis limit switch'),
  uLimit('U', 'U-axis limit switch'),
  vLimit('V', 'V-axis limit switch'),
  wLimit('W', 'W-axis limit switch'),

  // Probe signals
  probeTriggered('P', 'Probe triggered'),
  probeDisconnected('O', 'Probe disconnected'),

  // Control switches
  door('D', 'Door switch'),
  reset('R', 'Reset switch'),
  hold('H', 'Feed hold switch'),
  cycleStart('S', 'Cycle start switch'),
  eStop('E', 'E-Stop switch'),
  blockDelete('L', 'Block delete switch'),
  optionalStop('T', 'Optional program stop switch'),

  // Motor signals
  motorWarning('M', 'Motor warning'),
  motorFault('F', 'Motor fault'),

  // Other
  singleStep('Q', 'Single step blocks');

  const _PinSignalType(this.character, this.description);

  /// The character that represents this signal in the Pn: field
  final String character;

  /// Human-readable description of what this signal means
  final String description;

  /// Check if this signal is present in the signals string
  bool isPresentIn(String signals) => signals.contains(character);
}

/// Pin signal status from realtime reports (Pn: field)
class PinSignals {
  final bool xLimit;
  final bool yLimit;
  final bool zLimit;
  final bool aLimit;
  final bool bLimit;
  final bool cLimit;
  final bool uLimit;
  final bool vLimit;
  final bool wLimit;
  final bool probe;
  final bool probeDisconnected;
  final bool door;
  final bool hold;
  final bool reset;
  final bool safetyDoor;
  final bool cycleStart;
  final bool eStop;
  final bool blockDelete;
  final bool optionalStop;
  final bool motorWarning;
  final bool motorFault;
  final bool singleStep;
  final String rawSignals;

  const PinSignals({
    required this.xLimit,
    required this.yLimit,
    required this.zLimit,
    this.aLimit = false,
    this.bLimit = false,
    this.cLimit = false,
    this.uLimit = false,
    this.vLimit = false,
    this.wLimit = false,
    required this.probe,
    this.probeDisconnected = false,
    required this.door,
    required this.hold,
    required this.reset,
    required this.safetyDoor,
    required this.cycleStart,
    this.eStop = false,
    this.blockDelete = false,
    this.optionalStop = false,
    this.motorWarning = false,
    this.motorFault = false,
    this.singleStep = false,
    required this.rawSignals,
  });

  /// Factory constructor to parse pin signals from grblHAL signals string
  factory PinSignals.fromSignals(String signals) {
    final doorSignal = _PinSignalType.door.isPresentIn(signals);

    return PinSignals(
      xLimit: _PinSignalType.xLimit.isPresentIn(signals),
      yLimit: _PinSignalType.yLimit.isPresentIn(signals),
      zLimit: _PinSignalType.zLimit.isPresentIn(signals),
      aLimit: _PinSignalType.aLimit.isPresentIn(signals),
      bLimit: _PinSignalType.bLimit.isPresentIn(signals),
      cLimit: _PinSignalType.cLimit.isPresentIn(signals),
      uLimit: _PinSignalType.uLimit.isPresentIn(signals),
      vLimit: _PinSignalType.vLimit.isPresentIn(signals),
      wLimit: _PinSignalType.wLimit.isPresentIn(signals),
      probe: _PinSignalType.probeTriggered.isPresentIn(signals),
      probeDisconnected: _PinSignalType.probeDisconnected.isPresentIn(signals),
      door: doorSignal,
      hold: _PinSignalType.hold.isPresentIn(signals),
      reset: _PinSignalType.reset.isPresentIn(signals),
      safetyDoor: doorSignal, // Same as door per grblHAL
      cycleStart: _PinSignalType.cycleStart.isPresentIn(
        signals,
      ), // Uses 'S' not 'C'
      eStop: _PinSignalType.eStop.isPresentIn(signals),
      blockDelete: _PinSignalType.blockDelete.isPresentIn(signals),
      optionalStop: _PinSignalType.optionalStop.isPresentIn(signals),
      motorWarning: _PinSignalType.motorWarning.isPresentIn(signals),
      motorFault: _PinSignalType.motorFault.isPresentIn(signals),
      singleStep: _PinSignalType.singleStep.isPresentIn(signals),
      rawSignals: signals,
    );
  }

  @override
  String toString() => 'PinSignals($rawSignals)';
}

/// Work coordinate system identifier from realtime reports (WCS: field)
class WorkCoordinateSystem {
  /// The words grblHAL writes for each system, indexed by system number
  /// (`gcode.c`, `gc_coord_system_to_str`).
  static const List<String> names = [
    'G54',
    'G55',
    'G56',
    'G57',
    'G58',
    'G59',
    'G59.1',
    'G59.2',
    'G59.3',
  ];

  final int systemNumber; // G54=0, ..., G59=5, G59.1=6, ..., G59.3=8

  const WorkCoordinateSystem({required this.systemNumber})
    : assert(
        systemNumber >= 0 && systemNumber < names.length,
        'systemNumber names no work coordinate system',
      );

  String get gCodeName => names[systemNumber];

  @override
  String toString() => 'WorkCoordinateSystem($gCodeName)';
}

/// Override percentages from realtime reports (Ov: field)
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
      'OverrideStatus(feed: $feedOverride%, rapids: $rapidsOverride%, spindle: $spindleOverride%)';
}

/// Accessory status signals for AccessoryStatus class
enum _AccessorySignalType {
  spindleOn('S', 'Spindle on (clockwise unless C present)'),
  spindleCounterClockwise('C', 'Spindle counter-clockwise'),
  floodCoolant('F', 'Flood coolant'),
  mistCoolant('M', 'Mist coolant');

  const _AccessorySignalType(this.character, this.description);

  /// The character that represents this signal in the A: field
  final String character;

  /// Human-readable description of what this signal means
  final String description;

  /// Check if this signal is present in the status string
  bool isPresentIn(String status) => status.contains(character);
}

/// Accessory status from realtime reports (A: field)
class AccessoryStatus {
  final bool spindleClockwise;
  final bool spindleCounterclockwise;
  final bool floodCoolant;
  final bool mistCoolant;
  final String rawStatus;

  const AccessoryStatus({
    required this.spindleClockwise,
    required this.spindleCounterclockwise,
    required this.floodCoolant,
    required this.mistCoolant,
    required this.rawStatus,
  });

  /// Factory constructor to parse accessory status from grblHAL status string
  factory AccessoryStatus.fromStatus(String status) {
    final hasSpindle = _AccessorySignalType.spindleOn.isPresentIn(status);
    final hasCounterClockwise = _AccessorySignalType.spindleCounterClockwise
        .isPresentIn(status);

    return AccessoryStatus(
      spindleClockwise: hasSpindle && !hasCounterClockwise,
      spindleCounterclockwise: hasCounterClockwise,
      floodCoolant: _AccessorySignalType.floodCoolant.isPresentIn(status),
      mistCoolant: _AccessorySignalType.mistCoolant.isPresentIn(status),
      rawStatus: status,
    );
  }

  @override
  String toString() => 'AccessoryStatus($rawStatus)';
}

/// Comprehensive realtime report result containing all parsed fields
class RealtimeReportResult {
  final MachineStatus status;
  final StatusSubcode? subcode;

  // Position data
  // Relative to the machine home
  final ParsedPosition? machinePosition;
  // Relative to the current WCS
  final ParsedPosition? workPosition;

  final ParsedPosition? workCoordinateOffsets;

  // Buffer and performance data
  final BufferStatus? bufferStatus;
  final FeedSpindleStatus? feedSpindleStatus;
  final int? lineNumber;

  // System status
  final PinSignals? pinSignals;
  final WorkCoordinateSystem? workCoordinateSystem;
  final OverrideStatus? overrides;
  final AccessoryStatus? accessoryStatus;

  // Extended status flags
  final bool? mpgMode;

  /// Whether every axis the homing cycle homes is homed (`H:`). Null
  /// when the report omits it: grblHAL reports it when it changes.
  final bool? homed;
  final bool? diameterMode;
  final String? scaledAxes;
  final bool? toolLengthReference;
  final String? firmware;
  final String? inputResult;

  /// The loaded tool, which grblHAL reports after a tool change and in a
  /// complete report. Zero is no tool.
  final int? toolNumber;

  const RealtimeReportResult({
    required this.status,
    this.subcode,
    this.machinePosition,
    this.workPosition,
    this.workCoordinateOffsets,
    this.bufferStatus,
    this.feedSpindleStatus,
    this.lineNumber,
    this.pinSignals,
    this.workCoordinateSystem,
    this.overrides,
    this.accessoryStatus,
    this.mpgMode,
    this.homed,
    this.diameterMode,
    this.scaledAxes,
    this.toolLengthReference,
    this.firmware,
    this.inputResult,
    this.toolNumber,
  });

  @override
  bool operator ==(Object other) {
    if (other is! RealtimeReportResult) return false;

    // Compare all standard fields
    if (status != other.status ||
        subcode != other.subcode ||
        machinePosition != other.machinePosition ||
        workPosition != other.workPosition ||
        bufferStatus?.plannerBlocksAvailable !=
            other.bufferStatus?.plannerBlocksAvailable ||
        bufferStatus?.rxBytesAvailable !=
            other.bufferStatus?.rxBytesAvailable ||
        feedSpindleStatus?.feedRate != other.feedSpindleStatus?.feedRate ||
        feedSpindleStatus?.programmedSpindleRpm !=
            other.feedSpindleStatus?.programmedSpindleRpm ||
        feedSpindleStatus?.actualSpindleRpm !=
            other.feedSpindleStatus?.actualSpindleRpm ||
        lineNumber != other.lineNumber ||
        pinSignals?.rawSignals != other.pinSignals?.rawSignals ||
        workCoordinateSystem?.systemNumber !=
            other.workCoordinateSystem?.systemNumber ||
        accessoryStatus?.rawStatus != other.accessoryStatus?.rawStatus ||
        mpgMode != other.mpgMode ||
        homed != other.homed ||
        diameterMode != other.diameterMode ||
        scaledAxes != other.scaledAxes ||
        toolLengthReference != other.toolLengthReference ||
        firmware != other.firmware ||
        inputResult != other.inputResult ||
        toolNumber != other.toolNumber) {
      return false;
    }

    // Special wildcard logic for WCO: null matches any value
    if (workCoordinateOffsets != null && other.workCoordinateOffsets != null) {
      if (workCoordinateOffsets != other.workCoordinateOffsets) return false;
    }
    // If either is null, they match (wildcard behavior)

    // Special wildcard logic for overrides: null matches any value
    if (overrides != null && other.overrides != null) {
      if (overrides != other.overrides) return false;
    }
    // If either is null, they match (wildcard behavior)

    return true;
  }

  @override
  int get hashCode {
    // Use a stable hash that doesn't include wildcarded fields (WCO/overrides)
    // This ensures objects that could be equal have the same hash
    return Object.hashAll([
      status,
      subcode,
      machinePosition,
      workPosition,
      bufferStatus?.plannerBlocksAvailable,
      bufferStatus?.rxBytesAvailable,
      feedSpindleStatus?.feedRate,
      feedSpindleStatus?.programmedSpindleRpm,
      feedSpindleStatus?.actualSpindleRpm,
      lineNumber,
      pinSignals?.rawSignals,
      workCoordinateSystem?.systemNumber,
      accessoryStatus?.rawStatus,
      mpgMode,
      homed,
      diameterMode,
      scaledAxes,
      toolLengthReference,
      firmware,
      inputResult,
      toolNumber,
      // Exclude workCoordinateOffsets and overrides from hash due to wildcard logic
    ]);
  }

  @override
  String toString() =>
      'RealtimeReportResult(status: $status, fields: ${_countNonNullFields()})';

  int _countNonNullFields() {
    int count = 0;
    if (subcode != null) count++;
    if (machinePosition != null) count++;
    if (workPosition != null) count++;
    if (bufferStatus != null) count++;
    if (feedSpindleStatus != null) count++;
    if (pinSignals != null) count++;
    if (overrides != null) count++;
    if (accessoryStatus != null) count++;

    return count;
  }
}
