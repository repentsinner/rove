import 'grbl_alarm_code.dart';

/// Subcode extracted from the status field of a grblHAL realtime report.
///
/// Status reports encode subcodes as `<Status:N|...>`. The subcode meaning
/// depends on the status: Alarm carries an alarm code, Hold carries a
/// deceleration phase, Door carries a door-sequence phase.
sealed class StatusSubcode {
  const StatusSubcode();
}

/// Alarm subcode: the numeric alarm code from `<Alarm:N|...>`.
class AlarmSubcode extends StatusSubcode {
  final GrblAlarmCode alarmCode;

  /// The number the controller reported, kept when [alarmCode] is
  /// [GrblAlarmCode.unknown] so a newer firmware's code still shows.
  final int? _reportedCode;

  const AlarmSubcode(this.alarmCode) : _reportedCode = null;

  /// Creates the subcode for the number [code] the controller reported.
  AlarmSubcode.fromCode(int code)
    : alarmCode = GrblAlarmCode.fromCode(code),
      _reportedCode = code;

  /// The numeric alarm code.
  int get code => _reportedCode ?? alarmCode.code;

  @override
  bool operator ==(Object other) => other is AlarmSubcode && code == other.code;

  @override
  int get hashCode => code.hashCode;
}

/// Hold subcode: deceleration phase from `<Hold:N|...>`.
class HoldSubcode extends StatusSubcode {
  final HoldPhase phase;

  const HoldSubcode(this.phase);

  @override
  bool operator ==(Object other) =>
      other is HoldSubcode && phase == other.phase;

  @override
  int get hashCode => phase.hashCode;
}

/// Door subcode: door-sequence phase from `<Door:N|...>`.
class DoorSubcode extends StatusSubcode {
  final DoorPhase phase;

  const DoorSubcode(this.phase);

  @override
  bool operator ==(Object other) =>
      other is DoorSubcode && phase == other.phase;

  @override
  int get hashCode => phase.hashCode;
}

/// Hold deceleration phase.
enum HoldPhase {
  complete(0),
  inProgress(1);

  const HoldPhase(this.code);
  final int code;

  /// Look up by numeric code. Returns null for unknown codes.
  static HoldPhase? fromCode(int code) => _byCode[code];

  static final Map<int, HoldPhase> _byCode = {
    for (final v in values) v.code: v,
  };
}

/// Door sequence phase: the number grblHAL reports after `Door:`, its
/// parking state (`system.h`, `parking_state_t`; `report.c`,
/// `report_realtime_status`).
enum DoorPhase {
  /// The door is closed and the machine waits for a cycle start.
  closed(0),

  /// The machine has stopped and the door is still open.
  ajar(1),

  /// The hold, or the parking retract, is in progress.
  retracting(2),

  /// A parking motion is being cancelled.
  cancel(3),

  /// The door closed and the machine is restoring from the park.
  resuming(4);

  const DoorPhase(this.code);
  final int code;

  /// Look up by numeric code. Returns null for unknown codes.
  static DoorPhase? fromCode(int code) => _byCode[code];

  static final Map<int, DoorPhase> _byCode = {
    for (final v in values) v.code: v,
  };
}
