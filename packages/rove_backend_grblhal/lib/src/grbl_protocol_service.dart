import 'dart:async';
import 'dart:convert';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:logging/logging.dart';

import 'grbl_line_framer.dart';

final _log = Logger('GrblProtocolService');

/// grbl protocol-specific service - handles only protocol layer concerns
///
/// This service is responsible for:
/// - Message type determination and classification
/// - Line framing across WebSocket frames
/// - grbl command formatting and validation
/// - Protocol-specific polling configuration
/// - Message parsing and interpretation
///
/// Implements [ProtocolService] domain interface directly. Error mapping
/// translates infrastructure exceptions into [ProtocolException].
///
/// This service subscribes to the transport's message stream for reactive message processing.
///
/// Note that this service does _not_ provide message parsing, that is handled
/// by the GrblMessageParser
///
class GrblProtocolService implements ProtocolService {
  final TransportService? _transportService;
  StreamSubscription<String>? _transportSubscription;

  /// Reassembles lines across WebSocket frames, so the parser always sees
  /// complete lines.
  final GrblLineFramer _framer = GrblLineFramer();

  /// Line terminator for the grblHAL serial protocol: one line feed
  /// (§spec:grblhal-message-routing).
  ///
  /// grblHAL ends a line at either CR or LF. It skips the second character
  /// of a CR/LF pair, except after a G-code line it rejects, where it parses
  /// that character as an empty line and answers `ok` a second time. Its
  /// critical-alarm and sleep loops skip no pair at all. With one
  /// terminator every line draws exactly one reply, which the record of
  /// outbound lines counts on. The WebSocket transport carries the byte
  /// verbatim, and nothing above the protocol layer needs to know of it.
  static const String commandTerminator = '\n';

  /// Returns the bytes [command] takes in the controller's receive buffer:
  /// its UTF-8 encoding and the terminator [formatCommand] frames it with.
  ///
  /// The message plane sends only ASCII lines, whose byte count equals
  /// their character count. The count stays UTF-8 so that a line counted
  /// before the plane refuses it is never under-counted.
  static int wireByteCount(String command) =>
      utf8.encode(command).length + commandTerminator.length;

  /// Status polling interval: 125 Hz.
  static const int defaultPollingIntervalMsValue = 8;

  // Stream controller for processed messages
  final StreamController<GrblStringMessage> _messageStreamController =
      StreamController<GrblStringMessage>.broadcast();

  // Constructor with optional transport service for direct subscription
  // ignore: unnecessary-nullable
  GrblProtocolService([this._transportService]) {
    if (_transportService != null) {
      _startListening();
    }
  }

  /// Stream of processed grbl messages (typed)
  Stream<GrblStringMessage> get grblMessageStream =>
      _messageStreamController.stream;

  /// Domain-facing stream of protocol messages (string content only)
  @override
  Stream<String> get messageStream =>
      _messageStreamController.stream.map((msg) => msg.content);

  @override
  int get defaultPollingIntervalMs => defaultPollingIntervalMsValue;

  /// Process raw message from transport layer
  ///
  /// Returns null — processed messages are emitted on [messageStream].
  /// Every complete line is emitted as it arrives, a reply's lines
  /// included, so a restart banner or an alarm reaches the router while
  /// an earlier line is unanswered (§spec:grblhal-message-routing).
  @override
  String? processRawMessage(String rawMessage) {
    for (final line in _framer.take(rawMessage)) {
      _messageStreamController.add(
        GrblStringMessage(content: line, type: determineMessageType(line)),
      );
    }

    return null;
  }

  /// Determine the type of grblHAL message for efficient processing.
  ///
  /// Delegates to [GrblStringMessage.classify] — the single source of truth
  /// for message type classification.
  GrblStringMessageType determineMessageType(String message) {
    return GrblStringMessage.classify(message);
  }

  /// Format grblHAL command for transmission
  @override
  String formatCommand(String command) => '$command$commandTerminator';

  /// Format raw bytes command for transmission
  @override
  // For grblHAL, raw bytes are sent as-is without line endings.
  List<int> formatRawBytesCommand(List<int> bytes) => bytes;

  /// Start listening to transport service messages
  void _startListening() {
    if (_transportService == null) return;

    _transportSubscription = _transportService.messageStream.listen(
      (rawMessage) {
        processRawMessage(rawMessage);
      },
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              'Protocol transport stream failure: '
              '${error.message}',
              error.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'Protocol stream failure: '
              '${error.message}',
              error.cause,
            );
          case CommandRejection():
            _log.severe('Protocol stream command rejected: ${error.message}');
          default:
            _log.severe('Protocol transport stream error', error);
        }
      },
    );
  }

  /// Stop listening to transport service messages
  void _stopListening() {
    _transportSubscription?.cancel();
    _transportSubscription = null;
  }

  /// Start protocol processing (used when transport connects)
  @override
  void start() {
    try {
      if (_transportService != null && _transportSubscription == null) {
        _startListening();
      }
    } on Exception catch (error, stackTrace) {
      Error.throwWithStackTrace(
        ProtocolException('Failed to start protocol service', error),
        stackTrace,
      );
    }
  }

  /// Stop protocol processing (used when transport disconnects)
  @override
  void stop() {
    try {
      _stopListening();
      reset();
    } on Exception catch (error, stackTrace) {
      Error.throwWithStackTrace(
        ProtocolException('Failed to stop protocol service', error),
        stackTrace,
      );
    }
  }

  /// Reset protocol state (useful for reconnection)
  @override
  void reset() => _framer.reset();

  /// Dispose of protocol service resources
  @override
  void dispose() {
    // Stop listening to transport
    _stopListening();

    // Reset protocol state
    reset();

    // Close stream controller — fire and forget
    _messageStreamController.close();
  }
}
