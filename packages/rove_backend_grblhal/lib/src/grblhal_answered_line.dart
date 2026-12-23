import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    show
        ControllerMessage,
        ControllerMessageType,
        ControllerQuery,
        FactsStaleUpdate,
        MachineUpdate,
        MessageOrigin,
        QueryAnsweredUpdate,
        RecordedLine;

/// Reads off a line grblHAL answered which of the controller facts the
/// app caches the line may have changed (§spec:derived-state).
///
/// grblHAL's `$` lines are system commands. Of those, a setting write
/// (`$N=value`) and a restore (`$RST=`) change stored facts, and every
/// other one queries or jogs. A jog leaves the parser state as it was.
/// Any other line is G-code, which changes the modal state when accepted,
/// and a stored offset when it holds one of the offset codes.
abstract final class GrblHalAnsweredLine {
  static final RegExp _settingWrite = RegExp(r'^\$(\d+)=');

  static const String _restorePrefix = r'$RST=';
  static const String _restoreSettings = r'$';
  static const String _restoreParameters = '#';
  static const String _restoreAll = '*';

  /// G10 (offsets), G92 and its forms, G28.1 and G30.1 (stored
  /// positions), G43 and its forms, and G49 (tool length offset). The
  /// look-ahead keeps G100 and G28 out.
  static final RegExp _offsetCode = RegExp(
    r'G0*(10|92(\.[123])?|28\.1|30\.1|43(\.[12])?|49)(?![\d.])',
  );

  /// A comment in parentheses, or from a semicolon to the end.
  static final RegExp _comment = RegExp(r'\([^)]*\)|;.*$');

  static final RegExp _whitespace = RegExp(r'\s+');

  /// The offsets query.
  static const String _offsetsQuery = r'$#';

  /// The table queries whose answer is reported, with the table each asks
  /// for.
  static const Map<String, ControllerQuery> _tableQueries = {
    r'$ES': ControllerQuery.settingsMetadata,
    r'$EG': ControllerQuery.settingsGroups,
  };

  /// Returns [line] as lines are compared: without whitespace, in upper
  /// case. A caller normalises the query it looks for once and passes the
  /// result to [replyEnd].
  static String normalised(String line) =>
      line.replaceAll(_whitespace, '').toUpperCase();

  /// Whether [message] ends the reply to any line: it answers one, or
  /// proves one lost. Most messages end none, so a caller checks this
  /// before asking [replyEnd] about each of its queries.
  static bool endsAReply(ControllerMessage message) =>
      message.answeredLine != null || message.lostLines.isNotEmpty;

  /// Returns how [message] ends the reply to [query], or null when it does
  /// not end it. [query] is a [normalised] line.
  ///
  /// grblHAL answers a table query with the table's lines and then the
  /// line's own reply, so that reply delimits the table. A reply proved
  /// lost ends it too: the controller ran the query and its lines arrived.
  static QueryReplyEnd? replyEnd(ControllerMessage message, String query) {
    if (message.lostLines.any((line) => normalised(line.text) == query)) {
      return QueryReplyEnd.answered;
    }
    final line = message.answeredLine;
    if (line == null || normalised(line) != query) return null;

    return message.type == ControllerMessageType.acknowledgment
        ? QueryReplyEnd.answered
        : QueryReplyEnd.refused;
  }

  /// Returns what [message] tells of the facts the app caches: the facts
  /// the line it answers, and any lines it proved lost, may have changed,
  /// and whether it answers an offsets query the fact refresh sent. An
  /// answer to another sender's query does not count: that query may
  /// predate the change the refresh asks about.
  ///
  /// A lost line was executed. Its reply may have been taken for a later
  /// line's, so after a loss the attribution of earlier replies is in
  /// doubt: the offsets and the modal state are named stale too.
  static List<MachineUpdate> updatesFor(ControllerMessage message) {
    if (!endsAReply(message)) return const [];
    final updates = <MachineUpdate>[];
    final accepted = message.type == ControllerMessageType.acknowledgment;
    if (message.answeredLine case final line?) {
      if (staleFacts(line, accepted: accepted) case final stale?
          when !stale.isEmpty) {
        updates.add(stale);
      }
      if (message.answeredOrigin == MessageOrigin.refresh &&
          _isOffsetsQuery(line)) {
        updates.add(const QueryAnsweredUpdate(ControllerQuery.offsets));
      }
    }
    if (message.lostLines.isNotEmpty) {
      final settings = <int>{};
      var allSettings = false;
      for (final line in message.lostLines) {
        final stale = staleFacts(line.text, accepted: true);
        if (stale == null) continue;
        settings.addAll(stale.settings);
        allSettings = allSettings || stale.allSettings;
      }
      updates.add(
        FactsStaleUpdate(
          settings: settings,
          allSettings: allSettings,
          offsets: true,
          parserState: true,
        ),
      );
      // A lost offsets query was answered: its reply is what was lost.
      updates.addAll([
        for (final _ in message.lostLines.where(_isRefreshOffsetsQuery))
          const QueryAnsweredUpdate(ControllerQuery.offsets),
      ]);
    }

    for (final MapEntry(key: query, value: table) in _tableQueries.entries) {
      if (replyEnd(message, query) == QueryReplyEnd.answered) {
        updates.add(QueryAnsweredUpdate(table));
      }
    }

    return updates;
  }

  static bool _isRefreshOffsetsQuery(RecordedLine line) =>
      line.origin == MessageOrigin.refresh && _isOffsetsQuery(line.text);

  static bool _isOffsetsQuery(String line) => normalised(line) == _offsetsQuery;

  /// Returns what [line] may have changed, given whether the controller
  /// [accepted] it, or null when it changed nothing the app caches.
  static FactsStaleUpdate? staleFacts(String line, {required bool accepted}) {
    final words = line
        .replaceAll(_comment, '')
        .replaceAll(_whitespace, '')
        .toUpperCase();
    if (words.isEmpty) return null;

    // A refused write is named too: only the controller's answer says
    // what the setting holds now.
    if (_settingWrite.firstMatch(words) case final write?) {
      return FactsStaleUpdate(settings: {int.parse(write.group(1)!)});
    }
    if (words.startsWith(_restorePrefix)) {
      if (!accepted) return null;
      final target = words.substring(_restorePrefix.length);

      return FactsStaleUpdate(
        allSettings: target == _restoreSettings || target == _restoreAll,
        offsets: target == _restoreParameters || target == _restoreAll,
      );
    }
    if (words.startsWith(r'$') || !accepted) return null;

    return FactsStaleUpdate(
      offsets: _offsetCode.hasMatch(words),
      parserState: true,
    );
  }
}

/// How the reply to a query ended.
enum QueryReplyEnd {
  /// The controller ran the query, so the lines before this are its reply.
  answered,

  /// The controller refused the query, so it wrote no reply.
  refused,
}
