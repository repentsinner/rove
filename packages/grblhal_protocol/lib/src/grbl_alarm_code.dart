/// grblHAL alarm codes from core/alarms.h.
///
/// Each variant carries its numeric code and whether homing ($H) is the
/// correct recovery action. Unknown codes from newer firmware versions
/// are represented by [unknown] with the raw int preserved separately.
enum GrblAlarmCode {
  hardLimit(1),
  softLimit(2),
  abortCycle(3),
  probeFailInitial(4),
  probeFailContact(5),
  homingFailReset(6),
  homingFailDoor(7),
  failPulloff(8),
  homingFailApproach(9),
  eStop(10),
  homingRequired(11),
  limitsEngaged(12),
  probeProtect(13),
  spindle(14),
  homingFailAutoSquaringApproach(15),
  selftestFailed(16),
  motorFault(17),
  homingFail(18),
  modbusException(19),
  expanderException(20),
  nvsFailed(21),
  unknown(0);

  const GrblAlarmCode(this.code);

  /// The numeric alarm code sent by grblHAL.
  final int code;

  /// Human-readable name for display in UI and log messages.
  String get displayName => switch (this) {
    hardLimit => 'Hard Limit',
    softLimit => 'Soft Limit',
    abortCycle => 'Abort Cycle',
    probeFailInitial => 'Probe Fail (Initial)',
    probeFailContact => 'Probe Fail (Contact)',
    homingFailReset => 'Homing Fail (Reset)',
    homingFailDoor => 'Homing Fail (Door)',
    failPulloff => 'Homing Fail (Pulloff)',
    homingFailApproach => 'Homing Fail (Approach)',
    eStop => 'E-Stop',
    homingRequired => 'Homing Required',
    limitsEngaged => 'Limits Engaged',
    probeProtect => 'Probe Protection',
    spindle => 'Spindle',
    homingFailAutoSquaringApproach => 'Homing Fail (Auto-Squaring)',
    selftestFailed => 'Self-Test Failed',
    motorFault => 'Motor Fault',
    homingFail => 'Homing Fail',
    modbusException => 'Modbus Exception',
    expanderException => 'Expander Exception',
    nvsFailed => 'NVS Failed',
    unknown => 'Unknown Alarm',
  };

  /// Alarm codes where the machine has lost position or failed to home.
  /// Recovery requires a homing cycle ($H).
  bool get isHomingRequired => switch (this) {
    hardLimit || abortCycle => true, // position lost
    homingFailReset ||
    homingFailDoor ||
    failPulloff ||
    homingFailApproach ||
    homingRequired ||
    homingFailAutoSquaringApproach ||
    homingFail => true,
    _ => false,
  };

  /// Look up the enum variant for a numeric alarm code.
  ///
  /// Returns [unknown] for codes not in the table (e.g. newer firmware).
  static GrblAlarmCode fromCode(int code) {
    return _byCode[code] ?? unknown;
  }

  static final Map<int, GrblAlarmCode> _byCode = {
    for (final v in values)
      if (v != unknown) v.code: v,
  };
}
