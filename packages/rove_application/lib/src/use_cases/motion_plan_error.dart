/// Error type categories for motion plan execution.
enum MotionPlanErrorType { invalidParameters, communicationFailed }

/// Error from a motion plan use case execution.
class MotionPlanError {
  final MotionPlanErrorType type;
  final String message;

  const MotionPlanError({required this.type, required this.message});

  @override
  String toString() => 'MotionPlanError($type): $message';
}

/// Successful execution of a motion plan.
class MotionPlanResult {
  /// Number of G-code commands sent to the machine.
  final int commandsSent;

  const MotionPlanResult({required this.commandsSent});
}
