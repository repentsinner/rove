import 'package:gcode_core/gcode_core.dart';
import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';

import 'motion_plan_error.dart';

export 'motion_plan_error.dart';

final _log = Logger('CuttingTestUseCase');

/// Executes a [CuttingTestPattern] by sending its G-code to the machine.
///
/// Validates parameters, constructs the pattern (plunge, cut, retract),
/// serializes to G-code, and sends each command through
/// [CommunicationRepository].
class CuttingTestUseCase {
  final CommunicationRepository _communicationRepository;

  const CuttingTestUseCase({
    required CommunicationRepository communicationRepository,
  }) : _communicationRepository = communicationRepository;

  /// Execute the cutting test pattern.
  Future<Result<MotionPlanResult, MotionPlanError>> execute(
    CuttingTestRequest request,
  ) async {
    final validationError = request.validate();
    if (validationError != null) {
      return Result.failure(validationError);
    }

    final pattern = CuttingTestPattern(
      start: request.start,
      cutDistance: request.cutDistance,
      depthOfCut: request.depthOfCut,
      feedRate: request.feedRate,
      clearanceHeight: request.clearanceHeight,
      plungeFeedRate: request.plungeFeedRate,
    );

    final commands = pattern.toGCode();
    _log.fine('Executing cutting test: ${commands.length} commands');

    for (final command in commands) {
      final success = await _communicationRepository.sendCommand(
        SystemCommand(command),
      );
      if (!success) {
        _log.severe('Failed to send cutting test command: $command');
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

/// Request parameters for [CuttingTestUseCase].
class CuttingTestRequest {
  final Point start;
  final double cutDistance;
  final double depthOfCut;
  final FeedRate feedRate;
  final double clearanceHeight;
  final FeedRate? plungeFeedRate;

  const CuttingTestRequest({
    required this.start,
    required this.cutDistance,
    required this.depthOfCut,
    required this.feedRate,
    required this.clearanceHeight,
    this.plungeFeedRate,
  });

  /// Validate request parameters. Returns error or null if valid.
  MotionPlanError? validate() {
    if (cutDistance <= 0) {
      return const MotionPlanError(
        type: MotionPlanErrorType.invalidParameters,
        message: 'Cut distance must be positive',
      );
    }
    if (depthOfCut <= 0) {
      return const MotionPlanError(
        type: MotionPlanErrorType.invalidParameters,
        message: 'Depth of cut must be positive',
      );
    }
    if (feedRate.mmPerMin <= 0) {
      return const MotionPlanError(
        type: MotionPlanErrorType.invalidParameters,
        message: 'Feed rate must be positive',
      );
    }
    return null;
  }
}
