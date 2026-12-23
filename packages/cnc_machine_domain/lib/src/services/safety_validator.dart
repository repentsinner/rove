import 'dart:math';

import 'package:gcode_core/gcode_core.dart' show Point;
import 'package:vector_math/vector_math_64.dart' as vm;

import '../entities/machine_status.dart';
import '../value_objects/work_envelope.dart';

/// Domain service for safety validation and movement filtering
///
/// This service implements application-level safety checking by comparing
/// MACHINE POSITION (MPos) against the Work Envelope boundaries.
///
/// Key Concepts:
/// - Work Envelope: grblHAL's soft limits boundary (hard limits minus pulloff distance)
/// - Machine Position: Absolute position of the machine tool/spindle (MPos)
/// - Work Position: Position of the workpiece in work coordinate system (WPos)
///
/// We check: Machine Position + Movement Vector vs Work Envelope
/// This prevents machine crashes by staying within safe travel boundaries.
///
/// This domain service centralizes all business validation logic that was
/// previously scattered across utility classes, following DDD principles.
class SafetyValidator {
  /// Returns why a hold-jog to the envelope edge is unavailable, or null
  /// when the controller reports the machine homed (§spec:jogging).
  ///
  /// [homingEnabled] is the controller's homing setting, null until it
  /// reports it. With homing off, machine positions count from power-up,
  /// so there is no envelope edge to run to and nothing to home.
  static String? holdJogRefusal({
    required bool? homingEnabled,
    required bool? isHomed,
  }) => switch ((homingEnabled, isHomed)) {
    (_, true) => null,
    (null, _) =>
      'Continuous jog waits for the controller to report its homing '
          'settings.',
    (false, _) =>
      'Homing is off on this controller, so positions count from power-up '
          'and continuous jog has no travel edge to stop at. Use Step mode.',
    (true, _) =>
      'Continuous jog requires a homed machine. Home the machine first.',
  };

  /// Why a step jog of [distance] mm on [axis] is not sent: from [position]
  /// it would end past [limit], the furthest the envelope lets it reach.
  /// A step jog moves exactly as far as asked or not at all
  /// (§spec:jogging), so the reason names the jog and both ends in the
  /// coordinates the caller passes, which are the ones the DRO shows.
  static String stepJogRefusal({
    required String axis,
    required double distance,
    required double position,
    required double limit,
  }) {
    final sign = distance < 0 ? '-' : '+';
    final step = _trimmed(distance.abs());
    final end = (position + distance).toStringAsFixed(_positionDecimals);
    final edge = limit.toStringAsFixed(_positionDecimals);

    return '$axis$sign jog of $step mm not sent: it would end at $axis $end, '
        'past the limit at $axis $edge.';
  }

  /// Decimals of a position in a refusal: a micron, as the DRO shows it.
  static const int _positionDecimals = 3;

  /// [value] to a micron, without trailing zeros: 50, 0.1.
  static String _trimmed(double value) => value
      .toStringAsFixed(_positionDecimals)
      .replaceFirst(RegExp(r'\.?0+$'), '');

  /// Safety buffer distance from soft limit boundaries (in machine units)
  /// This prevents movements that would get too close to the actual limits
  static const double defaultSafetyBuffer = 1.0; // 1mm buffer

  /// Minimum movement threshold to avoid numerical precision issues
  static const double minMovementThreshold = 0.001; // 1 micron

  /// Check if soft limits should be enforced based on work envelope availability
  ///
  /// Note: This is independent of grblHAL's soft limits setting ($20)
  /// Our application-level filtering works best when grblHAL soft limits are disabled
  bool shouldEnforceLimits({required WorkEnvelope? workEnvelope}) {
    // Only require work envelope - we filter regardless of grblHAL soft limits setting
    return workEnvelope != null;
  }

  /// Check if a position is within the work envelope (with safety buffer)
  ///
  /// [position] The machine position to check (must be MPos, not WPos)
  /// [workEnvelope] The work envelope boundaries
  /// [customSafetyBuffer] Optional custom safety buffer (defaults to 1.0mm)
  ///
  /// Returns true if the position is within safe bounds
  bool isPositionWithinLimits(
    vm.Vector3 position,
    WorkEnvelope workEnvelope, {
    double? customSafetyBuffer,
  }) {
    final buffer = customSafetyBuffer ?? defaultSafetyBuffer;

    // Apply safety buffer to all boundaries
    final safeMinX = workEnvelope.bounds.minBounds.x + buffer;
    final safeMaxX = workEnvelope.bounds.maxBounds.x - buffer;
    final safeMinY = workEnvelope.bounds.minBounds.y + buffer;
    final safeMaxY = workEnvelope.bounds.maxBounds.y - buffer;
    final safeMinZ = workEnvelope.bounds.minBounds.z + buffer;
    final safeMaxZ = workEnvelope.bounds.maxBounds.z - buffer;

    return position.x >= safeMinX &&
        position.x <= safeMaxX &&
        position.y >= safeMinY &&
        position.y <= safeMaxY &&
        position.z >= safeMinZ &&
        position.z <= safeMaxZ;
  }

  /// Filter a 3D movement vector (X,Y,Z) to remove components that would violate soft limits
  ///
  /// IMPORTANT: [currentPosition] must be MACHINE POSITION (MPos), not work position (WPos)
  ///
  /// [requestedMovement] The desired movement vector
  /// [currentPosition] Current machine position (MPos)
  /// [workEnvelope] The work envelope boundaries
  /// [customSafetyBuffer] Optional custom safety buffer
  ///
  /// Returns the filtered movement vector, preserving safe components
  vm.Vector3 filterMovement3D({
    required vm.Vector3 requestedMovement,
    required vm.Vector3 currentPosition, // Must be machine position (MPos)
    required WorkEnvelope workEnvelope,
    double? customSafetyBuffer,
  }) {
    final buffer = customSafetyBuffer ?? defaultSafetyBuffer;
    final min = workEnvelope.bounds.minBounds;
    final max = workEnvelope.bounds.maxBounds;

    return vm.Vector3(
      axisRoom(
        requested: requestedMovement.x,
        current: currentPosition.x,
        min: min.x,
        max: max.x,
        safetyBuffer: buffer,
      ),
      axisRoom(
        requested: requestedMovement.y,
        current: currentPosition.y,
        min: min.y,
        max: max.y,
        safetyBuffer: buffer,
      ),
      axisRoom(
        requested: requestedMovement.z,
        current: currentPosition.z,
        min: min.z,
        max: max.z,
        safetyBuffer: buffer,
      ),
    );
  }

  /// The part of a move of [requested] mm on one axis that stays inside
  /// [min] to [max] from [current], a [safetyBuffer] inside each end: in
  /// the requested direction, from zero to the requested magnitude
  /// (§spec:jogging). Room below [minMovementThreshold] is none.
  ///
  /// [current] is a machine position, and [min] and [max] the axis's range
  /// in the work envelope.
  static double axisRoom({
    required double requested,
    required double current,
    required double min,
    required double max,
    double safetyBuffer = defaultSafetyBuffer,
  }) {
    final room = _filterAxis(
      requested,
      current,
      min + safetyBuffer,
      max - safetyBuffer,
    );

    return room.abs() < minMovementThreshold ? 0.0 : room;
  }

  /// Returns the part of [requested] that stays inside [safeMin] to
  /// [safeMax] from [current]: in the requested direction, from zero to
  /// the requested magnitude.
  ///
  /// The room is measured to the limit the move heads for, so a position
  /// already past that limit gives no room rather than a move back, and a
  /// move toward the inside from past the other limit keeps its length.
  static double _filterAxis(
    double requested,
    double current,
    double safeMin,
    double safeMax,
  ) {
    if (requested > 0) return max(0.0, min(requested, safeMax - current));
    if (requested < 0) return min(0.0, max(requested, safeMin - current));
    return 0.0;
  }

  /// Filter a 2D movement vector (X,Y) to remove components that would violate soft limits
  ///
  /// IMPORTANT: [currentPosition] must be MACHINE POSITION (MPos), not work position (WPos)
  ///
  /// [requestedMovement] The desired 2D movement vector
  /// [currentPosition] Current machine position (MPos)
  /// [workEnvelope] The work envelope boundaries
  /// [customSafetyBuffer] Optional custom safety buffer
  ///
  /// Returns the filtered movement vector, preserving safe components
  vm.Vector2 filterMovement2D({
    required vm.Vector2 requestedMovement,
    required vm.Vector3 currentPosition, // Must be machine position (MPos)
    required WorkEnvelope workEnvelope,
    double? customSafetyBuffer,
  }) {
    // Convert to 3D, filter, then convert back to 2D
    final requestedMovement3D = vm.Vector3(
      requestedMovement.x,
      requestedMovement.y,
      0.0,
    );
    final filtered3D = filterMovement3D(
      requestedMovement: requestedMovement3D,
      currentPosition: currentPosition,
      workEnvelope: workEnvelope,
      customSafetyBuffer: customSafetyBuffer,
    );

    return vm.Vector2(filtered3D.x, filtered3D.y);
  }

  /// Filter 2D joystick input (X,Y) to respect soft limits
  ///
  /// This is the key method for 2D joystick processing pipeline.
  /// Handles coordinate system conversion between joystick and CNC coordinates.
  ///
  /// [rawX] Normalized joystick X input (-1.0 to 1.0)
  /// [rawY] Normalized joystick Y input (-1.0 to 1.0)
  /// [currentPosition] Current machine position (MPos)
  /// [workEnvelope] The work envelope boundaries
  /// [baseDistance] Base movement distance for normalization
  ///
  /// Returns filtered joystick input in joystick coordinate system
  vm.Vector2 filterJoystickInput({
    required double rawX,
    required double rawY,
    required vm.Vector3 currentPosition,
    required WorkEnvelope workEnvelope,
    required double baseDistance,
  }) {
    // Handle zero base distance gracefully
    if (baseDistance == 0.0) {
      return vm.Vector2.zero();
    }

    // Convert normalized joystick input to movement distances
    // CRITICAL: Convert to CNC coordinates here (Y-axis inversion)
    final requestedMovement = vm.Vector2(
      rawX * baseDistance,
      -rawY *
          baseDistance, // Invert Y: joystick Y+ (down) → CNC Y- (towards operator)
    );

    // Apply soft limit filtering
    final filteredMovement = filterMovement2D(
      requestedMovement: requestedMovement,
      currentPosition: currentPosition,
      workEnvelope: workEnvelope,
    );

    // Convert back to normalized joystick coordinates
    return vm.Vector2(
      filteredMovement.x / baseDistance,
      -filteredMovement.y /
          baseDistance, // Convert back from CNC Y to joystick Y coordinates
    );
  }

  /// Filter 3D joystick input (X,Y,Z) to respect soft limits
  ///
  /// This method supports optional Z-axis input for 3D joystick processing.
  /// Handles coordinate system conversion between joystick and CNC coordinates.
  ///
  /// [rawX] Normalized joystick X input (-1.0 to 1.0)
  /// [rawY] Normalized joystick Y input (-1.0 to 1.0)
  /// [rawZ] Normalized joystick Z input (-1.0 to 1.0)
  /// [currentPosition] Current machine position (MPos)
  /// [workEnvelope] The work envelope boundaries
  /// [baseDistance] Base movement distance for normalization
  ///
  /// Returns filtered joystick input in joystick coordinate system
  vm.Vector3 filterJoystickInput3D({
    required double rawX,
    required double rawY,
    required double rawZ,
    required vm.Vector3 currentPosition,
    required WorkEnvelope workEnvelope,
    required double baseDistance,
  }) {
    // Handle zero base distance gracefully
    if (baseDistance == 0.0) {
      return vm.Vector3.zero();
    }

    // Convert normalized joystick input to movement distances
    // CRITICAL: Convert to CNC coordinates (Y-axis inversion, Z-axis direct)
    final requestedMovement = vm.Vector3(
      rawX * baseDistance,
      -rawY *
          baseDistance, // Invert Y: joystick Y+ (down) → CNC Y- (towards operator)
      rawZ *
          baseDistance, // Z-axis: joystick Z+ (up) → CNC Z+ (up, away from workpiece)
    );

    // Apply soft limit filtering
    final filteredMovement = filterMovement3D(
      requestedMovement: requestedMovement,
      currentPosition: currentPosition,
      workEnvelope: workEnvelope,
    );

    // Convert back to normalized joystick coordinates
    return vm.Vector3(
      filteredMovement.x / baseDistance,
      -filteredMovement.y /
          baseDistance, // Convert back from CNC Y to joystick Y coordinates
      filteredMovement.z / baseDistance, // Z-axis direct conversion back
    );
  }

  /// Calculate the maximum safe distance for a single-axis movement
  ///
  /// [currentPosition] Current position on the axis
  /// [direction] Movement direction (+1 or -1)
  /// [minBound] Minimum boundary for the axis
  /// [maxBound] Maximum boundary for the axis
  ///
  /// Returns the maximum safe distance that can be moved in the given direction
  double getMaxSafeDistance({
    required double currentPosition,
    required double direction, // +1 or -1
    required double minBound,
    required double maxBound,
  }) {
    if (direction > 0) {
      // Moving in positive direction
      return max(0.0, maxBound - currentPosition);
    } else if (direction < 0) {
      // Moving in negative direction
      return max(0.0, currentPosition - minBound);
    } else {
      // No movement
      return 0.0;
    }
  }

  /// Check if any movement is possible from current position
  ///
  /// [currentPosition] Current machine position (MPos)
  /// [workEnvelope] The work envelope boundaries
  ///
  /// Returns true if movement is possible in at least one direction
  bool hasMovementSpace({
    required vm.Vector3 currentPosition,
    required WorkEnvelope workEnvelope,
  }) {
    // Check if we can move in any direction
    final canMoveXPos = currentPosition.x < workEnvelope.bounds.maxBounds.x;
    final canMoveXNeg = currentPosition.x > workEnvelope.bounds.minBounds.x;
    final canMoveYPos = currentPosition.y < workEnvelope.bounds.maxBounds.y;
    final canMoveYNeg = currentPosition.y > workEnvelope.bounds.minBounds.y;

    return canMoveXPos || canMoveXNeg || canMoveYPos || canMoveYNeg;
  }

  // Coordinate & State-Gated Validation Methods
  // =============================================

  /// Maximum plausible coordinate value (±10,000 mm).
  ///
  /// Rejects positions that likely indicate a parsing or sensor error
  /// rather than real machine travel. Most hobby/prosumer CNC machines
  /// have travel well under 2,000 mm per axis.
  static const double maxCoordinate = 10000.0;

  /// Sanity-check that [position] falls within ±[maxCoordinate] on every
  /// linear axis.
  ///
  /// This is a coarse reject filter, not a work-envelope check. It catches
  /// garbage values (NaN-adjacent, overflow) before they propagate into
  /// the domain model.
  bool isValidCoordinates(Point position) {
    return position.x.abs() <= maxCoordinate &&
        position.y.abs() <= maxCoordinate &&
        position.z.abs() <= maxCoordinate;
  }

  /// Whether the machine state permits position updates.
  ///
  /// Position reports arrive in Idle, Jog, and Run states. Other states
  /// (Alarm, Hold, Homing, etc.) either don't produce position data or
  /// the data should not update the domain model.
  ///
  /// Allowing updates during `running` is intentional — it matches
  /// `canAcceptGCode` behavior and lets the DRO track progress.
  bool canUpdatePosition(MachineStatus status) {
    return status == .idle || status == .jogging || status == .running;
  }

  // Machine State Safety Validation Methods
  // ==========================================

  /// Get all machine statuses that allow jogging operations
  Set<MachineStatus> get jogSafeStates => {.idle, .jogging, .check};

  /// Validate if the machine can accept G-code commands
  bool canAcceptGCode({
    required bool hasController,
    required bool isOnline,
    required MachineStatus currentStatus,
  }) {
    if (!hasController || !isOnline) {
      return false;
    }

    // Can accept G-code when idle or already running programs
    return currentStatus == .idle ||
        currentStatus == .running ||
        currentStatus == .paused;
  }

  /// Validate if emergency stop operations can be performed
  bool canEmergencyStop({required bool hasController, required bool isOnline}) {
    // Emergency stop should always be available when connected
    return hasController && isOnline;
  }
}
