import 'package:gcode_core/gcode_core.dart';
import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';

import 'motion_plan_error.dart';

export 'motion_plan_error.dart';

final _log = Logger('ClearanceRouteExecutionUseCase');

/// Sends a [ClearanceRoute]'s G-code commands to the machine.
///
/// Serializes the route's segments to G-code and sends each command
/// sequentially through [CommunicationRepository]. Zero-length segments
/// (no movement) are skipped automatically by [ClearanceRoute.toGCode].
class ClearanceRouteExecutionUseCase {
  final CommunicationRepository _communicationRepository;

  const ClearanceRouteExecutionUseCase({
    required CommunicationRepository communicationRepository,
  }) : _communicationRepository = communicationRepository;

  /// Execute the clearance route.
  Future<Result<MotionPlanResult, MotionPlanError>> execute(
    ClearanceRoute route,
  ) async {
    final commands = route.toGCode();
    _log.fine(
      'Executing clearance route: ${commands.length} commands '
      '(${route.distance.value.toStringAsFixed(1)}mm)',
    );

    if (commands.isEmpty) {
      return const Result.success(MotionPlanResult(commandsSent: 0));
    }

    for (final command in commands) {
      final success = await _communicationRepository.sendCommand(
        SystemCommand(command),
      );
      if (!success) {
        _log.severe('Failed to send clearance route command: $command');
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
