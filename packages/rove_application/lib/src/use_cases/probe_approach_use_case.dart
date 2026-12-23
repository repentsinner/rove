import 'package:gcode_core/gcode_core.dart';
import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';

import 'motion_plan_error.dart';

export 'motion_plan_error.dart';

final _log = Logger('ProbeApproachUseCase');

/// Executes a [ProbeApproach] followed by a G38.x probe command.
///
/// The approach positions the tool at a standoff above the probe target.
/// After the approach completes, a G38.2 probe command covers the
/// remaining gap. The probe command is NOT part of the MotionPlan —
/// it is appended by this use case.
class ProbeApproachUseCase {
  final CommunicationRepository _communicationRepository;

  const ProbeApproachUseCase({
    required CommunicationRepository communicationRepository,
  }) : _communicationRepository = communicationRepository;

  /// Execute the probe approach and probe command.
  Future<Result<ProbeApproachResult, MotionPlanError>> execute(
    ProbeApproachRequest request,
  ) async {
    final validationError = request.validate();
    if (validationError != null) {
      return Result.failure(validationError);
    }

    final approach = ProbeApproach(
      probeTarget: request.probeTarget,
      standoffDistance: request.standoffDistance,
      approachFeedRate: request.approachFeedRate,
      clearanceHeight: request.clearanceHeight,
    );

    // Send approach commands
    final approachCommands = approach.toGCode();
    _log.fine(
      'Executing probe approach: ${approachCommands.length} approach commands '
      '+ 1 probe command',
    );

    for (final command in approachCommands) {
      final success = await _communicationRepository.sendCommand(
        SystemCommand(command),
      );
      if (!success) {
        _log.severe('Failed to send probe approach command: $command');
        return Result.failure(
          MotionPlanError(
            type: MotionPlanErrorType.communicationFailed,
            message: 'Failed to send approach command: $command',
          ),
        );
      }
    }

    // Send probe command (G38.2 toward-workpiece, stop-on-contact). The
    // probe distance is relative to the standoff, in millimetres like the
    // approach (§spec:motionplan-hierarchy).
    final probeCommand =
        '$millimetreUnits $relativeDistance G38.2 Z-${_fmt(request.probeDistance)} F${_fmt(request.probeFeedRate.mmPerMin)}';
    final probeSuccess = await _communicationRepository.sendCommand(
      SystemCommand(probeCommand),
    );
    if (!probeSuccess) {
      _log.severe('Failed to send probe command: $probeCommand');
      return const Result.failure(
        MotionPlanError(
          type: MotionPlanErrorType.communicationFailed,
          message: 'Failed to send probe command',
        ),
      );
    }

    // The probe line left the controller relative; the sequence ends
    // absolute, as the double tap does.
    final restored = await _communicationRepository.sendCommand(
      const SystemCommand(absoluteDistance),
    );
    if (!restored) {
      _log.severe('Failed to send distance mode restore: $absoluteDistance');
      return const Result.failure(
        MotionPlanError(
          type: MotionPlanErrorType.communicationFailed,
          message: 'Failed to send command: $absoluteDistance',
        ),
      );
    }

    final totalCommands = approachCommands.length + 2;
    return Result.success(
      ProbeApproachResult(commandsSent: totalCommands, probeCommandSent: true),
    );
  }

  static String _fmt(double v) {
    final s = v.toStringAsFixed(3);
    return s.replaceAll(RegExp(r'\.?0+$'), '');
  }
}

/// Result of probe approach execution.
class ProbeApproachResult extends MotionPlanResult {
  /// Whether the G38.2 probe command was sent.
  final bool probeCommandSent;

  const ProbeApproachResult({
    required super.commandsSent,
    required this.probeCommandSent,
  });
}

/// Request parameters for [ProbeApproachUseCase].
class ProbeApproachRequest {
  final Point probeTarget;
  final double standoffDistance;
  final FeedRate approachFeedRate;
  final double clearanceHeight;

  /// Feed rate for the G38.2 probe command.
  final FeedRate probeFeedRate;

  /// Distance to travel during the probe (mm, positive).
  /// Must exceed [standoffDistance] to reach the target.
  final double probeDistance;

  const ProbeApproachRequest({
    required this.probeTarget,
    required this.standoffDistance,
    required this.approachFeedRate,
    required this.clearanceHeight,
    required this.probeFeedRate,
    required this.probeDistance,
  });

  /// Validate request parameters. Returns error or null if valid.
  MotionPlanError? validate() {
    if (standoffDistance <= 0) {
      return const MotionPlanError(
        type: MotionPlanErrorType.invalidParameters,
        message: 'Standoff distance must be positive',
      );
    }
    if (probeDistance <= 0) {
      return const MotionPlanError(
        type: MotionPlanErrorType.invalidParameters,
        message: 'Probe distance must be positive',
      );
    }
    if (probeFeedRate.mmPerMin <= 0) {
      return const MotionPlanError(
        type: MotionPlanErrorType.invalidParameters,
        message: 'Probe feed rate must be positive',
      );
    }
    if (approachFeedRate.mmPerMin <= 0) {
      return const MotionPlanError(
        type: MotionPlanErrorType.invalidParameters,
        message: 'Approach feed rate must be positive',
      );
    }
    return null;
  }
}
