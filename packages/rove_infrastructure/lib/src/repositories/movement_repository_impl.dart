import 'dart:async';

import 'package:gcode_core/gcode_core.dart';
import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';

final _log = Logger('MovementRepositoryImpl');

/// Repository implementation for managing CNC machine movement operations
///
/// This implementation handles all movement-related commands including discrete
/// and continuous jogging, feed controls, and motion safety operations.
/// It encapsulates the grblHAL movement command semantics and G-code generation.
class MovementRepositoryImpl implements MovementRepository {
  final CommunicationRepository _communicationRepository;

  MovementRepositoryImpl(this._communicationRepository);

  @override
  Future<Result<void, String>> executeDiscreteJog(
    Axis axis,
    double distance,
    FeedRate feedRate,
  ) async {
    try {
      // Emit a typed jog command; the per-backend translator builds the
      // wire form (§spec:linuxcnc-jog-control). Wire construction is no longer this repo's
      // concern — it stayed backend-agnostic, only construction was grbl.
      final success = await _communicationRepository.sendCommand(
        DiscreteJogCommand(axis: axis, distance: distance, feedRate: feedRate),
      );

      if (!success) {
        const errorMsg = 'Failed to send jog command to machine';
        _log.severe('MovementRepository: $errorMsg');

        return const Result.failure(errorMsg);
      }

      return const Result.success(null);
    } on Exception catch (e) {
      _log.severe('MovementRepository: Failed to execute discrete jog', e);

      return Result.failure('Failed to execute discrete jog: $e');
    }
  }

  @override
  Future<Result<void, String>> executeContinuousJogCommand(
    double xDistance,
    double yDistance,
    double? zDistance,
    double feedRate,
  ) async {
    try {
      // Emit a typed continuous-jog command; the per-backend translator
      // builds the wire form (§spec:linuxcnc-jog-control).
      final success = await _communicationRepository.sendCommand(
        ContinuousJogCommand(
          xDistance: xDistance,
          yDistance: yDistance,
          zDistance: zDistance,
          feedRate: feedRate,
        ),
      );

      if (!success) {
        const errorMsg = 'Failed to send continuous jog command to machine';
        _log.severe('MovementRepository: $errorMsg');

        return const Result.failure(errorMsg);
      }

      return const Result.success(null);
    } on Exception catch (e) {
      _log.severe('MovementRepository: Failed to execute continuous jog', e);

      return Result.failure('Failed to execute continuous jog: $e');
    }
  }

  @override
  Future<Result<void, String>> stopContinuousJog() async {
    try {
      // Send jog cancel real-time command (0x85)
      final success = await _communicationRepository.sendCommand(
        const JogCancelCommand(),
      );

      if (!success) {
        const errorMsg = 'Failed to send jog stop command to machine';
        _log.severe('MovementRepository: $errorMsg');

        return const Result.failure(errorMsg);
      }

      return const Result.success(null);
    } on Exception catch (e) {
      _log.severe('MovementRepository: Failed to stop continuous jog', e);

      return Result.failure('Failed to stop continuous jog: $e');
    }
  }

  @override
  Future<Result<void, String>> feedHold() async {
    // Future implementation for feed hold command
    _log.warning('MovementRepository: Feed hold not yet implemented');

    return const Result.failure('Feed hold not yet implemented');
  }

  @override
  Future<Result<void, String>> cycleStart() async {
    // Future implementation for cycle start command
    _log.warning('MovementRepository: Cycle start not yet implemented');

    return const Result.failure('Cycle start not yet implemented');
  }
}
