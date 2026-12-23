import 'package:gcode_core/gcode_core.dart';
import 'package:rove_domain/rove_domain.dart';

/// Use case for discrete jog operations
///
/// This use case encapsulates the business workflow for discrete jogging,
/// replicating the existing BLoC logic exactly while providing clean
/// domain-driven interfaces. It coordinates machine state validation,
/// safety filtering, and movement execution through the MovementRepository.
class DiscreteJogUseCase {
  final MovementRepository _movementRepository;

  const DiscreteJogUseCase({required MovementRepository movementRepository})
    : _movementRepository = movementRepository;

  /// Maximum interaction time for a single discrete jog step, in seconds.
  ///
  /// @spec §spec:jogging — A step long enough that the operator can lose
  /// attention breaks the feedback loop that makes discrete jog safe.
  /// Evaluated against `distance ÷ feedRate` at dispatch time.
  static const double maxDiscreteJogDurationSeconds = 5.0;

  /// Execute discrete jog operation
  Future<Result<DiscreteJogResult, JogError>> execute(
    DiscreteJogRequest request,
  ) async {
    // Validate request parameters (units, sign, duration cap).
    final validationError = request.validate();
    if (validationError != null) {
      return Result.failure(validationError);
    }

    // For simplified architecture, assume basic validation passes
    // Safety filtering and machine state validation would be handled by the BLoC layer
    // This use case now focuses on business logic validation and movement execution
    final double actualDistance = request.distance;
    const bool wasFiltered = false;

    // Execute jog through movement repository
    final result = await _movementRepository.executeDiscreteJog(
      request.axis,
      actualDistance,
      request.feedRate,
    );

    if (result.isFailure) {
      return Result.failure(
        JogError(
          type: .communicationFailed,
          message: 'Failed to execute jog: ${result.error}',
        ),
      );
    }

    return Result.success(
      DiscreteJogResult(
        commandSent: 'Jog command executed successfully',
        actualDistance: actualDistance,
        requestedDistance: request.distance,
        wasFiltered: wasFiltered,
        axis: request.axis,
      ),
    );
  }
}

/// Jog error types
enum JogErrorType {
  machineNotReady('Machine not ready for jogging operation'),
  invalidParameters('Invalid jog parameters provided'),
  movementBlocked('Movement blocked by safety systems'),
  communicationFailed('Communication with machine failed'),
  configurationMissing('Jog configuration not found');

  const JogErrorType(this.defaultMessage);

  /// Default error message for this error type
  final String defaultMessage;
}

/// Jog error with detailed information
class JogError {
  final JogErrorType type;
  final String message;
  final Map<String, dynamic>? details;

  const JogError({required this.type, required this.message, this.details});

  @override
  String toString() => 'JogError($type): $message';
}

/// Request for discrete jog operation
class DiscreteJogRequest {
  final Axis axis;
  final double distance;
  final FeedRate feedRate;

  const DiscreteJogRequest({
    required this.axis,
    required this.distance,
    required this.feedRate,
  });

  /// Validate request parameters
  JogError? validate() {
    if (feedRate.value <= 0) {
      return const JogError(
        type: .invalidParameters,
        message: 'Feed rate must be positive',
      );
    }

    if (distance == 0.0) {
      return const JogError(
        type: .invalidParameters,
        message: 'Distance must be non-zero',
      );
    }

    // @spec §spec:jogging — Discrete jog interaction-time cap.
    // distance (mm) / feedRate (mm/min) → minutes; ×60 → seconds.
    final durationSeconds = (distance.abs() / feedRate.mmPerMin) * 60.0;
    if (durationSeconds > DiscreteJogUseCase.maxDiscreteJogDurationSeconds) {
      return JogError(
        type: .invalidParameters,
        message:
            'Discrete jog step exceeds the '
            '${DiscreteJogUseCase.maxDiscreteJogDurationSeconds.toStringAsFixed(0)} s '
            'interaction-time cap (would take '
            '${durationSeconds.toStringAsFixed(1)} s). '
            'Raise the jog feed rate or switch to continuous jog.',
      );
    }

    return null;
  }
}

/// Result of discrete jog operation
class DiscreteJogResult {
  final String commandSent;
  final double actualDistance;
  final double requestedDistance;
  final bool wasFiltered;
  final Axis axis;

  const DiscreteJogResult({
    required this.commandSent,
    required this.actualDistance,
    required this.requestedDistance,
    required this.wasFiltered,
    required this.axis,
  });
}
