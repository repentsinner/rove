import 'dart:async';
import 'dart:io';

import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:logging/logging.dart';

export '../journeys/journey_capabilities.dart' show needsHomingSwitches;

final _log = Logger('ControllerTestFixture');

/// Shared test fixture for hardware tests against a live grblHAL controller.
///
/// Uses `dart:io` WebSocket directly (the `web_socket_channel` package does
/// not deliver messages reliably in `flutter test`).
///
/// Executes the deterministic reset sequence (§spec:hardware-testing):
/// 1. Send soft reset (0x18)
/// 2. Wait for grblHAL welcome banner
/// 3. Send unlock ($X)
/// 4. Send home cycle ($H)
/// 5. Confirm machine state is Idle
///
/// Usage in tests:
/// ```dart
/// late ControllerTestFixture fixture;
/// setUp(() async {
///   fixture = ControllerTestFixture(controllerUrl);
///   await fixture.setUp();
/// });
/// tearDown(() async => fixture.tearDown());
/// ```
class ControllerTestFixture {
  ControllerTestFixture(
    this.controllerUrl, {
    this.responseTimeout = const Duration(seconds: 10),
  });

  final String controllerUrl;
  final Duration responseTimeout;

  WebSocket? _ws;
  late GrblMessageParser _parser;
  StreamSubscription<dynamic>? _wsSubscription;
  final List<GrblMessageResult> _parsedMessages = [];

  /// Every line received, as the controller wrote it.
  final List<String> _rawLines = [];
  final StreamController<GrblMessageResult> _messageController =
      StreamController<GrblMessageResult>.broadcast();

  /// Stream of parsed grblHAL messages during the test.
  Stream<GrblMessageResult> get messages => _messageController.stream;

  /// All messages received since setUp (or last clearMessages).
  List<GrblMessageResult> get receivedMessages =>
      List.unmodifiable(_parsedMessages);

  /// Connect to the controller and execute the reset sequence.
  ///
  /// After this completes, the machine is in Idle state with homing done.
  /// Throws [TimeoutException] if any step does not respond in time.
  Future<void> setUp() async {
    await connect();

    // Execute reset sequence
    await _resetSequence();
  }

  /// Whether [error], thrown by [connect], means no controller answered:
  /// no route, a refused or failed WebSocket upgrade, or no answer in time.
  /// A failure after the connection opened is not one, so a controller that
  /// stops answering fails the suite rather than skipping it.
  static bool isUnreachable(Object error) =>
      error is SocketException ||
      error is WebSocketException ||
      error is TimeoutException;

  /// Execute the reset sequence on a connection [connect] opened.
  Future<void> reset() => _resetSequence();

  /// Connect to the controller without the reset sequence, so what it
  /// reports is what it was left with.
  Future<void> connect() async {
    _parser = GrblMessageParser(GrblRealtimeReportParser());

    _log.info('Connecting to $controllerUrl');
    final ws = await WebSocket.connect(controllerUrl).timeout(responseTimeout);
    _ws = ws;

    _wsSubscription = ws.listen(
      wholeLines((line) {
        _log.fine('RAW << [$line] (len=${line.length})');
        _rawLines.add(line);
        final result = _parser.parseMessage(content: line);
        if (result.isSuccess) {
          _log.fine('PARSED: ${result.value.type}');
          _parsedMessages.add(result.value);
          _messageController.add(result.value);
        } else {
          _log.fine('PARSE SKIP: $line');
        }
      }),
      onError: (Object e) => _log.severe('WebSocket error: $e'),
      onDone: () => _log.info('WebSocket closed'),
    );
  }

  /// Disconnect and clean up.
  Future<void> tearDown() async {
    await _wsSubscription?.cancel();
    await _messageController.close();
    await _ws?.close();
    _parsedMessages.clear();
  }

  /// Close the WebSocket connection without full tearDown cleanup.
  ///
  /// Use to free the controller port for another client (e.g.
  /// ConnectionBloc) while preserving the current machine state.
  /// The fixture is not reusable after this call.
  Future<void> disconnect() async {
    await _wsSubscription?.cancel();
    await _messageController.close();
    await _ws?.close();
  }

  /// Clear accumulated messages (useful between test phases).
  void clearMessages() => _parsedMessages.clear();

  /// Send a text command to the controller, ended as the app ends it.
  void send(String command) => _ws!.add('$command$_commandTerminator');

  /// Send a real-time character to the controller.
  void sendRealtime(int byte) => _ws!.add(String.fromCharCode(byte));

  /// Send a raw string command and return the next parsed message
  /// matching [predicate], or timeout.
  Future<GrblMessageResult> sendAndWait(
    String command,
    bool Function(GrblMessageResult) predicate, {
    Duration? timeout,
  }) async {
    final completer = Completer<GrblMessageResult>();
    final sub = messages.listen((msg) {
      if (!completer.isCompleted && predicate(msg)) {
        completer.complete(msg);
      }
    });

    send(command);

    try {
      return await completer.future.timeout(timeout ?? responseTimeout);
    } finally {
      await sub.cancel();
    }
  }

  /// Send a real-time command byte and wait for a matching response.
  Future<GrblMessageResult> sendRealtimeAndWait(
    int byte,
    bool Function(GrblMessageResult) predicate, {
    Duration? timeout,
  }) async {
    final completer = Completer<GrblMessageResult>();
    final sub = messages.listen((msg) {
      if (!completer.isCompleted && predicate(msg)) {
        completer.complete(msg);
      }
    });

    sendRealtime(byte);

    try {
      return await completer.future.timeout(timeout ?? responseTimeout);
    } finally {
      await sub.cancel();
    }
  }

  /// Wait for a message matching [predicate] without sending anything.
  Future<GrblMessageResult> waitFor(
    bool Function(GrblMessageResult) predicate, {
    Duration? timeout,
  }) async {
    // Check already-received messages first
    for (final msg in _parsedMessages) {
      if (predicate(msg)) return msg;
    }

    final completer = Completer<GrblMessageResult>();
    final sub = messages.listen((msg) {
      if (!completer.isCompleted && predicate(msg)) {
        completer.complete(msg);
      }
    });

    try {
      return await completer.future.timeout(timeout ?? responseTimeout);
    } finally {
      await sub.cancel();
    }
  }

  /// Sends [line] and returns every line received up to and including its
  /// `ok` or `error:` reply, as the controller wrote them.
  Future<List<String>> command(String line) async {
    final start = _rawLines.length;
    send(line);
    final deadline = DateTime.now().add(responseTimeout);
    while (true) {
      for (var i = start; i < _rawLines.length; i++) {
        final reply = _rawLines[i];
        if (reply == _okReply || reply.startsWith(_errorReplyPrefix)) {
          return _rawLines.sublist(start, i + 1);
        }
      }
      if (DateTime.now().isAfter(deadline)) {
        throw TimeoutException('No reply to $line', responseTimeout);
      }
      await Future<void>.delayed(_replyPollInterval);
    }
  }

  /// Asks for full status reports until one carries every field in
  /// [fields], and returns it as the controller wrote it.
  Future<String> statusWith(List<String> fields) async {
    final deadline = DateTime.now().add(responseTimeout);
    while (true) {
      final start = _rawLines.length;
      sendRealtime(_completeStatusReport);
      await Future<void>.delayed(_replyPollInterval);
      for (final line in _rawLines.skip(start)) {
        if (line.startsWith('<') &&
            fields.every((field) => line.contains('|$field:'))) {
          return line;
        }
      }
      if (DateTime.now().isAfter(deadline)) {
        throw TimeoutException('No status report with $fields');
      }
    }
  }

  /// Request a status report (0x87) and return the parsed status.
  Future<MachineStatus> requestStatus() async {
    final result = await sendRealtimeAndWait(
      0x87,
      (msg) => msg.type == GrblMessageResultType.statusUpdate,
    );
    return (result as StatusUpdateResult).status;
  }

  /// Poll until the controller reports Idle.
  ///
  /// Waits out a motion whose duration depends on the machine's rate and
  /// acceleration limits, which a fixed delay cannot know. Call it after
  /// the motion command is acknowledged, so the first report cannot read
  /// the Idle that precedes the motion.
  Future<void> waitUntilIdle({
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (await requestStatus() != MachineStatus.idle) {
      if (DateTime.now().isAfter(deadline)) {
        throw TimeoutException('Controller did not reach Idle', timeout);
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  /// Execute the deterministic reset sequence.
  Future<void> _resetSequence() async {
    // Step 1: Send soft reset (0x18)
    _log.info('Reset sequence: sending soft reset (0x18)');
    sendRealtime(0x18);

    // Step 2: Wait for grblHAL welcome banner
    _log.info('Reset sequence: waiting for welcome banner');
    await waitFor(
      (msg) => msg.type == GrblMessageResultType.grblHalDetected,
      timeout: responseTimeout,
    );
    _log.info('Reset sequence: grblHAL detected');

    // The banner comes before the controller reads lines again. A status
    // report after it shows the controller answering.
    await requestStatus();

    // Step 3: Send unlock ($X)
    // Controller may respond with ok or error:46 (homing required).
    // Either response confirms the unlock was processed.
    _log.info('Reset sequence: sending unlock (\$X)');
    await sendAndWait(
      '\$X',
      (msg) =>
          msg.type == GrblMessageResultType.acknowledgment ||
          msg.type == GrblMessageResultType.errorAdded,
    );
    _log.info('Reset sequence: unlocked');

    // Step 4: Send home cycle ($H)
    // grblHAL returns `ok` when homing completes successfully.
    _log.info('Reset sequence: sending home (\$H)');
    await sendAndWait(
      '\$H',
      (msg) => msg.type == GrblMessageResultType.acknowledgment,
      timeout: const Duration(seconds: 30),
    );
    _log.info('Reset sequence: homing complete');

    // Step 5: Confirm machine is Idle via status report
    _log.info('Reset sequence: confirming Idle state');
    final status = await requestStatus();
    if (status != .idle) {
      throw StateError('Expected Idle after homing, got $status');
    }
    _log.info('Reset sequence: machine is Idle');

    clearMessages();
  }
}

/// Returns a WebSocket data handler that passes [onLine] each line the
/// controller wrote, whole, trimmed, and never empty.
///
/// A frame carries whatever the controller's stream held when it was sent:
/// several lines, or part of one. The text after the last newline waits for
/// the frame that finishes it, as the app's protocol service holds it, so a
/// report split across frames still reads whole. Every reader of a raw
/// socket listens through this.
void Function(dynamic frame) wholeLines(void Function(String line) onLine) {
  var pending = '';
  return (frame) {
    final lines = (pending + frame.toString()).split('\n');
    pending = lines.removeLast();
    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty) onLine(trimmed);
    }
  };
}

/// Tags a live test the grblHAL sim (sim/grblhal) cannot pass for a defect
/// of its own. A comment above each tagged test gives the reason. Remove the
/// tag in the change that makes its test pass on the sim.
const String grblHalSimGap = 'grblhal-sim-gap';

/// The line terminator the app sends: one line feed, so each line draws
/// one reply.
const String _commandTerminator = '\n';

/// The replies that answer a line.
const String _okReply = 'ok';
const String _errorReplyPrefix = 'error';

/// The realtime request for a status report with every field.
const int _completeStatusReport = 0x87;

/// How often [ControllerTestFixture.command] looks for its reply.
const Duration _replyPollInterval = Duration(milliseconds: 100);

/// The port a grblHAL sim serves on (`tools/grblhal-sim.sh [port]`), or 0
/// when the run targets a machine. `--dart-define=GRBLHAL_SIM_PORT=5711`
/// selects the sim, as `LINUXCNC_SIM_PORT` selects the LinuxCNC sim.
const int grblHalSimPort = int.fromEnvironment('GRBLHAL_SIM_PORT');

/// Whether the grblHAL target is the sim, which lacks what
/// `JourneyTargetKind.grblHalSim` leaves undeclared.
const bool grblHalIsSim = grblHalSimPort != 0;

/// The key `.env.test` and `--dart-define` give a grblHAL machine's
/// address under (§spec:hardware-testing).
const String _grblHalUrlKey = 'GRBLHAL_URL';

/// The grblHAL controller the live suites run against: the sim on
/// [grblHalSimPort], or the machine at `GRBLHAL_URL`.
///
/// The machine's address comes from `--dart-define`, or from `.env.test`
/// at the project root when no define gives it. Empty when neither does.
/// Only the scheme is normalized (ws://), and the port is left alone.
/// RFC 6455: ws:// defaults to port 80 when unspecified, which
/// matches grblHAL boards without an HTTP server.
final String controllerUrl = _readControllerUrl();

String _readControllerUrl() {
  if (grblHalIsSim) return 'ws://127.0.0.1:$grblHalSimPort';

  // Prefer --dart-define (the build passes .env.test this way).
  const fromEnv = String.fromEnvironment(_grblHalUrlKey);
  if (fromEnv.isNotEmpty) return _normalizeScheme(fromEnv);

  // Read .env.test from project root
  try {
    final file = File('${Directory.current.path}/.env.test');
    if (!file.existsSync()) return '';
    for (final line in file.readAsLinesSync()) {
      final trimmed = line.trim();
      if (trimmed.startsWith('#') || trimmed.isEmpty) continue;
      final eq = trimmed.indexOf('=');
      if (eq < 0) continue;
      final key = trimmed.substring(0, eq).trim();
      final value = trimmed.substring(eq + 1).trim();
      if (key == _grblHalUrlKey) return _normalizeScheme(value);
    }
  } on FileSystemException {
    // Silently fall through — no .env.test available.
  }

  return '';
}

/// Normalize a controller address: default scheme to ws://.
/// Does not override port — RFC 6455 defaults ws:// to 80.
String _normalizeScheme(String input) {
  var url = input.trim();
  if (!url.contains('://')) url = 'ws://$url';
  return url;
}
