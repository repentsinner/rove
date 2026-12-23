import 'dart:convert';
import 'dart:io';

/// Environment variable that makes a live suite write its session trace.
const String recordSessionTraceVariable = 'RECORD_SESSION_TRACE';

/// Directory the recorded traces live in, relative to the project root.
const String sessionTraceDirectory = 'test/fixtures/traces';

/// Marks the point where the operator's run request was made.
const String runStartMark = 'run-start';

/// Marks the point where the live suite saw the run finish.
const String runEndMark = 'run-end';

/// One entry of a recorded session: a message the controller sent, or a
/// mark the recording suite placed between messages.
sealed class SessionTraceEvent {
  const SessionTraceEvent();

  factory SessionTraceEvent.fromJson(Map<String, Object?> json) {
    final inbound = json['in'];
    if (inbound is String) return InboundMessage(inbound);
    return TraceMark(json['mark']! as String, Map.of(json)..remove('mark'));
  }

  Map<String, Object?> toJson();
}

/// A message exactly as the controller sent it.
class InboundMessage extends SessionTraceEvent {
  const InboundMessage(this.raw);

  final String raw;

  @override
  Map<String, Object?> toJson() => {'in': raw};
}

/// A point in the session the recording suite named, with its facts.
class TraceMark extends SessionTraceEvent {
  const TraceMark(this.name, [this.data = const {}]);

  final String name;
  final Map<String, Object?> data;

  @override
  Map<String, Object?> toJson() => {'mark': name, ...data};
}

/// A session recorded from a live controller (§spec:seam-correctness-testing).
///
/// It holds what the controller sent, in order, and the program that ran.
/// It carries no controller identity: recording starts after the
/// connection handshake.
class SessionTrace {
  const SessionTrace({
    required this.backend,
    required this.program,
    required this.events,
  });

  factory SessionTrace.read(String name) {
    final file = File('$sessionTraceDirectory/$name.json');
    final json = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    return SessionTrace(
      backend: json['backend']! as String,
      program: json['program']! as String,
      events: [
        for (final event in json['events']! as List<Object?>)
          SessionTraceEvent.fromJson(event! as Map<String, Object?>),
      ],
    );
  }

  /// Name of the `ControllerBackend` value the session ran against.
  final String backend;

  /// The program that ran, as text.
  final String program;

  final List<SessionTraceEvent> events;

  void write(String name) {
    const encoder = JsonEncoder.withIndent(' ');
    File('$sessionTraceDirectory/$name.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(
        '${encoder.convert({
          'backend': backend,
          'program': program,
          'events': [for (final event in events) event.toJson()],
        })}\n',
      );
  }
}

/// Collects a live session's messages and marks, and writes them as a
/// [SessionTrace] when [recordSessionTraceVariable] is set.
class SessionTraceRecorder {
  SessionTraceRecorder({required this.backend, required this.program});

  final String backend;
  final String program;
  final List<SessionTraceEvent> _events = [];

  /// Whether this run was asked to write its trace.
  static bool get requested =>
      Platform.environment[recordSessionTraceVariable] == '1';

  void message(String raw) => _events.add(InboundMessage(raw));

  void mark(String name, [Map<String, Object?> data = const {}]) =>
      _events.add(TraceMark(name, data));

  /// Write the trace as [name] when recording was requested.
  void writeIfRequested(String name) {
    if (!requested) return;
    SessionTrace(
      backend: backend,
      program: program,
      events: _events,
    ).write(name);
  }
}
