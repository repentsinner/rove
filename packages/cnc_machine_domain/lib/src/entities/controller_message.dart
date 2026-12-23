import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

import 'machine_command.dart';
import 'message_origin.dart';

/// A line the seam recorded as sent: its text, an empty string where the
/// sender did not record it, and who sent it.
@immutable
class RecordedLine extends Equatable {
  final String text;
  final MessageOrigin origin;

  const RecordedLine(this.text, this.origin);

  @override
  List<Object?> get props => [text, origin];
}

/// Message received from a CNC controller with type classification.
///
/// Domain-level representation of a raw controller message. The
/// infrastructure layer classifies incoming bytes/strings and wraps
/// them in this type before crossing the domain boundary.
@immutable
class ControllerMessage extends Equatable {
  final String content;
  final ControllerMessageType type;

  /// Whether this message echoes to the operator console
  /// (§spec:grblhal-message-routing).
  ///
  /// The send/receive seam decides this by attributing the reply to its
  /// originating command: a reply to operator-typed input echoes; the
  /// identical reply to a system poll does not. The message DATA always feeds
  /// the UI models regardless — this flag gates only the console echo.
  /// Defaults to `true` so a message constructed without origin attribution
  /// (LinuxCNC frames, tests) is not silently dropped from the console.
  ///
  /// Excluded from [props]: it is routing metadata orthogonal to message
  /// identity, and including it would split equality of otherwise-identical
  /// messages.
  final bool echoToConsole;

  /// The text of the line this reply (`ok` or an error) answers, null for
  /// a message that answers no line or a backend that does not attribute
  /// replies.
  ///
  /// A reply names no line, so the seam's record of unanswered lines
  /// supplies it. A consumer reads from it what the line may have changed
  /// on the controller (§spec:derived-state). Excluded from [props] for
  /// the reason [echoToConsole] is.
  final String? answeredLine;

  /// Who sent the line this reply answers, null when [answeredLine] is.
  final MessageOrigin? answeredOrigin;

  /// The command the line this reply answers was sent for, null when
  /// [answeredLine] is. A sender that waits on the answer to one command
  /// reads from it whether the reply is that command's
  /// (§spec:memoized-derivations, long-running derivations). Excluded from
  /// [props] for the reason [echoToConsole] is.
  final MachineCommand? answeredCommand;

  /// The lines this message proved lost: the controller executed them and
  /// their replies never arrived. Excluded from [props] for the reason
  /// [echoToConsole] is.
  final List<RecordedLine> lostLines;

  const ControllerMessage({
    required this.content,
    required this.type,
    this.echoToConsole = true,
    this.answeredLine,
    this.answeredOrigin,
    this.answeredCommand,
    this.lostLines = const [],
  });

  @override
  List<Object?> get props => [content, type];

  @override
  String toString() => 'ControllerMessage(${type.name}: $content)';
}

/// Types of messages from a CNC controller.
enum ControllerMessageType {
  /// Status messages (e.g. `<Idle|MPos:0,0,0|...>`).
  status,

  /// Configuration responses (e.g. `$0=10`).
  configuration,

  /// Welcome/version messages (e.g. `Grbl 1.1f`).
  welcome,

  /// Acknowledgments (`ok`).
  acknowledgment,

  /// Error messages (e.g. `error:1`).
  error,

  /// Other messages.
  other,
}
