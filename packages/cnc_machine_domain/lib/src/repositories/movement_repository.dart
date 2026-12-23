import 'package:gcode_core/gcode_core.dart';
import '../common/result.dart';

/// Repository interface for managing CNC machine movement operations
///
/// This repository handles all movement-related commands including discrete
/// and continuous jogging, feed controls, and motion safety operations.
/// It encapsulates the grblHAL movement command semantics while providing
/// clean domain-driven interfaces.
abstract class MovementRepository {
  /// Execute discrete jog operation
  ///
  /// Sends a discrete jog command to move the specified axis by the given
  /// distance at the specified feed rate. The command uses relative
  /// positioning (G91 mode) for the movement.
  ///
  /// [axis] The axis to move (X, Y, Z)
  /// [distance] The distance to move (positive or negative)
  /// [feedRate] The feed rate for the movement
  ///
  /// Returns Result with success indication or error details
  Future<Result<void, String>> executeDiscreteJog(
    Axis axis,
    double distance,
    FeedRate feedRate,
  );

  /// Execute continuous jog command with multi-axis movement
  ///
  /// Executes a continuous jog command supporting multi-axis movement with
  /// precise distance and feed rate control. Uses relative positioning (G91 mode)
  /// and builds appropriate G-code commands for grblHAL execution.
  ///
  /// [xDistance] The X-axis distance to move (can be 0 for no X movement)
  /// [yDistance] The Y-axis distance to move (can be 0 for no Y movement)
  /// [zDistance] Optional Z-axis distance to move (null for no Z movement)
  /// [feedRate] The feed rate for the movement
  ///
  /// Returns Result with success indication or error details
  Future<Result<void, String>> executeContinuousJogCommand(
    double xDistance,
    double yDistance,
    double? zDistance,
    double feedRate,
  );

  /// Stop continuous jog operation
  ///
  /// Immediately stops any continuous jog operation in progress by sending
  /// a [JogCancelCommand] real-time command.
  ///
  /// Returns Result with success indication or error details
  Future<Result<void, String>> stopContinuousJog();

  /// Send feed hold command (future implementation)
  ///
  /// Pauses the current program or jog operation while maintaining
  /// position and state. Movement can be resumed with cycle start.
  ///
  /// Returns Result with success indication or error details
  Future<Result<void, String>> feedHold();

  /// Send cycle start command (future implementation)
  ///
  /// Resumes program execution or jog operation after a feed hold.
  /// Also used to start program execution from idle state.
  ///
  /// Returns Result with success indication or error details
  Future<Result<void, String>> cycleStart();
}
