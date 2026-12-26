import 'dart:async';
import 'dart:collection';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:logging/logging.dart';

import 'grbl_protocol_service.dart';
import 'outbound_line_record.dart';

final _log = Logger('CharacterCountingStreamingService');

/// A command awaiting acknowledgment from the controller.
class _PendingCommand {
  final String command;
  final int byteCount;
  final int lineIndex;

  const _PendingCommand({
    required this.command,
    required this.byteCount,
    required this.lineIndex,
  });
}

/// Buffer-aware G-code streaming using the character-counting protocol.
///
/// Gates command sending so that the controller's RX buffer is never
/// overflowed. Each `ok` or `error:N` that answers a line of the program
/// retires exactly one queued command in FIFO order.
///
/// The link carries other subsystems' lines too: connect-time queries,
/// polls, console input. Their bytes share the receive buffer and their
/// replies look the same as the program's. So the sender takes every fact
/// about the link from the seam's one record of outbound lines
/// ([OutboundLineRecord]). The record, which owns the receive capacity,
/// says whether the next line may go. A reply retires a line only when the
/// record hands it to this run, and a line whose reply the record proves
/// lost is retired the same way. And the feed ends the moment the record
/// starts a new epoch, because the controller no longer holds what the run
/// fed.
///
/// When [bufferStatusStream] and [plannerBlockCapacity] are provided,
/// performs Bf:-based planner-drain inference: when the planner reports
/// full capacity and the pending queue is non-empty, grblHAL is holding
/// `ok` on the first pending command (M6/M0/M1) — that command is
/// executing. The first pending command's `lineIndex` is the executing
/// line.
class CharacterCountingStreamingService implements CommandStreamingService {
  final CommunicationRepository _communicationRepository;
  final OutboundLineRecord _lineRecord;

  /// The record's epoch when the run started.
  int _epoch = 0;

  /// This run as the record knows it, until the run ends.
  LineRunListener? _run;

  /// Whether the record started a new epoch under the run: the controller
  /// restarted or the link closed. Nothing more is fed.
  bool _linkReset = false;

  /// Whether the link refused a line of the run. Nothing more is fed: the
  /// lines after it would run without it.
  bool _sendRefused = false;

  /// Whether the controller refused a line of the run. Nothing more is fed
  /// or retired: the controller refuses the lines after it with the error
  /// it holds, and the run is over.
  bool _lineRefused = false;

  /// Optional stream of Bf: buffer status reports for drain inference.
  final Stream<({int plannerBlocksAvailable, int rxBytesAvailable})>?
  _bufferStatusStream;

  /// Total planner blocks from OPT message. When Bf: reports this many
  /// blocks available, the planner is empty.
  final int? _plannerBlockCapacity;

  /// FIFO of commands sent but not yet acknowledged.
  final Queue<_PendingCommand> _pendingQueue = Queue<_PendingCommand>();

  /// Bytes of the run's own unanswered lines, for progress reporting.
  int _bytesInFlight = 0;

  /// Index into the command list for the next command to send.
  int _sendIndex = 0;

  /// Total commands sent to transport.
  int _commandsSent = 0;

  /// Total acknowledgments received.
  int _commandsAcknowledged = 0;

  /// Accumulated streaming errors.
  final List<StreamingError> _errors = [];

  /// The full command list for the current program.
  List<String> _commands = const [];

  /// Bytes each command takes on the wire, counted once.
  List<int> _wireBytes = const [];

  /// Maps command index to 0-based file line index.
  List<int> _lineIndices = const [];

  /// Whether sending is paused.
  bool _isPaused = false;

  /// Whether a flow hold is active (stale buffer data).
  bool _isFlowHeld = false;

  /// Whether streaming has been stopped.
  bool _isStopped = false;

  /// Line index of the last acknowledged command.
  int? _lastAckedLineIndex;

  /// Resolved executing line index from Bf:-based drain inference.
  /// Non-null when Bf: confirms planner drained and pending queue holds
  /// a command whose `ok` is being held by grblHAL (M6/M0/M1).
  int? _executingLineIndex;

  /// Subscription to the buffer status stream.
  StreamSubscription<({int plannerBlocksAvailable, int rxBytesAvailable})>?
  _bufferStatusSubscription;

  /// Controller for emitting progress updates.
  // ignore: close_sinks — closed in _cleanup()
  StreamController<StreamingProgress>? _progressController;

  CharacterCountingStreamingService({
    required CommunicationRepository communicationRepository,
    required OutboundLineRecord lineRecord,
    Stream<({int plannerBlocksAvailable, int rxBytesAvailable})>?
    bufferStatusStream,
    int? plannerBlockCapacity,
  }) : _communicationRepository = communicationRepository,
       _lineRecord = lineRecord,
       _bufferStatusStream = bufferStatusStream,
       _plannerBlockCapacity = plannerBlockCapacity;

  @override
  Stream<StreamingProgress> streamProgram(
    List<String> commands, {
    required List<int> lineIndices,
  }) {
    if (_progressController != null) {
      throw StateError('streamProgram() called while already streaming');
    }

    _commands = commands;
    _wireBytes = [
      for (final command in commands)
        GrblProtocolService.wireByteCount(command),
    ];
    _lineIndices = lineIndices;
    _sendIndex = 0;
    _commandsSent = 0;
    _commandsAcknowledged = 0;
    _errors.clear();
    _pendingQueue.clear();
    _bytesInFlight = 0;
    _isPaused = false;
    _isFlowHeld = false;
    _isStopped = false;
    _sendRefused = false;
    _lineRefused = false;
    _lastAckedLineIndex = null;
    // owns: the line executing, this sender's program counter
    _executingLineIndex = null;

    _progressController = StreamController<StreamingProgress>(
      onCancel: _cleanup,
    );

    _log.info('Starting stream of ${commands.length} commands');

    _linkReset = false;
    _epoch = _lineRecord.epoch;
    final run = LineRunCallbacks(
      lineAnswered: _onLineAnswered,
      roomFreed: _onRoomFreed,
      lineLost: _onLineLost,
    );
    _run = run;
    _lineRecord.beginRun(run);

    // Subscribe to Bf: updates for planner-drain inference
    if (_bufferStatusStream != null && _plannerBlockCapacity != null) {
      _bufferStatusSubscription = _bufferStatusStream.listen(
        _onBufferStatusUpdate,
      );
    }

    final stream = _progressController!.stream;

    // Kick off initial send burst
    _sendAvailable();

    return stream;
  }

  @override
  void pause() {
    _isPaused = true;
    _log.fine('Streaming paused');
  }

  @override
  void resume() {
    _isPaused = false;
    _log.fine('Streaming resumed');
    _sendAvailable();
  }

  @override
  void flowHold() {
    if (_isFlowHeld) return;
    _isFlowHeld = true;
    _log.info('Flow hold imposed — stale buffer data');
  }

  @override
  void flowRelease() {
    if (!_isFlowHeld) return;
    _isFlowHeld = false;
    _log.info('Flow hold released');
    _sendAvailable();
  }

  @override
  bool get isFlowHeld => _isFlowHeld;

  @override
  void stop() {
    _isStopped = true;
    _pendingQueue.clear();
    _bytesInFlight = 0;
    _log.fine('Streaming stopped');
    _emitProgress();
    _cleanup();
  }

  /// Send as many queued commands as the buffer permits.
  void _sendAvailable() {
    if (_ended) return;

    _fill();
    _emitProgress();

    // Handle immediate completion (empty command list or all already acked)
    if (_sendIndex >= _commands.length &&
        _commandsAcknowledged >= _commands.length) {
      _cleanup();
    }
  }

  /// Sends lines while the receive buffer has room for the next one.
  /// Returns whether it sent any.
  bool _fill() {
    // Checked before every send, in the call stack that emptied the
    // record: with its lines gone the record reads as an empty buffer, and
    // filling it would run the middle of the program on a controller that
    // just restarted.
    if (_lineRecord.epoch != _epoch) {
      if (!_linkReset) {
        _linkReset = true;
        _log.warning('Feed ended: the controller restarted or the link closed');
      }

      return false;
    }

    final sentBefore = _commandsSent;

    while (!_isPaused &&
        !_isFlowHeld &&
        !_isStopped &&
        !_sendRefused &&
        !_lineRefused &&
        _sendIndex < _commands.length) {
      final command = _commands[_sendIndex];
      final bytes = _wireBytes[_sendIndex];

      // No room, or another subsystem's waiting line is due it first —
      // wait for a reply to free space, whoever it answers.
      if (!_lineRecord.mayFeed(bytes)) break;

      final pending = _PendingCommand(
        command: command,
        byteCount: bytes,
        lineIndex: _sendIndex < _lineIndices.length
            ? _lineIndices[_sendIndex]
            : _sendIndex,
      );
      // Queued before the send, so a reply delivered inside the send finds
      // the line it answers.
      _pendingQueue.add(pending);
      _bytesInFlight += bytes;
      _commandsSent++;
      _sendIndex++;

      unawaited(
        _communicationRepository
            .sendCommand(SystemCommand(command), origin: MessageOrigin.program)
            .then((sent) {
              if (!sent) _onSendRefused(pending);
            }),
      );

      // Log first 3 commands at INFO for diagnostic visibility
      if (_commandsSent <= 3) {
        _log.info(
          'Sent [$_commandsSent/${_commands.length}]: '
          '"$command" (${bytes}B, inFlight: $_bytesInFlight)',
        );
      } else {
        _log.finest(
          () =>
              'Sent [$_commandsSent/${_commands.length}]: '
              '$command (${bytes}B, inFlight: $_bytesInFlight)',
        );
      }
    }

    return _commandsSent > sentBefore;
  }

  /// Whether the run is over for this service: stopped, ended at a refused
  /// line, or cleaned up.
  bool get _ended => _isStopped || _lineRefused || _progressController == null;

  /// Handles a reply to a line that is not this run's. It retires none of
  /// the run's lines, and it frees the space its own line held, which may
  /// admit the next one.
  void _onRoomFreed() {
    if (_ended) return;
    if (_fill()) _emitProgress();
  }

  /// Handles the link's refusal of [pending]: the record had room for the
  /// line and the send still failed. The line is not on the wire, so it
  /// leaves the pending queue, and the feed ends with an error on the
  /// progress stream, which stays open because the program was not
  /// streamed to its end.
  void _onSendRefused(_PendingCommand pending) {
    if (_ended || !_pendingQueue.remove(pending)) return;
    _bytesInFlight -= pending.byteCount;
    _commandsSent--;
    _sendRefused = true;
    _log.severe('Feed ended: line ${pending.lineIndex} was not sent');
    _progressController?.addError(
      ProgramLineNotSent(lineIndex: pending.lineIndex),
    );
    _emitProgress();
  }

  /// Handles the loss of the reply to this run's oldest line. The
  /// controller executed the line, so it is retired without a reply and
  /// the feed goes on.
  void _onLineLost() {
    _log.warning('Line retired without a reply');
    _retireOldest(null);
  }

  /// Handles the `ok` or `error:N` that answers this run's oldest line.
  void _onLineAnswered(String reply) => _retireOldest(reply);

  /// Retires this run's oldest line with the controller's [reply], or
  /// with none when the reply was lost.
  ///
  /// A refusal ends the feed in this call, before the room it frees admits
  /// another line, with a [ProgramLineRefused] error on the progress
  /// stream. The stream stays open, because the program was not streamed
  /// to its end.
  void _retireOldest(String? reply) {
    if (_ended || _pendingQueue.isEmpty) return;

    final retired = _pendingQueue.removeFirst();
    _bytesInFlight -= retired.byteCount;
    _commandsAcknowledged++;
    _lastAckedLineIndex = retired.lineIndex;

    final errorCode = reply == null ? null : _parseErrorCode(reply);
    if (errorCode != null) {
      final error = StreamingError(
        lineIndex: retired.lineIndex,
        errorCode: errorCode,
        commandText: retired.command,
      );
      _errors.add(error);
      _lineRefused = true;
      _log.warning(
        'Feed ended: error $errorCode on line ${retired.lineIndex}: '
        '${retired.command}',
      );
      _emitProgress();
      _progressController?.addError(
        ProgramLineRefused(lineIndex: retired.lineIndex, errorCode: errorCode),
      );

      return;
    } else {
      // Log first 3 acks at INFO for diagnostic visibility
      if (_commandsAcknowledged <= 3) {
        _log.info(
          'Ack [$_commandsAcknowledged/${_commands.length}]: '
          '"${retired.command}" (inFlight: $_bytesInFlight)',
        );
      } else {
        _log.finest(
          () =>
              'Ack [$_commandsAcknowledged/${_commands.length}]: '
              '${retired.command} (inFlight: $_bytesInFlight)',
        );
      }
    }

    _emitProgress();

    // Check completion
    if (_commandsAcknowledged >= _commands.length &&
        _sendIndex >= _commands.length) {
      _log.info(
        'Streaming complete: $_commandsAcknowledged commands acked, '
        '${_errors.length} errors',
      );
      _cleanup();

      return;
    }

    // Try to send more
    _sendAvailable();
  }

  /// The numeric code of an `error:N` reply, -1 when it carries none, and
  /// null for `ok`.
  int? _parseErrorCode(String reply) {
    if (!reply.startsWith('error:')) return null;
    final match = RegExp(r'error:(\d+)').firstMatch(reply);

    return match == null ? -1 : int.parse(match.group(1)!);
  }

  /// Handle Bf: buffer status update for planner-drain inference.
  ///
  /// When plannerBlocksAvailable equals total capacity and the pending
  /// queue is non-empty, grblHAL has drained the planner through the
  /// last acked command. grblHAL acks M6 at parse time, then holds `ok`
  /// on the next command until M6 execution completes (cycle start).
  /// The last acked command's line index is the executing line.
  void _onBufferStatusUpdate(
    ({int plannerBlocksAvailable, int rxBytesAvailable}) status,
  ) {
    if (_isStopped) return;

    final capacity = _plannerBlockCapacity;
    if (capacity == null) return;

    if (status.plannerBlocksAvailable >= capacity &&
        _pendingQueue.isNotEmpty &&
        _lastAckedLineIndex != null) {
      // owns: the line executing, this sender's program counter
      _executingLineIndex = _lastAckedLineIndex;
      _log.fine('Planner drained — executingLineIndex: $_executingLineIndex');
      _emitProgress();
    } else if (_executingLineIndex != null &&
        status.plannerBlocksAvailable < capacity) {
      // Planner refilled — clear stale drain inference so downstream
      // consumers revert to Ln: as the primary line source.
      // owns: the line executing, this sender's program counter
      _executingLineIndex = null;
      _emitProgress();
    }
  }

  /// Emit the current progress snapshot.
  void _emitProgress() {
    final controller = _progressController;
    if (controller == null || controller.isClosed) return;

    final allSent = _sendIndex >= _commands.length;
    final allAcked = _commandsAcknowledged >= _commands.length;

    controller.add(
      StreamingProgress(
        commandsSent: _commandsSent,
        commandsAcknowledged: _commandsAcknowledged,
        errors: List.unmodifiable(_errors),
        bytesInFlight: _bytesInFlight,
        // A refused last line leaves every line answered, and the program
        // still not run to its end.
        isComplete: allSent && allAcked && !_lineRefused,
        executingLineIndex: _executingLineIndex,
      ),
    );
  }

  /// Clean up subscriptions and close the progress stream.
  void _cleanup() {
    if (_run case final run?) _lineRecord.endRun(run);
    _run = null;
    _bufferStatusSubscription?.cancel();
    _bufferStatusSubscription = null;
    final controller = _progressController;
    if (controller != null && !controller.isClosed) {
      controller.close();
    }
    _progressController = null;
  }
}

/// Factory that creates per-execution [CharacterCountingStreamingService]
/// instances.
class CharacterCountingStreamingServiceFactory
    implements CommandStreamingServiceFactory {
  final CommunicationRepository _communicationRepository;
  final OutboundLineRecord _lineRecord;

  /// [lineRecord] is the command seam's record of outbound lines.
  CharacterCountingStreamingServiceFactory({
    required CommunicationRepository communicationRepository,
    required OutboundLineRecord lineRecord,
  }) : _communicationRepository = communicationRepository,
       _lineRecord = lineRecord;

  @override
  CommandStreamingService create({
    Stream<({int plannerBlocksAvailable, int rxBytesAvailable})>?
    bufferStatusStream,
    int? plannerBlockCapacity,
  }) {
    return CharacterCountingStreamingService(
      communicationRepository: _communicationRepository,
      lineRecord: _lineRecord,
      bufferStatusStream: bufferStatusStream,
      plannerBlockCapacity: plannerBlockCapacity,
    );
  }
}
