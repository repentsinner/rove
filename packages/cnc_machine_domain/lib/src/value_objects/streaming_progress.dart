import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Reports, as an error on a feed's progress stream, that the feed stopped
/// at a line of the program before the program's end. The lines after it
/// would run without it, so the run ends in error at that line.
// ignore: prefer-match-file-name
@immutable
sealed class ProgramFeedEnded extends Equatable implements Exception {
  const ProgramFeedEnded({required this.lineIndex});

  /// 0-based file line index of the line the feed stopped at.
  final int lineIndex;

  /// What stopped the feed, as the operator reads it.
  String get reason;
}

/// The link did not send a line of the program.
// ignore: prefer-match-file-name
final class ProgramLineNotSent extends ProgramFeedEnded {
  const ProgramLineNotSent({required super.lineIndex});

  @override
  String get reason => 'line ${lineIndex + 1} was not sent to the controller';

  @override
  List<Object?> get props => [lineIndex];

  @override
  String toString() => 'ProgramLineNotSent(line: $lineIndex)';
}

/// The controller refused a line of the program with `error:[errorCode]`.
///
/// The runner resets the controller when it reads this, because the
/// controller holds the error and a `$` line would clear it and run the
/// lines after the refused one (§spec:program-execution).
// ignore: prefer-match-file-name
final class ProgramLineRefused extends ProgramFeedEnded {
  const ProgramLineRefused({required super.lineIndex, required this.errorCode});

  /// The code of the controller's `error:N` reply, -1 when it carries none.
  final int errorCode;

  @override
  String get reason =>
      'the controller refused line ${lineIndex + 1} with error $errorCode '
      'and was reset';

  @override
  List<Object?> get props => [lineIndex, errorCode];

  @override
  String toString() =>
      'ProgramLineRefused(line: $lineIndex, error: $errorCode)';
}

/// Error encountered during G-code streaming
// ignore: prefer-match-file-name
@immutable
class StreamingError extends Equatable {
  /// Zero-based index of the command in the program
  final int lineIndex;

  /// grblHAL error code from the `error:N` response
  final int errorCode;

  /// The G-code command that triggered the error
  final String commandText;

  /// Human-readable description from `$EE` metadata, if available
  final String? description;

  const StreamingError({
    required this.lineIndex,
    required this.errorCode,
    required this.commandText,
    this.description,
  });

  /// Create a copy with a description added
  StreamingError withDescription(String description) {
    return StreamingError(
      lineIndex: lineIndex,
      errorCode: errorCode,
      commandText: commandText,
      description: description,
    );
  }

  @override
  List<Object?> get props => [lineIndex, errorCode, commandText, description];

  @override
  String toString() {
    final desc = description != null ? ', desc: $description' : '';

    return 'StreamingError(line: $lineIndex, error: $errorCode, '
        'command: $commandText$desc)';
  }
}

/// Progress snapshot emitted during buffer-aware G-code streaming
@immutable
class StreamingProgress extends Equatable {
  /// Total commands written to transport
  final int commandsSent;

  /// Total `ok` responses received (commands fully executed)
  final int commandsAcknowledged;

  /// Errors encountered during streaming
  final List<StreamingError> errors;

  /// Current bytes occupying the controller's RX buffer
  final int bytesInFlight;

  /// True when all commands have been sent AND all acknowledged
  final bool isComplete;

  /// Resolved execution line index from Bf:-based planner-drain inference.
  ///
  /// Non-null when `Bf:` reports full planner capacity (planner empty) and
  /// the pending queue holds a command whose `ok` is held by grblHAL
  /// (M6/M0/M1). That command is executing — this is its file line index.
  ///
  /// Null during active motion when `Ln:` is the better signal, or when
  /// the planner is not drained.
  final int? executingLineIndex;

  StreamingProgress({
    required this.commandsSent,
    required this.commandsAcknowledged,
    required List<StreamingError> errors,
    required this.bytesInFlight,
    required this.isComplete,
    this.executingLineIndex,
  }) : errors = List.unmodifiable(errors);

  /// Initial progress before any commands are sent
  static final empty = StreamingProgress(
    commandsSent: 0,
    commandsAcknowledged: 0,
    errors: const [],
    bytesInFlight: 0,
    isComplete: false,
  );

  @override
  List<Object?> get props => [
    commandsSent,
    commandsAcknowledged,
    errors,
    bytesInFlight,
    isComplete,
    executingLineIndex,
  ];

  @override
  String toString() =>
      'StreamingProgress(sent: $commandsSent, acked: $commandsAcknowledged, '
      'errors: ${errors.length}, inFlight: $bytesInFlight, '
      'complete: $isComplete, execLine: $executingLineIndex)';
}
