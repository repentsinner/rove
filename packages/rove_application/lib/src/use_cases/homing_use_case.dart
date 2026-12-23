import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';

/// Use case for homing operations
///
/// This use case encapsulates the business workflow for machine homing,
/// following the same patterns as DiscreteJogUseCase. It emits the typed
/// [HomingCommand], which each backend translates to its own wire form
/// (grblHAL `$H`, LinuxCNC a `home` frame) — homing no longer constructs
/// a grbl `$H` string above the §spec:backend-seam seam (§spec:linuxcnc-jog-control, §spec:residual-grblhal-leakage).
final _log = Logger('HomingUseCase');

/// Backend-neutral display label for a completed Home-All; the wire form
/// is the translator's concern (§spec:backend-seam), so this is not a `$H` literal.
const String _homingDisplayLabel = 'Home All';

class HomingUseCase {
  final CommunicationRepository _communicationRepository;

  const HomingUseCase({
    required CommunicationRepository communicationRepository,
  }) : _communicationRepository = communicationRepository;

  /// Whether the connected controller can report the machine homed only
  /// after it answers the home command
  /// ([CommunicationRepository.homedTrailsHomeAnswer]).
  bool get homedTrailsAnswer => _communicationRepository.homedTrailsHomeAnswer;

  /// Execute homing operation
  ///
  /// This method follows the same pattern as DiscreteJogUseCase.execute,
  /// ensuring consistent architecture and error handling patterns.
  Future<Result<HomingResult, HomingError>> execute(
    HomingRequest request,
  ) async {
    // Validate request parameters
    final validationError = request.validate();
    if (validationError != null) {
      return Result.failure(validationError);
    }

    // For simplified architecture, assume basic validation passes
    // Machine state validation would be handled by the BLoC layer

    // Send the typed homing command; the active backend translator
    // builds the wire form (§spec:linuxcnc-jog-control).
    final success = await _communicationRepository.sendCommand(
      HomingCommand(attempt: request.attempt),
    );
    if (!success) {
      _log.severe('Homing use case: Failed to send homing command');

      return const Result.failure(
        HomingError(
          type: .communicationFailed,
          message: 'Failed to send homing command to machine',
        ),
      );
    }

    return const Result.success(HomingResult(commandSent: _homingDisplayLabel));
  }
}

/// Homing error types
enum HomingErrorType {
  machineNotReady,
  communicationFailed,
  machineNotConnected,
}

/// Homing error with detailed information
class HomingError {
  final HomingErrorType type;
  final String message;
  final Map<String, dynamic>? details;

  const HomingError({required this.type, required this.message, this.details});

  @override
  String toString() => 'HomingError($type): $message';
}

/// Request for homing operation
class HomingRequest {
  const HomingRequest({required this.attempt});

  /// The attempt the home command is sent for. The controller's answer
  /// carries it back ([HomeCommandAnswered.attempt]).
  final int attempt;

  /// Validate request parameters (no parameters needed for homing)
  HomingError? validate() {
    // No validation needed for basic homing request
    return null;
  }
}

/// Result of homing operation
class HomingResult {
  final String commandSent;

  const HomingResult({required this.commandSent});
}
