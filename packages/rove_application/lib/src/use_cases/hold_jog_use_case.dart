import 'package:gcode_core/gcode_core.dart';
import 'package:rove_domain/rove_domain.dart';

import 'discrete_jog_use_case.dart';

/// Button-hold continuous jog use case.
///
/// @spec §spec:jogging, §spec:linuxcnc-jog-control — On press, dispatches a typed
/// [ContinuousJogCommand] toward the work-envelope edge along the
/// commanded axis at the resolved feed rate; on release the BLoC calls
/// [stopHold] (jog cancel). Each backend renders it natively: grblHAL
/// runs a `$J=`-to-edge move (it has no continuous primitive), LinuxCNC
/// runs its native `JOG_CONTINUOUS` — the signed edge distance carries
/// direction and the controller's own soft limits bound the motion.
/// Emitting a discrete jog instead made LinuxCNC fake the hold with a
/// large `JOG_INCREMENT`, which it dispatches unreliably.
///
/// Distinct from [ContinuousJogUseCase], which implements the
/// polled-analog mechanism (short repeated moves at ~60 Hz with
/// buffer-aware timing).
///
/// The use case is pure orchestration over [MovementRepository]:
/// envelope-edge distance and per-axis feed-rate resolution happen
/// in the calling BLoC, which already subscribes to the relevant
/// cubits. The use case validates the resolved values and dispatches.
class HoldJogUseCase {
  final MovementRepository _movementRepository;

  const HoldJogUseCase({required MovementRepository movementRepository})
    : _movementRepository = movementRepository;

  /// Start a button-hold jog.
  ///
  /// [signedDistance] — signed distance (mm) along [axis] reaching
  /// the work-envelope edge in the commanded direction. The BLoC
  /// computes this from current MPos, the axis's `$13x` max travel,
  /// and the direction.
  /// [feedRate] — resolved feed rate (`percent × $11x`) for [axis].
  Future<Result<void, JogError>> startHold(
    Axis axis,
    double signedDistance,
    FeedRate feedRate,
  ) async {
    if (feedRate.value <= 0) {
      return const Result.failure(
        JogError(
          type: .invalidParameters,
          message: 'Feed rate must be positive for hold-jog',
        ),
      );
    }
    if (signedDistance == 0.0) {
      return const Result.failure(
        JogError(
          type: .movementBlocked,
          message:
              'No envelope room to jog this direction — already at the edge',
        ),
      );
    }

    // A continuous jog (not a discrete one): the signed edge distance
    // carries direction, and each backend renders its native form —
    // grblHAL a `$J=`-to-edge move, LinuxCNC a native JOG_CONTINUOUS
    // (§spec:linuxcnc-jog-control). A discrete jog made LinuxCNC emulate the hold with a
    // large JOG_INCREMENT, which it dispatches unreliably.
    final result = await _movementRepository.executeContinuousJogCommand(
      axis == Axis.x ? signedDistance : 0.0,
      axis == Axis.y ? signedDistance : 0.0,
      axis == Axis.z ? signedDistance : null,
      feedRate.mmPerMin,
    );
    if (result.isFailure) {
      return Result.failure(
        JogError(
          type: .communicationFailed,
          message: 'Failed to dispatch hold-jog: ${result.error}',
        ),
      );
    }
    return const Result.success(null);
  }

  /// Cancel any in-flight jog motion.
  ///
  /// Sends the firmware's real-time jog-cancel command (`0x85`).
  /// Reuses [MovementRepository.stopContinuousJog] — the wire
  /// command is identical regardless of which use case dispatched
  /// the original jog.
  Future<Result<void, JogError>> stopHold() async {
    final result = await _movementRepository.stopContinuousJog();
    if (result.isFailure) {
      return Result.failure(
        JogError(
          type: .communicationFailed,
          message: 'Failed to send jog cancel: ${result.error}',
        ),
      );
    }
    return const Result.success(null);
  }
}
