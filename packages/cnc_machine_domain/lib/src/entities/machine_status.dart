/// Machine status enumeration.
///
/// Protocol-agnostic representation of the controller's reported state.
/// Carries classification flags (ready, active, error) so consumers
/// can branch without exhaustive pattern-matching.
enum MachineStatus {
  unknown('Unknown', '?', isReady: false, isActive: false, hasError: false),
  idle('Idle', 'o', isReady: true, isActive: false, hasError: false),
  running('Running', '>', isReady: false, isActive: true, hasError: false),
  paused('Paused', '||', isReady: false, isActive: false, hasError: false),
  alarm('Alarm', '!', isReady: false, isActive: false, hasError: true),
  error('Error', 'x', isReady: false, isActive: false, hasError: true),
  jogging('Jogging', '~', isReady: false, isActive: true, hasError: false),
  homing('Homing', 'H', isReady: false, isActive: true, hasError: false),
  hold('Hold', '#', isReady: false, isActive: false, hasError: false),
  door('Door Open', 'D', isReady: false, isActive: false, hasError: false),
  check('Check Mode', 'C', isReady: true, isActive: false, hasError: false),
  sleep('Sleep', 'Z', isReady: false, isActive: false, hasError: false),
  tool('Tool', 'T', isReady: false, isActive: false, hasError: false);

  const MachineStatus(
    this.displayName,
    this.icon, {
    required this.isReady,
    required this.isActive,
    required this.hasError,
  });

  /// Human-readable display name.
  final String displayName;

  /// Status icon character.
  final String icon;

  /// Whether the machine is ready to accept new commands.
  final bool isReady;

  /// Whether the machine is actively processing.
  final bool isActive;

  /// Whether the machine has an error condition.
  final bool hasError;
}

/// Command-access classification for [MachineStatus].
///
/// Controllers process serial-buffer commands only in certain states.
/// States like Hold, Alarm, Homing, Door, and Sleep block the RX parser.
extension MachineStatusCommandAccess on MachineStatus {
  /// Whether the controller will process buffered commands in this state.
  ///
  /// Tool state rejects buffered commands despite being non-error/non-active.
  bool get isCommandAccepting => switch (this) {
    MachineStatus.idle ||
    MachineStatus.running ||
    MachineStatus.jogging ||
    MachineStatus.check => true,
    _ => false,
  };
}
