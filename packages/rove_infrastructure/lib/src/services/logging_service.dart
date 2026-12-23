import 'dart:async';
import 'dart:developer' as developer;
import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart' show LogBuffer, LogMessage;

/// Central logger configuration for the Rove CNC controller application.
/// Provides structured logging with appropriate levels for development and production.
///
/// This unified logging system supports both visualizer rendering and CNC communication
/// components with clean, readable output.
class LoggingService {
  static bool _initialized = false;

  // Global log history storage - always collecting logs
  static final List<LogMessage> _logHistory = [];
  static const int _maxLogMessages = 1000; // Prevent memory issues

  // Stream controller for UI log messages
  static final StreamController<LogMessage> _logStreamController =
      StreamController<LogMessage>.broadcast();

  /// Stream of log messages for UI consumption
  static Stream<LogMessage> get logStream => _logStreamController.stream;

  /// Global log history - always available regardless of UI state
  static List<LogMessage> get logHistory => List.unmodifiable(_logHistory);

  /// Clear the global log history
  static void clearLogHistory() {
    _logHistory.clear();
  }

  /// Initialize logging system (call once at app startup)
  static void initialize() {
    if (_initialized) return;

    // Configure logging to output to console with clean format
    Logger.root.level = Level.ALL;
    Logger.root.onRecord.listen((record) {
      final message = record.message;

      // Create the formatted log message (same for both UI and developer.log)
      var formattedMessage = message;

      // Add error information if present
      if (record.error != null) {
        formattedMessage += '\n  Error: ${record.error}';
      }
      if (record.stackTrace != null) {
        formattedMessage += '\n  Stack trace:\n${record.stackTrace}';
      }

      // Create log message for UI with the same formatted content
      final uiLogMessage = LogMessage(
        time: record.time,
        name: record.loggerName,
        level: record.level.name,
        message: formattedMessage, // Use the same formatted message
      );

      // Store in global log history (always collecting)
      _logHistory.add(uiLogMessage);

      // Limit the number of stored messages for memory management
      if (_logHistory.length > _maxLogMessages) {
        _logHistory.removeRange(0, _logHistory.length - _maxLogMessages);
      }

      // Send to UI stream for real-time updates
      _logStreamController.add(uiLogMessage);

      // Forward to developer.log — provides DevTools integration and
      // console output on Darwin (unified channel, no duplication).
      developer.log(
        formattedMessage,
        time: record.time,
        level: record.level.value,
        name: record.loggerName,
      );
    });

    _initialized = true;
  }
}

/// Exposes the collected log through the [LogBuffer] port.
class LoggingServiceLogBuffer implements LogBuffer {
  const LoggingServiceLogBuffer();

  @override
  Stream<LogMessage> get stream => LoggingService.logStream;

  @override
  List<LogMessage> get history => LoggingService.logHistory;

  @override
  // owns: the log history this port fronts, cleared at the operator's request
  void clear() => LoggingService.clearLogHistory();
}
