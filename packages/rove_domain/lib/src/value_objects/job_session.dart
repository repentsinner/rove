import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:meta/meta.dart';

/// Execution state of a job session.
enum JobExecutionState {
  /// Job is actively streaming commands.
  running,

  /// Job is paused (feed hold or operator pause).
  paused,

  /// Job was stopped by the operator.
  stopped,

  /// Job completed successfully (all commands acknowledged).
  completed,

  /// Job interrupted by an alarm condition.
  alarm,
}

/// Persisted snapshot of an in-progress or interrupted job.
///
/// Captures enough state to validate whether a job can be resumed after
/// a disconnect or app restart. The controller is identified by a stable
/// hash of connection URL + build info response (`controllerId`), allowing
/// detection of controller swaps between sessions.
///
/// WCO (Work Coordinate Offset) is snapshotted at session creation so the
/// reconnect-validation service can detect G92 or fixture changes that
/// occurred outside the sender.
@immutable
class JobSession extends Equatable {
  /// Unique identifier for this session (UUID).
  final String sessionId;

  /// Stable controller identity (hash of connection URL + build info).
  final String controllerId;

  /// Path to the G-code file being executed.
  final String filePath;

  /// Content hash of the G-code file at session start.
  final String fileContentHash;

  /// Zero-based index of the last command acknowledged by the controller.
  final int lastAcknowledgedIndex;

  /// Last reported line number from `Ln:` status reports.
  final int lastReportedLineNumber;

  /// Active work coordinate system at session creation.
  final WorkCoordinateSystem activeCoordinateSystem;

  /// Work Coordinate Offset snapshot at session creation.
  final Point wco;

  /// Current execution state of the job.
  final JobExecutionState executionState;

  /// When this session was first created.
  final DateTime createdAt;

  /// When this session was last updated (progress, state change).
  final DateTime updatedAt;

  JobSession({
    required this.sessionId,
    required this.controllerId,
    required this.filePath,
    required this.fileContentHash,
    required this.lastAcknowledgedIndex,
    required this.lastReportedLineNumber,
    required this.activeCoordinateSystem,
    required this.wco,
    required this.executionState,
    required this.createdAt,
    required this.updatedAt,
  }) {
    if (sessionId.isEmpty) {
      throw ArgumentError.value(sessionId, 'sessionId', 'must not be empty');
    }
    if (controllerId.isEmpty) {
      throw ArgumentError.value(
        controllerId,
        'controllerId',
        'must not be empty',
      );
    }
    if (filePath.isEmpty) {
      throw ArgumentError.value(filePath, 'filePath', 'must not be empty');
    }
    if (fileContentHash.isEmpty) {
      throw ArgumentError.value(
        fileContentHash,
        'fileContentHash',
        'must not be empty',
      );
    }
    if (lastAcknowledgedIndex < 0) {
      throw ArgumentError.value(
        lastAcknowledgedIndex,
        'lastAcknowledgedIndex',
        'must be non-negative',
      );
    }
    if (lastReportedLineNumber < 0) {
      throw ArgumentError.value(
        lastReportedLineNumber,
        'lastReportedLineNumber',
        'must be non-negative',
      );
    }
  }

  /// Create a copy with optional field overrides.
  JobSession copyWith({
    String? sessionId,
    String? controllerId,
    String? filePath,
    String? fileContentHash,
    int? lastAcknowledgedIndex,
    int? lastReportedLineNumber,
    WorkCoordinateSystem? activeCoordinateSystem,
    Point? wco,
    JobExecutionState? executionState,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return JobSession(
      sessionId: sessionId ?? this.sessionId,
      controllerId: controllerId ?? this.controllerId,
      filePath: filePath ?? this.filePath,
      fileContentHash: fileContentHash ?? this.fileContentHash,
      lastAcknowledgedIndex:
          lastAcknowledgedIndex ?? this.lastAcknowledgedIndex,
      lastReportedLineNumber:
          lastReportedLineNumber ?? this.lastReportedLineNumber,
      activeCoordinateSystem:
          activeCoordinateSystem ?? this.activeCoordinateSystem,
      wco: wco ?? this.wco,
      executionState: executionState ?? this.executionState,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  /// Serialize to a JSON-compatible map.
  Map<String, dynamic> toJson() {
    return {
      'sessionId': sessionId,
      'controllerId': controllerId,
      'filePath': filePath,
      'fileContentHash': fileContentHash,
      'lastAcknowledgedIndex': lastAcknowledgedIndex,
      'lastReportedLineNumber': lastReportedLineNumber,
      'activeCoordinateSystem': activeCoordinateSystem.gCodeName,
      'wco': {'x': wco.x, 'y': wco.y, 'z': wco.z},
      'executionState': executionState.name,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
    };
  }

  /// Deserialize from a JSON-compatible map.
  factory JobSession.fromJson(Map<String, dynamic> json) {
    final wcoJson = json['wco'] as Map<String, dynamic>;

    return JobSession(
      sessionId: json['sessionId'] as String,
      controllerId: json['controllerId'] as String,
      filePath: json['filePath'] as String,
      fileContentHash: json['fileContentHash'] as String,
      lastAcknowledgedIndex: json['lastAcknowledgedIndex'] as int,
      lastReportedLineNumber: json['lastReportedLineNumber'] as int,
      activeCoordinateSystem: _coordinateSystemFromJson(
        json['activeCoordinateSystem'],
      ),
      wco: Point.xyz(
        (wcoJson['x'] as num).toDouble(),
        (wcoJson['y'] as num).toDouble(),
        (wcoJson['z'] as num).toDouble(),
      ),
      executionState: JobExecutionState.values.byName(
        json['executionState'] as String,
      ),
      createdAt: DateTime.parse(json['createdAt'] as String),
      updatedAt: DateTime.parse(json['updatedAt'] as String),
    );
  }

  /// Reads the stored G-code word back into its system, throwing a
  /// [FormatException] that names a value naming no system, so a corrupt
  /// session fails to load rather than resuming in the wrong system.
  static WorkCoordinateSystem _coordinateSystemFromJson(Object? value) {
    final wcs = value is String
        ? WorkCoordinateSystem.fromGCodeName(value)
        : null;
    if (wcs == null) {
      throw FormatException("Unknown active coordinate system '$value'");
    }
    return wcs;
  }

  @override
  List<Object?> get props => [
    sessionId,
    controllerId,
    filePath,
    fileContentHash,
    lastAcknowledgedIndex,
    lastReportedLineNumber,
    activeCoordinateSystem,
    wco,
    executionState,
    createdAt,
    updatedAt,
  ];

  @override
  String toString() =>
      'JobSession($sessionId, state: ${executionState.name}, '
      'acked: $lastAcknowledgedIndex, ln: $lastReportedLineNumber)';
}
