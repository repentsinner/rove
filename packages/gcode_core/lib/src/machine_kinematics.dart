/// Controller-agnostic kinematic parameters for G-code path operations.
///
/// Decouples `gcode_core` from any specific controller protocol
/// (e.g., grblHAL). Consumers provide an adapter that maps their
/// controller's configuration to this interface.
abstract interface class MachineKinematics {
  /// Maximum X-axis rate (mm/min). Null when unknown.
  double? get xMaxRate;

  /// Maximum Y-axis rate (mm/min). Null when unknown.
  double? get yMaxRate;

  /// Maximum Z-axis rate (mm/min). Null when unknown.
  double? get zMaxRate;

  /// X-axis acceleration (mm/s²). Null when unknown.
  double? get xAcceleration;

  /// Y-axis acceleration (mm/s²). Null when unknown.
  double? get yAcceleration;

  /// Z-axis acceleration (mm/s²). Null when unknown.
  double? get zAcceleration;

  /// Arc tolerance / sagitta for arc discretization (mm). Null when unknown.
  double? get arcTolerance;
}
