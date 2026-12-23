import 'package:gcode_core/gcode_core.dart';
import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';

import 'motion_plan_error.dart';

export 'motion_plan_error.dart';

final _log = Logger('RapidTestUseCase');

/// Executes a [RapidTestPattern] by sending its G-code to the machine.
///
/// Validates parameters, constructs the pattern, serializes to G-code,
/// and sends each command through [CommunicationRepository].
class RapidTestUseCase {
  final CommunicationRepository _communicationRepository;

  const RapidTestUseCase({
    required CommunicationRepository communicationRepository,
  }) : _communicationRepository = communicationRepository;

  /// Execute the rapid test pattern.
  Future<Result<MotionPlanResult, MotionPlanError>> execute(
    RapidTestRequest request,
  ) async {
    final validationError = request.validate();
    if (validationError != null) {
      return Result.failure(validationError);
    }

    final pattern = RapidTestPattern(
      origin: request.origin,
      axis: request.axis,
      travelDistance: request.travelDistance,
      repetitions: request.repetitions,
    );

    final commands = pattern.toGCode();
    _log.fine('Executing rapid test: ${commands.length} commands');

    for (final command in commands) {
      final success = await _communicationRepository.sendCommand(
        SystemCommand(command),
      );
      if (!success) {
        _log.severe('Failed to send rapid test command: $command');
        return Result.failure(
          MotionPlanError(
            type: MotionPlanErrorType.communicationFailed,
            message: 'Failed to send command: $command',
          ),
        );
      }
    }

    return Result.success(MotionPlanResult(commandsSent: commands.length));
  }
}

/// Request parameters for [RapidTestUseCase].
class RapidTestRequest {
  final Point origin;
  final Axis axis;
  final double travelDistance;
  final int repetitions;

  const RapidTestRequest({
    required this.origin,
    required this.axis,
    required this.travelDistance,
    required this.repetitions,
  });

  /// Validate request parameters. Returns error or null if valid.
  MotionPlanError? validate() {
    if (travelDistance <= 0) {
      return const MotionPlanError(
        type: MotionPlanErrorType.invalidParameters,
        message: 'Travel distance must be positive',
      );
    }
    if (repetitions <= 0) {
      return const MotionPlanError(
        type: MotionPlanErrorType.invalidParameters,
        message: 'Repetitions must be positive',
      );
    }
    return null;
  }
}
