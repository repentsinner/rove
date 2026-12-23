import 'package:cnc_machine_domain/cnc_machine_domain.dart' as domain;
import 'package:grblhal_protocol/grblhal_protocol.dart' as grblhal;

/// Translates grblHAL [GrblStringMessage] to domain [ControllerMessage].
abstract final class MessageTranslator {
  /// Translate a grbl wire message to its domain form.
  ///
  /// [echoToConsole] carries the seam's origin-attribution decision
  /// (§spec:grblhal-message-routing); it defaults to `true` for callers that
  /// do not route by origin. [answeredLine] is the line a reply answers,
  /// and [answeredCommand] the command that line was sent for.
  static domain.ControllerMessage toDomain(
    grblhal.GrblStringMessage msg, {
    bool echoToConsole = true,
    String? answeredLine,
    domain.MessageOrigin? answeredOrigin,
    domain.MachineCommand? answeredCommand,
    List<domain.RecordedLine> lostLines = const [],
  }) {
    return domain.ControllerMessage(
      content: msg.content,
      type: _translateType(msg.type),
      echoToConsole: echoToConsole,
      answeredLine: answeredLine,
      answeredOrigin: answeredOrigin,
      answeredCommand: answeredCommand,
      lostLines: lostLines,
    );
  }

  /// Classify a raw grbl line and translate it, echoing to the console.
  ///
  /// For consumers that read the wire without origin routing (the
  /// streaming flow-control consumer).
  static domain.ControllerMessage fromRaw(String rawMessage) => toDomain(
    grblhal.GrblStringMessage(
      content: rawMessage,
      type: grblhal.GrblStringMessage.classify(rawMessage),
    ),
  );

  static domain.ControllerMessageType _translateType(
    grblhal.GrblStringMessageType type,
  ) => switch (type) {
    grblhal.GrblStringMessageType.status => domain.ControllerMessageType.status,
    grblhal.GrblStringMessageType.configuration =>
      domain.ControllerMessageType.configuration,
    grblhal.GrblStringMessageType.welcome =>
      domain.ControllerMessageType.welcome,
    grblhal.GrblStringMessageType.acknowledgment =>
      domain.ControllerMessageType.acknowledgment,
    grblhal.GrblStringMessageType.error => domain.ControllerMessageType.error,
    grblhal.GrblStringMessageType.other => domain.ControllerMessageType.other,
  };
}
