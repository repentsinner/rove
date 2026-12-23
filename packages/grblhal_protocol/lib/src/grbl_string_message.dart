import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Message received from CNC controller with metadata
@immutable
class GrblStringMessage extends Equatable {
  final String content;
  final GrblStringMessageType type;

  const GrblStringMessage({required this.content, required this.type});

  @override
  List<Object?> get props => [content, type];

  /// Whether this is a real-time status report (`<…>`).
  ///
  /// Status reports feed the status plane (DRO, machine state) and, for plane
  /// separation, are echoed to the operator console only on demand
  /// (§spec:grblhal-message-routing).
  bool get isStatusReport => type == GrblStringMessageType.status;

  /// Whether this acknowledges a queued line-command (`ok` / `error:N`).
  ///
  /// Acks carry no marker, so they are attributed by order: each retires the
  /// head of the in-flight FIFO (§spec:grblhal-message-routing).
  bool get isAcknowledgement =>
      type == GrblStringMessageType.acknowledgment ||
      type == GrblStringMessageType.error;

  /// Whether [message] is the banner the controller prints when it starts:
  /// on power-up and after every reset.
  ///
  /// The one test for it. A banner means the controller discarded what it
  /// held, so every reader shall agree on which line is one. The line
  /// opens with the firmware's name, `Grbl` or `GrblHAL`, in any letter
  /// case: a banner taken for another line would hide a restart, and no
  /// other line the controller writes opens that way.
  static bool isStartupBanner(String message) =>
      message.length >= _bannerPrefix.length &&
      message.substring(0, _bannerPrefix.length).toLowerCase() == _bannerPrefix;

  static const String _bannerPrefix = 'grbl';

  /// Classify a raw grblHAL message string into its message type.
  ///
  /// Single source of truth for message type classification.
  static GrblStringMessageType classify(String message) {
    if (message.startsWith('<') && message.endsWith('>')) {
      return GrblStringMessageType.status;
    }
    if (message.startsWith(r'$') && message.contains('=')) {
      return GrblStringMessageType.configuration;
    }
    if (isStartupBanner(message)) {
      return GrblStringMessageType.welcome;
    }
    if (message == 'ok') {
      return GrblStringMessageType.acknowledgment;
    }
    if (message.startsWith('error:')) {
      return GrblStringMessageType.error;
    }
    return GrblStringMessageType.other;
  }

  @override
  String toString() => 'CncMessage(${type.name}: $content)';
}

/// Types of messages from CNC controller for efficient processing
enum GrblStringMessageType {
  /// Status messages (e.g., `<Idle|MPos:0,0,0|...>`)
  status,

  /// Configuration responses (e.g., "$0=10")
  configuration,

  /// Welcome/version messages (e.g., "Grbl 1.1f ['$' for help]")
  welcome,

  /// Acknowledgments (e.g., "ok")
  acknowledgment,

  /// Error messages (e.g., "error:1")
  error,

  /// Other messages
  other,
}
