import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

import 'alarm_code.dart';
import 'machine_command.dart';

/// Machine alarm entity representing alarm conditions
@immutable
class MachineAlarm extends Equatable {
  final int code;
  final String? name;
  final String? description;
  final int? groupId;
  final DateTime detectedAt;
  final bool isActive;
  final DateTime? clearedAt;

  const MachineAlarm({
    required this.code,
    this.name,
    this.description,
    this.groupId,
    required this.detectedAt,
    this.isActive = true,
    this.clearedAt,
  });

  /// Create MachineAlarm with validation
  factory MachineAlarm.create({
    required int code,
    String? name,
    String? description,
    int? groupId,
    required DateTime detectedAt,
    bool isActive = true,
    DateTime? clearedAt,
  }) {
    // Validate alarm code is non-negative
    if (code < 0) {
      throw ArgumentError('Alarm code must be non-negative');
    }

    // Validate cleared time is after detected time
    if (clearedAt != null && clearedAt.isBefore(detectedAt)) {
      throw ArgumentError('Cleared time must be after detected time');
    }

    // Validate inactive alarms have cleared time
    if (!isActive && clearedAt == null) {
      throw ArgumentError('Inactive alarms must have a cleared time');
    }

    return MachineAlarm(
      code: code,
      name: name,
      description: description,
      groupId: groupId,
      detectedAt: detectedAt,
      isActive: isActive,
      clearedAt: clearedAt,
    );
  }

  @override
  List<Object?> get props => [
    code,
    name,
    description,
    groupId,
    detectedAt,
    isActive,
    clearedAt,
  ];

  MachineAlarm copyWith({
    int? code,
    String? name,
    String? description,
    int? groupId,
    DateTime? detectedAt,
    bool? isActive,
    DateTime? clearedAt,
  }) {
    return MachineAlarm(
      code: code ?? this.code,
      name: name ?? this.name,
      description: description ?? this.description,
      groupId: groupId ?? this.groupId,
      detectedAt: detectedAt ?? this.detectedAt,
      isActive: isActive ?? this.isActive,
      clearedAt: clearedAt ?? this.clearedAt,
    );
  }

  /// Typed alarm code for switch-safe handling.
  AlarmCode get alarmCode => AlarmCode.fromCode(code);

  /// Determine severity based on alarm code.
  AlarmSeverity get severity => switch (alarmCode) {
    AlarmCode.hardLimit || AlarmCode.softLimit || AlarmCode.eStop => .critical,
    AlarmCode.homingRequired => .warning,
    _ => .error,
  };

  /// Determine recommended recovery action based on alarm code.
  RecoveryAction get recommendedAction {
    if (alarmCode.isHomingRequired) return .home;
    return switch (alarmCode) {
      AlarmCode.softLimit || AlarmCode.eStop => .unlock,
      _ => .reset,
    };
  }

  /// Calculate duration for cleared alarms
  Duration? get duration {
    if (isActive || clearedAt == null) {
      return null;
    }

    return clearedAt!.difference(detectedAt);
  }

  /// Get display name with fallback
  String get displayName {
    return name ?? 'Alarm $code';
  }

  /// Get display description with fallback
  String get displayDescription {
    return description ?? 'Alarm code $code occurred';
  }

  /// Clear the alarm
  MachineAlarm clear(DateTime clearTime) {
    if (!isActive) {
      throw StateError('Cannot clear an already cleared alarm');
    }

    return copyWith(isActive: false, clearedAt: clearTime);
  }

  @override
  String toString() {
    final status = isActive ? 'active' : 'cleared';

    return 'Alarm $code: $displayName ($status)';
  }
}

/// Severity levels for machine alarms
enum AlarmSeverity {
  info,
  warning,
  error,
  critical,
  fatal;

  /// Display name for UI
  String get displayName {
    switch (this) {
      case .info:
        return 'Info';
      case .warning:
        return 'Warning';
      case .error:
        return 'Error';
      case .critical:
        return 'Critical';
      case .fatal:
        return 'Fatal';
    }
  }

  /// Icon for UI display
  String get icon {
    switch (this) {
      case .info:
        return 'ℹ️';
      case .warning:
        return '⚠️';
      case .error:
        return '❌';
      case .critical:
        return '🚨';
      case .fatal:
        return '💀';
    }
  }
}

/// Recovery actions for alarm conditions
enum RecoveryAction {
  none,
  unlock,
  home,
  reset,
  manual;

  /// Display name for UI
  String get displayName {
    switch (this) {
      case .none:
        return 'No Action Required';
      case .unlock:
        return 'Unlock Machine';
      case .home:
        return 'Home Machine';
      case .reset:
        return 'Soft Reset';
      case .manual:
        return 'Manual Intervention';
    }
  }

  /// Domain command for this recovery action.
  MachineCommand? get recoveryCommand {
    switch (this) {
      case .unlock:
        return const UnlockCommand();
      case .home:
        return const HomingCommand();
      case .reset:
        return const SoftResetCommand();
      case .none:
      case .manual:
        return null;
    }
  }
}
