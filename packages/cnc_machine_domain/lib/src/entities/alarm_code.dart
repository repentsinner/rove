/// Domain-level alarm code classification.
///
/// Maps numeric controller alarm codes to domain concepts: severity,
/// recovery strategy, and display name. Protocol-agnostic — the
/// numeric codes follow the grblHAL convention (core/alarms.h) but
/// the enum is owned by the domain, not the protocol package.
enum AlarmCode {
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

  const AlarmCode(this.code);

  /// The numeric alarm code from the controller.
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

  /// Whether recovery requires a homing cycle.
  bool get isHomingRequired => switch (this) {
    hardLimit || abortCycle => true,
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
  /// Returns [unknown] for codes not in the table.
  static AlarmCode fromCode(int code) {
    return _byCode[code] ?? unknown;
  }

  static final Map<int, AlarmCode> _byCode = {
    for (final v in values)
      if (v != unknown) v.code: v,
  };
}
