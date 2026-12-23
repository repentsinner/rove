import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

import '../entities/machine_alarm.dart';
import '../entities/machine_error.dart';

/// Classifies an active condition as either an alarm or an error.
enum ActiveConditionType { alarm, error }

/// Represents an active alarm or error condition on the machine
@immutable
class ActiveCondition extends Equatable {
  final ActiveConditionType type;
  final int code;
  final String? name;
  final String? description;
  final AlarmSeverity severity;
  final RecoveryAction recommendedAction;
  final DateTime detectedAt;

  const ActiveCondition({
    required this.type,
    required this.code,
    this.name,
    this.description,
    required this.severity,
    required this.recommendedAction,
    required this.detectedAt,
  });

  @override
  List<Object?> get props => [
    type,
    code,
    name,
    description,
    severity,
    recommendedAction,
    detectedAt,
  ];

  /// Create from alarm metadata
  factory ActiveCondition.fromAlarm(MachineAlarm alarm) {
    return ActiveCondition(
      type: .alarm,
      code: alarm.code,
      name: alarm.name,
      description: alarm.description,
      severity: alarm.severity,
      recommendedAction: alarm.recommendedAction,
      detectedAt: alarm.detectedAt,
    );
  }

  /// Create from error metadata
  factory ActiveCondition.fromError(MachineError error) {
    // Convert ErrorSeverity to AlarmSeverity for consistency
    AlarmSeverity alarmSeverity;
    switch (error.severity) {
      case .info:
        alarmSeverity = .info;
        break;
      case .warning:
        alarmSeverity = .warning;
        break;
      case .error:
        alarmSeverity = .error;
        break;
      case .critical:
        alarmSeverity = .critical;
        break;
    }

    return ActiveCondition(
      type: .error,
      code: error.code,
      name: error.name,
      description: error.description,
      severity: alarmSeverity,
      recommendedAction: .reset, // Errors typically need reset
      detectedAt: error.detectedAt,
    );
  }

  bool get isAlarm => type == .alarm;
  bool get isError => type == .error;

  String get displayName => name ?? '${type.name.capitalize()} $code';
  String get displayDescription => description ?? '$displayName occurred';

  @override
  String toString() {
    return 'ActiveCondition(${type.name} $code: $displayName)';
  }
}

/// Extension for string capitalization
extension StringExtension on String {
  String capitalize() {
    return '${this[0].toUpperCase()}${substring(1)}';
  }
}
