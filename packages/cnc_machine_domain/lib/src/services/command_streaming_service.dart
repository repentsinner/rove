import '../value_objects/streaming_progress.dart';

/// Interface for buffer-aware G-code command streaming
///
/// Implementations track bytes in flight and gate command sending
/// based on the controller's RX buffer capacity. Each instance
/// manages a single program execution.
abstract class CommandStreamingService {
  /// Stream G-code commands with character-counting flow control.
  ///
  /// Emits [StreamingProgress] snapshots as commands are sent and
  /// acknowledged. The stream completes when all commands have been
  /// sent and all acknowledgments received, or when [stop] is called.
  ///
  /// The feed ends at the first line the link does not send or the
  /// controller refuses, in the call that learns it, with a
  /// [ProgramFeedEnded] error on the stream. The stream then stays open,
  /// because the program was not streamed to its end.
  ///
  /// [lineIndices] maps each command's position in [commands] to a
  /// 0-based file line index. Used for Bf:-based execution position
  /// tracking. Must have the same length as [commands].
  Stream<StreamingProgress> streamProgram(
    List<String> commands, {
    required List<int> lineIndices,
  });

  /// Pause sending new commands.
  ///
  /// Does not send feed hold to the controller — that is the caller's
  /// responsibility. Acknowledgments for already-sent commands continue
  /// to be processed.
  void pause();

  /// Resume sending after [pause].
  void resume();

  /// Stop streaming, clear the send queue, and complete the stream.
  void stop();

  /// Impose a flow hold due to stale buffer data (§spec:streaming-flow-hold).
  ///
  /// Pauses command transmission without sending feed hold to the
  /// controller. Unlike [pause], this is a safety mechanism — the
  /// controller continues executing buffered commands while the sender
  /// waits for fresh buffer data before resuming.
  void flowHold();

  /// Release a previously imposed flow hold.
  ///
  /// Resumes command transmission after fresh buffer data confirms
  /// space is available.
  void flowRelease();

  /// Whether a flow hold is currently active.
  bool get isFlowHeld;
}

/// Factory that creates per-execution [CommandStreamingService] instances.
///
/// Each program execution gets a fresh service with its own FIFO queue.
/// The backend's record of the link owns the controller's receive
/// capacity, so the factory takes none.
abstract class CommandStreamingServiceFactory {
  /// Create a new streaming service for one program execution. Returns
  /// null when there is no controller to feed: no link is open, or the
  /// open link's controller paces its own program.
  ///
  /// [bufferStatusStream] and [plannerBlockCapacity] enable Bf:-based
  /// planner-drain inference. When the planner reports full capacity and
  /// the pending queue holds a command whose `ok` is held (M6/M0/M1),
  /// that command is executing — the service resolves execution position
  /// to its file line index. Both must be provided for drain inference
  /// to activate.
  CommandStreamingService? create({
    Stream<({int plannerBlocksAvailable, int rxBytesAvailable})>?
    bufferStatusStream,
    int? plannerBlockCapacity,
  });
}
