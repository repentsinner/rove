import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

import 'grbl_alarm_code.dart';

/// Grbl alarm condition value object
///
/// Represents a grbl/grblHAL alarm condition that requires machine reset
/// to clear. Alarms are more severe than errors and indicate conditions
/// that prevent safe machine operation.
@immutable
class GrblAlarm extends Equatable {
  /// The numeric alarm code from grbl/grblHAL
  final int code;

  /// Typed alarm code for switch-safe handling.
  GrblAlarmCode get alarmCode => GrblAlarmCode.fromCode(code);

  /// Human-readable description of the alarm condition
  final String description;

  /// The original raw message that generated this alarm (optional)
  final String? rawMessage;

  const GrblAlarm({
    required this.code,
    required this.description,
    this.rawMessage,
  });

  /// Creates a GrblAlarm from a simple format like "ALARM:1"
  factory GrblAlarm.fromSimpleFormat(
    String message,
    int code,
    String description,
  ) {
    return GrblAlarm(code: code, description: description, rawMessage: message);
  }

  /// Creates a GrblAlarm from grblHAL format like "[ALARMCODE:1||Hard limit has been triggered]"
  factory GrblAlarm.fromGrblHalFormat(
    String message,
    int code,
    String description,
  ) {
    return GrblAlarm(code: code, description: description, rawMessage: message);
  }

  @override
  List<Object?> get props => [code, description, rawMessage];

  GrblAlarm copyWith({int? code, String? description, String? rawMessage}) {
    return GrblAlarm(
      code: code ?? this.code,
      description: description ?? this.description,
      rawMessage: rawMessage ?? this.rawMessage,
    );
  }

  @override
  String toString() {
    return 'GrblAlarm(code: $code, description: "$description")';
  }

  /// Returns a short summary suitable for logging
  String toLogString() {
    return 'Alarm $code: $description';
  }
}
