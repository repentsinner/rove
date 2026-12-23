/// One line of the application log, as the Output panel shows it.
class LogMessage {
  final DateTime time;
  final String level;
  final String name;
  final String message;

  LogMessage({
    required this.time,
    required this.level,
    required this.name,
    required this.message,
  });

  /// Time of day to the millisecond.
  String get formattedTime => time.toString().substring(11, 23);
}

/// The application's recent log lines, for display.
///
/// Whatever collects the log implements this; the panel that shows it
/// depends only on the interface.
abstract interface class LogBuffer {
  /// Log lines as they are recorded.
  Stream<LogMessage> get stream;

  /// The lines retained so far, oldest first.
  List<LogMessage> get history;

  /// Discard the retained lines.
  void clear();
}
