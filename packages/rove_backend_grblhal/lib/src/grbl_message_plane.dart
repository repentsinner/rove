// `MachineStatus` lives in both packages; the realtime parser returns the
// grblHAL one, so hide the domain alias here.
import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart' hide MachineStatus;
import 'package:gcode_core/gcode_core.dart' show StreamedLineCharacters;
import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:logging/logging.dart';

import 'grbl_origin_router.dart';
import 'grbl_protocol_service.dart';
import 'grblhal_message_translator.dart';

final _log = Logger('GrblMessagePlane');

/// grblHAL's message plane: reconstructs operator and system planes over
/// its single channel with the [GrblOriginRouter]
/// (§spec:grblhal-message-routing).
final class GrblMessagePlane implements MessagePlane {
  final GrblOriginRouter _originRouter;

  /// Reads the state and the buffer field off each status report for the
  /// record. The backend parser reads the same report downstream of the
  /// seam, after the record has acted on it.
  final GrblRealtimeReportParser _statusParser = GrblRealtimeReportParser();

  /// The start-up banners this plane has classified.
  int _controllerStartCount = 0;

  GrblMessagePlane(this._originRouter);

  /// The line whose answer is a parser-state report: the record's marker,
  /// and any query for the parser state.
  static const String _parserStateQuery = r'$G';

  /// The opening of a grblHAL jog line.
  static const String _jogPrefix = r'$J=';

  /// Whether [text] commands a jog, whoever typed or built it.
  static bool isJogLine(String text) =>
      text.trimLeft().toUpperCase().startsWith(_jogPrefix);

  /// Whether [text] carries a character grblHAL would act on as a
  /// real-time command instead of reading it as part of the line
  /// ([StreamedLineCharacters]). The line is sent whole or not at all, so
  /// it is refused. A lone real-time character typed in the console is
  /// sent as the command it is, not as a line.
  ///
  /// `GrblLinkTraits` answers [CommunicationRepository.canCarryText] with
  /// it, so a setting value is refused before it is sent rather than at
  /// the wire.
  static bool carriesRealtimeCharacter(String text) =>
      StreamedLineCharacters.anyRefused(text);

  /// The real-time byte that asks for a parser-state report.
  static const int _realtimeParserStateRequest = 0x83;

  /// grblHAL real-time status-request bytes: `0x80` (preferred status) and
  /// `0x87` (complete report). Both trigger a `<…>` status report and take no
  /// queue slot.
  static bool _isStatusQueryBytes(List<int> bytes) =>
      bytes.length == 1 && (bytes.first == 0x80 || bytes.first == 0x87);

  /// Gives the record [sendLine], with which it sends its marker when a
  /// reply seems lost, and the empty line that clears a held error or
  /// frees a retired marker's room.
  @override
  void attachLink(void Function(String line) sendLine) =>
      _originRouter.attachMarker(
        bytes: GrblProtocolService.wireByteCount(_parserStateQuery),
        send: () => sendLine(_parserStateQuery),
        emptyLineBytes: GrblProtocolService.wireByteCount(_emptyLine),
        sendEmptyLine: () => sendLine(_emptyLine),
      );

  /// A line grblHAL answers with `ok` alone (`protocol.c`: "Empty line.
  /// For syncing purposes."). Its only effect is to clear a pending error,
  /// as the marker does. It reaches the wire as one line feed, which
  /// grblHAL's line loop reads as one line.
  static const String _emptyLine = '';

  /// Classify an inbound line and attribute it. A welcome banner signals
  /// grblHAL cleared its line buffer (soft-reset), so stale attribution is
  /// discarded first.
  @override
  ControllerMessage inbound(String rawMessage) {
    final message = GrblStringMessage(
      content: rawMessage,
      type: GrblStringMessage.classify(rawMessage),
    );
    if (message.type == GrblStringMessageType.welcome) {
      _controllerStartCount++;
      _originRouter.recordControllerStart();
    }
    if (message.isStatusReport) {
      final report = _statusParser.parseRealtimeReport(rawMessage);
      if (report != null) {
        if (report.mpgMode case final mpgMode?) {
          _originRouter.recordPendantMode(mpgMode);
        }
        _originRouter.recordStatus(
          idle: report.status == MachineStatus.idle,
          jogging: report.status == MachineStatus.jogging,
          rxBytesAvailable: report.bufferStatus?.rxBytesAvailable,
          plannerBlocksAvailable: report.bufferStatus?.plannerBlocksAvailable,
        );
      }
    }
    final echo = _originRouter.shouldEcho(message);
    return MessageTranslator.toDomain(
      message,
      echoToConsole: echo,
      answeredLine: _originRouter.answeredLine,
      answeredOrigin: _originRouter.answeredOrigin,
      answeredCommand: _originRouter.answeredCommand,
      lostLines: _originRouter.lostLines,
    );
  }

  /// Sends [wire] by calling [send], and records it for attribution of
  /// its reply. Completes with whether it was sent.
  ///
  /// A line is sent once every unanswered line plus that line fits in the
  /// controller's receive capacity, which may be after this returns
  /// ([GrblOriginRouter.admitLine]). A line of a run is sent now or
  /// refused, as [TextWireCommand.admission] makes any line: its sender
  /// asked the record for room first. A real-time command is sent at once
  /// and counted nowhere: the controller acts on it without buffering it.
  ///
  /// The record is updated in the call that sends, so a sender that reads
  /// it right after sees its own line.
  @override
  Future<bool> outbound(
    BackendWireCommand wire,
    MessageOrigin origin, {
    required void Function() send,
    MachineCommand? command,
  }) {
    switch (wire) {
      case BinaryWireCommand(:final bytes):
        send();
        // Real-time bytes bypass the queue (unacknowledged). An operator
        // status request arms the one-shot echo for the next report, once
        // it is on the wire.
        if (origin == MessageOrigin.operator && _isStatusQueryBytes(bytes)) {
          _originRouter.recordOperatorStatusQuery();
        }
        if (bytes.contains(_realtimeParserStateRequest)) {
          _originRouter.recordRealtimeParserStateRequest();
        }

        return Future.value(true);
      case TextWireCommand(:final text, :final admission):
        // Every text line of every origin crosses here, so none can carry
        // a character grblHAL acts on in-band onto the wire: ° arrives as
        // 0xC2 0xB0, and each byte from 0x80 up is a real-time code.
        if (carriesRealtimeCharacter(text)) {
          _log.warning(
            'Line refused: in-band command character (origin=$origin)',
          );
          return Future.value(false);
        }
        return _originRouter.admitLine(
          origin,
          bytes: GrblProtocolService.wireByteCount(text),
          send: send,
          admission: origin == MessageOrigin.program
              ? LineAdmission.nowOrNever
              : admission,
          reportsParserState: text.trim().toUpperCase() == _parserStateQuery,
          text: text,
          isJog: isJogLine(text),
          command: command,
        );
    }
  }

  /// grblHAL takes no length in machine units on the wire, so its link
  /// holds no units.
  @override
  double? get millimetresPerMachineUnit => null;

  @override
  bool? get machineUnitsReported => null;

  /// Start-up banners the controller has printed on this plane's link.
  /// The plane counts them itself, because this is where messages are
  /// first classified, in the order the controller wrote them.
  @override
  int get controllerStartCount => _controllerStartCount;

  @override
  void reset() => _originRouter.reset();
}
