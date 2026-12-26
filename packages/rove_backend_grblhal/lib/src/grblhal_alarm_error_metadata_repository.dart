import 'dart:async';
import 'dart:collection';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:logging/logging.dart';

import 'grblhal_answered_line.dart';
import 'grblhal_code_table_lines.dart';

final _log = Logger('GrblHalAlarmErrorMetadataRepository');

/// grblHAL's alarm and error code tables (§spec:backend-seam).
///
/// Requests the tables with grblHAL's extension queries and parses the
/// `[ALARMCODE:…]` and `[ERRORCODE:…]` lines it answers with. The wire
/// format is grblHAL's, so the implementation lives in its backend; the
/// port it implements carries only the resulting tables.
///
/// grblHAL writes a table's lines and then the reply to the query, so
/// that reply delimits the table: the lines gathered up to it replace
/// the table whole.
///
/// The tables are the controller's on one link, so they are held in one
/// record under the link generation and compared at read. A closed link
/// and the next link read empty tables (§spec:derived-state).
class GrblHalAlarmErrorMetadataRepository
    implements AlarmErrorMetadataRepository {
  final CommunicationRepository _communicationRepository;

  /// The line that asks for the alarm code table.
  static final String _alarmTableQuery = GrblHalAnsweredLine.normalised(
    '\$${ExtensionCode.alarmMetadata.code}',
  );

  /// The line that asks for the error code table.
  static final String _errorTableQuery = GrblHalAnsweredLine.normalised(
    '\$${ExtensionCode.errorMetadata.code}',
  );

  /// What the open link's controller has reported.
  final LinkHeld<_CodeTables> _held;

  /// The tables the open link holds, null when it holds none.
  _CodeTables? get _tables => _held.open;

  // Stream controllers for reactive updates
  final _alarmMetadataController =
      StreamController<Map<int, MachineAlarm>>.broadcast();
  final _errorMetadataController =
      StreamController<Map<int, MachineError>>.broadcast();

  StreamSubscription<dynamic>? _messageStreamSubscription;

  /// [link] owns the generation the tables are held under.
  GrblHalAlarmErrorMetadataRepository(
    this._communicationRepository, {
    required ConnectionStateProvider link,
  }) : _held = LinkHeld(link) {
    _setupMessageStreamSubscription();
  }

  /// Set up subscription to communication message stream
  void _setupMessageStreamSubscription() {
    _messageStreamSubscription = _communicationRepository.messageStream.listen(
      (message) => _processMessage(message),
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              'Alarm/error metadata transport failure: '
              '${error.message}',
              error.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'Alarm/error metadata protocol failure: '
              '${error.message}',
              error.cause,
            );
          case CommandRejection():
            _log.severe(
              'Alarm/error metadata command rejected: '
              '${error.message}',
            );
          default:
            _log.severe('Alarm/error metadata stream error', error);
        }
        _tables?.errorMessage = 'Communication error: $error';
      },
    );
  }

  /// Gathers the table lines [message] carries, and takes the lines
  /// gathered as a table when [message] ends the reply to its query.
  void _processMessage(ControllerMessage message) {
    // A status report carries no table line and answers no line, and it
    // is most of what the controller sends.
    if (message.type == ControllerMessageType.status) return;
    final tables = _held.openOr(_CodeTables.new);
    if (tables == null) return;
    final content = message.content;
    final echoesQuery =
        content.contains(_alarmTableQuery) ||
        content.contains(_errorTableQuery);
    tables.alarms.gather(content, echoesQuery: echoesQuery);
    tables.errors.gather(content, echoesQuery: echoesQuery);

    if (!GrblHalAnsweredLine.endsAReply(message)) return;
    _endReply(message, tables, tables.alarms, _alarmMetadataController);
    _endReply(message, tables, tables.errors, _errorMetadataController);
  }

  /// Takes the lines [table] gathered as the table when [message] ends
  /// the reply to its query, and delivers it. A refused query wrote no
  /// table, so the lines are dropped and its message kept.
  void _endReply<T extends Object>(
    ControllerMessage message,
    _CodeTables tables,
    _CodeTable<T> table,
    StreamController<Map<int, T>> deliver,
  ) {
    final end = GrblHalAnsweredLine.replyEnd(message, table.query);
    if (end == null) return;
    final lines = table.arriving;
    table.arriving = [];
    if (end == QueryReplyEnd.refused) {
      _log.warning(
        'AlarmErrorMetadataRepository: Error response to metadata command: '
        '"${message.content}"',
      );
      tables.errorMessage = message.content;
      return;
    }
    final now = DateTime.now();
    table
      ..entries = {
        for (final entry
            in lines.map((line) => table.parse(line, now: now)).nonNulls)
          table.codeOf(entry): entry,
      }
      ..loaded = true;
    tables.errorMessage = null;

    deliver.add(UnmodifiableMapView(table.entries));
  }

  @override
  Future<Result<void, String>> requestAlarmMetadata() =>
      _request(ExtensionCode.alarmMetadata, 'alarm metadata');

  @override
  Future<Result<void, String>> requestErrorMetadata() =>
      _request(ExtensionCode.errorMetadata, 'error metadata');

  Future<Result<void, String>> _request(ExtensionCode code, String what) async {
    try {
      await _communicationRepository.sendCommand(
        ExtensionSettingsRequestCommand(code),
      );

      return const Result.success(null);
    } on Exception catch (e) {
      _log.severe('AlarmErrorMetadataRepository: Failed to request $what', e);
      _tables?.errorMessage = 'Failed to request $what: $e';

      return Result.failure(e.toString());
    }
  }

  @override
  Map<int, MachineAlarm> get alarmMetadata => UnmodifiableMapView(
    _tables?.alarms.entries ?? const <int, MachineAlarm>{},
  );

  @override
  Map<int, MachineError> get errorMetadata => UnmodifiableMapView(
    _tables?.errors.entries ?? const <int, MachineError>{},
  );

  @override
  Stream<Map<int, MachineAlarm>> get alarmMetadataStream =>
      _alarmMetadataController.stream;

  @override
  Stream<Map<int, MachineError>> get errorMetadataStream =>
      _errorMetadataController.stream;

  @override
  bool get isAlarmMetadataLoaded => _tables?.alarms.loaded ?? false;

  @override
  bool get isErrorMetadataLoaded => _tables?.errors.loaded ?? false;

  @override
  String? get errorMessage => _tables?.errorMessage;

  /// Clean up resources
  Future<void> dispose() async {
    await _messageStreamSubscription?.cancel();

    // Close stream controllers
    await _alarmMetadataController.close();
    await _errorMetadataController.close();
  }
}

/// The code tables one link's controller has reported.
class _CodeTables {
  final _CodeTable<MachineAlarm> alarms = _CodeTable<MachineAlarm>(
    query: GrblHalAlarmErrorMetadataRepository._alarmTableQuery,
    linePrefix: '[ALARMCODE:',
    embeddedLine: RegExp(r'\[ALARMCODE:\d+\|\|.+?\]'),
    parse: parseGrblAlarmCodeLine,
    codeOf: (alarm) => alarm.code,
  );
  final _CodeTable<MachineError> errors = _CodeTable<MachineError>(
    query: GrblHalAlarmErrorMetadataRepository._errorTableQuery,
    linePrefix: '[ERRORCODE:',
    embeddedLine: RegExp(r'\[ERRORCODE:\d+\|\|.+?\]'),
    parse: parseGrblErrorCodeLine,
    codeOf: (error) => error.code,
  );
  String? errorMessage;
}

/// One code table of one link, with how its lines are recognised and read.
class _CodeTable<T extends Object> {
  _CodeTable({
    required this.query,
    required this.linePrefix,
    required this.embeddedLine,
    required this.parse,
    required this.codeOf,
  });

  static const String _lineSuffix = ']';

  /// The line that asks for the table, as an answered line is compared.
  final String query;

  /// The opening of a line of the table.
  final String linePrefix;

  /// A table line embedded in other text. Some firmware versions echo the
  /// query beside "unknown command" text and still include the bracketed
  /// line.
  final RegExp embeddedLine;

  final T? Function(String line, {required DateTime now}) parse;
  final int Function(T entry) codeOf;

  Map<int, T> entries = const {};
  bool loaded = false;

  /// The lines of the reply still arriving.
  List<String> arriving = [];

  /// Keeps the lines of this table that [content] carries. An embedded
  /// line counts only in a response that [echoesQuery].
  void gather(String content, {required bool echoesQuery}) {
    if (content.startsWith(linePrefix) && content.endsWith(_lineSuffix)) {
      arriving.add(content);
    } else if (echoesQuery) {
      arriving.addAll(
        embeddedLine.allMatches(content).map((match) => match.group(0)!),
      );
    }
  }
}
