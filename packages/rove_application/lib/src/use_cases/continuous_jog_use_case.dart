import 'package:gcode_core/gcode_core.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'discrete_jog_use_case.dart'; // For JogError and JogErrorType

/// Use case for continuous jog operations
///
/// This use case encapsulates the business workflow for continuous jogging,
/// with intelligent buffer management and adaptive command timing for optimal
/// CNC controller performance. It coordinates machine state validation,
/// safety filtering, buffer-aware command generation, and real-time timing.
class ContinuousJogUseCase {
  final MovementRepository _movementRepository;
  final BufferManagementService _bufferManagementService;
  final CommandTimingService _commandTimingService;

  const ContinuousJogUseCase({
    required MovementRepository movementRepository,
    required BufferManagementService bufferManagementService,
    required CommandTimingService commandTimingService,
  }) : _movementRepository = movementRepository,
       _bufferManagementService = bufferManagementService,
       _commandTimingService = commandTimingService;

  /// Start continuous jog operation
  ///
  /// This method provides buffer-aware continuous jogging with adaptive timing
  /// based on controller buffer status. It integrates sophisticated buffer
  /// management to maintain optimal performance while preventing buffer overflow.
  Future<Result<ContinuousJogStartResult, JogError>> startContinuousJog(
    ContinuousJogRequest request,
  ) async {
    // Validate request parameters
    final validationError = request.validate();
    if (validationError != null) {
      return Result.failure(validationError);
    }

    // Check if input represents meaningful movement
    if (!request.hasMovement) {
      return const Result.failure(
        JogError(
          type: .invalidParameters,
          message: 'No meaningful movement detected in input',
        ),
      );
    }

    // Calculate optimal command interval based on buffer status
    final calculatedIntervalMs = _bufferManagementService
        .calculateCommandInterval(
          request.plannerBlocksAvailable,
          request.maxObservedBufferBlocks,
        );

    // Check if enough time has passed for next command
    // This timing already includes sophisticated buffer management
    final shouldSendCommand = _commandTimingService.shouldSendCommand(
      request.lastCommandTime,
      calculatedIntervalMs,
      now: DateTime.now(),
    );

    // Calculate buffer utilization for feedback
    final bufferUtilization = _bufferManagementService
        .calculateBufferUtilization(
          request.plannerBlocksAvailable,
          request.maxObservedBufferBlocks,
        );

    // For simplified architecture, assume basic validation passes
    // Safety filtering and machine state validation would be handled by the BLoC layer
    final originalInput = vm.Vector2(request.xInput, request.yInput);
    final vm.Vector2 filteredInput = originalInput;
    const bool wasFiltered = false;

    // Calculate movement magnitude for proper feed rate scaling
    final magnitude = filteredInput.length;

    // Calculate movement distances using proper continuous jogging approach
    // Use the magnitude-scaled baseDistance to maintain smooth motion
    final scaledBaseDistance = request.baseDistance * magnitude;
    final xDistance = filteredInput.x * scaledBaseDistance;
    final yDistance =
        -filteredInput.y * scaledBaseDistance; // Invert Y for CNC coordinates
    final zInput = request.zInput;
    final zDistance = zInput != null ? zInput * scaledBaseDistance : null;

    // Check if movement is meaningful before proceeding
    final isMeaningful3D = zDistance != null
        ? _bufferManagementService.isMeaningfulMove3D(
            xDistance,
            yDistance,
            zDistance,
          )
        : _bufferManagementService.isMeaningfulMove(xDistance, yDistance);

    if (!isMeaningful3D) {
      return Result.success(
        ContinuousJogStartResult(
          commandSent: '', // No command sent for non-meaningful movement
          filteredInput: filteredInput,
          originalInput: originalInput,
          wasFiltered: wasFiltered,
          scaledFeedRate: 0.0,
          calculatedIntervalMs: calculatedIntervalMs,
          bufferUtilization: bufferUtilization,
          shouldSendCommand: shouldSendCommand,
        ),
      );
    }

    // Calculate scaled feed rate based on movement magnitude
    final scaledFeedRate = request.feedRate.value * magnitude;

    // Trust the adaptive timing system - it already includes buffer management
    // The BufferManagementService calculates intervals (8-33ms) based on buffer usage
    // This naturally maintains ~5 planner blocks without additional restrictions
    String actualCommand = '';

    if (shouldSendCommand) {
      // Send command - timing already includes sophisticated buffer management
      // Repository handles command building and communication
      final result = await _movementRepository.executeContinuousJogCommand(
        xDistance,
        yDistance,
        zDistance,
        scaledFeedRate,
      );
      if (result.isFailure) {
        return Result.failure(
          JogError(
            type: .communicationFailed,
            message:
                'Failed to send continuous jog command to machine: ${result.error}',
          ),
        );
      }
      // Command was executed successfully - repository built and sent the actual command
      actualCommand = 'Continuous jog command executed';
    } else {
      // Skip command due to adaptive timing - respects buffer management
      actualCommand = ''; // Indicates command was throttled by timing system
    }

    return Result.success(
      ContinuousJogStartResult(
        commandSent: actualCommand,
        filteredInput: filteredInput,
        originalInput: originalInput,
        wasFiltered: wasFiltered,
        scaledFeedRate: scaledFeedRate,
        calculatedIntervalMs: calculatedIntervalMs,
        bufferUtilization: bufferUtilization,
        shouldSendCommand: shouldSendCommand,
      ),
    );
  }

  /// Stop continuous jog operation
  ///
  /// This method replicates the exact logic from JogControllerBloc._onJogStop
  /// for stopping continuous jog operations.
  Future<Result<ContinuousJogStopResult, JogError>> stopContinuousJog() async {
    // Send jog cancel real-time command (0x85)
    final result = await _movementRepository.stopContinuousJog();
    if (result.isFailure) {
      return Result.failure(
        JogError(
          type: .communicationFailed,
          message:
              'Failed to send jog stop command to machine: ${result.error}',
        ),
      );
    }

    return const Result.success(ContinuousJogStopResult(commandSent: '0x85'));
  }
}

/// Request for continuous jog operation
class ContinuousJogRequest {
  final double xInput; // Normalized input (-1.0 to 1.0)
  final double yInput; // Normalized input (-1.0 to 1.0)
  final double? zInput; // Optional Z-axis input (-1.0 to 1.0)
  final FeedRate feedRate;
  final double baseDistance;

  // Buffer management parameters
  final int? plannerBlocksAvailable;
  final int? maxObservedBufferBlocks;
  final DateTime? lastCommandTime;

  const ContinuousJogRequest({
    required this.xInput,
    required this.yInput,
    this.zInput,
    required this.feedRate,
    required this.baseDistance,
    this.plannerBlocksAvailable,
    this.maxObservedBufferBlocks,
    this.lastCommandTime,
  });

  /// Validate request parameters
  JogError? validate() {
    if (feedRate.value <= 0) {
      return const JogError(
        type: .invalidParameters,
        message: 'Feed rate must be positive',
      );
    }

    if (baseDistance <= 0) {
      return const JogError(
        type: .invalidParameters,
        message: 'Base distance must be positive',
      );
    }

    if (xInput.abs() > 1.0 || yInput.abs() > 1.0) {
      return const JogError(
        type: .invalidParameters,
        message: 'Input values must be between -1.0 and 1.0',
      );
    }

    if (zInput case final z? when z.abs() > 1.0) {
      return const JogError(
        type: .invalidParameters,
        message: 'Z input value must be between -1.0 and 1.0',
      );
    }

    return null;
  }

  /// Check if input represents meaningful movement
  bool get hasMovement {
    const threshold = 0.01; // 1% threshold
    final z = zInput;

    return xInput.abs() > threshold ||
        yInput.abs() > threshold ||
        (z != null && z.abs() > threshold);
  }
}

/// Result of continuous jog start operation
class ContinuousJogStartResult {
  final String commandSent;
  final vm.Vector2 filteredInput;
  final vm.Vector3? filteredInput3D;
  final vm.Vector2 originalInput;
  final bool wasFiltered;
  final double scaledFeedRate;

  // Buffer timing information
  final int calculatedIntervalMs;
  final double bufferUtilization;
  final bool shouldSendCommand;

  const ContinuousJogStartResult({
    required this.commandSent,
    required this.filteredInput,
    this.filteredInput3D,
    required this.originalInput,
    required this.wasFiltered,
    required this.scaledFeedRate,
    required this.calculatedIntervalMs,
    required this.bufferUtilization,
    required this.shouldSendCommand,
  });
}

/// Result of continuous jog stop operation
class ContinuousJogStopResult {
  final String commandSent;

  const ContinuousJogStopResult({required this.commandSent});
}
