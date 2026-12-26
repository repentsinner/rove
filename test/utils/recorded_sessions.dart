import 'dart:io';

import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

import 'scripted_app.dart';
import 'scripted_controllers.dart';
import 'session_trace.dart';
import 'test_mocks.dart' show stillClock;

/// A recorded session, and how to open a connection to the controller it
/// was recorded from.
class RecordedSession {
  const RecordedSession({
    required this.name,
    required this.peer,
    required this.program,
    required this.opened,
    required this.isPoll,
    required this.pacing,
  });

  /// The trace's name under the trace directory.
  final String name;

  /// The controller the opening runs against, answering as the recorded
  /// controller did before the recording began.
  final ScriptedPeer Function(SessionTrace trace) peer;

  /// Where the program lives, relative to the program directory.
  final String program;

  /// Whether the connection's opening is done: the handshake, the
  /// initialization, the connect-time queries answered, and the first idle
  /// report seen.
  final bool Function(ScriptedApp app) opened;

  /// Whether [frame] is a status poll, whose count depends on the time an
  /// opening takes.
  final bool Function(String frame) isPoll;

  /// Who paces the recorded run.
  final ProgramPacing pacing;

  /// The number of messages the recording holds.
  int get messageCount =>
      SessionTrace.read(name).events.whereType<InboundMessage>().length;
}

/// The status reports a recording carries, as the controller sent them.
Iterable<String> _reports(SessionTrace trace, bool Function(String) isReport) =>
    trace.events.whereType<InboundMessage>().map((m) => m.raw).where(isReport);

/// The recorded sessions, one per backend.
final List<RecordedSession> recordedSessions = [
  RecordedSession(
    name: 'grblhal_square',
    peer: (trace) =>
        GrblHalPeer(_reports(trace, (raw) => raw.startsWith('<')).first),
    program: 'square.nc',
    opened: (app) {
      final lifecycle = app.lifecycle.state;
      return lifecycle.lifecycle.isOperational &&
          !lifecycle.initializationOwed &&
          app.getIt<MachineConfigurationCubit>().currentConfiguration != null &&
          app.getIt<FixtureTableCubit>().state.slots.isNotEmpty &&
          app.getIt<ControllerFactCache>().modalState != null;
    },
    isPoll: (frame) => frame.startsWith('0x'),
    pacing: ProgramPacing.sender,
  ),
  RecordedSession(
    name: 'linuxcnc_square',
    peer: (trace) => LinuxCncPeer(
      _reports(trace, (raw) => raw.contains('"type": "status"')).first,
    ),
    program: 'rove/trace_square.ngc',
    // The bridge reports the recorded program open, and the app derives
    // its selection from that report (§spec:linuxcnc-program-execution).
    opened: (app) =>
        app.lifecycle.state.lifecycle.isOperational &&
        app.files.state.selectedFile != null,
    isPoll: (frame) => frame.contains('"type":"status"'),
    pacing: ProgramPacing.controller,
  ),
];

/// The lines an opening wrote, polls left out, with each command's
/// serial number dropped: a bridge command counts up across connections.
///
/// The opening ends where a check-mode validation of the selected program
/// begins. The selection starts it once the link is idle, so a reconnect
/// with a program selected writes it and a first connection does not.
List<String> _openingLines(RecordedSession session, Iterable<String> written) =>
    [
      for (final frame in written.takeWhile((f) => f != _checkModeToggle))
        if (!session.isPoll(frame))
          frame.replaceAll(RegExp(r'"serial":\s*\d+'), '"serial"'),
    ];

/// The frame grblHAL's check-mode toggle is written as.
const String _checkModeToggle = '\$C\n';

/// A started app with its program in place.
///
/// Every app of a session shares one [documents] directory, so each holds
/// the same profile and the same program path, as one installation does
/// across connections.
class SessionBench {
  SessionBench._(this.session, this.trace, this.app);

  static Future<SessionBench> start(
    RecordedSession session,
    Directory documents, {
    Duration profileStoreLatency = Duration.zero,
    DateTime Function() clock = stillClock,
  }) async {
    noteReplayStep('the ${session.name} bench was asked for');
    final trace = SessionTrace.read(session.name);
    final programs = Directory('${documents.path}/programs');
    File('${programs.path}/${session.program}')
      ..createSync(recursive: true)
      ..writeAsStringSync(trace.program);
    noteReplayStep('the program was written to the program folder');
    final app = await ScriptedApp.start(
      session.peer(trace),
      documents: documents,
      programDirectory: programs.path,
      profileStoreLatency: profileStoreLatency,
      clock: clock,
    );
    app.dataPlane.store(session.program, trace.program);
    return SessionBench._(session, trace, app);
  }

  /// Puts the controller [next] was recorded from at the app's address,
  /// with its program in place, and returns the bench that plays it. The
  /// app is this bench's: it was not restarted, and it holds whatever the
  /// links before left in it.
  ///
  /// Call it with the link closed.
  SessionBench followedBy(RecordedSession next) {
    noteReplayStep('the ${next.name} controller took the address');
    final nextTrace = SessionTrace.read(next.name);
    final programs = app
        .getIt<ProfileRepository>()
        .activeProfile!
        .programDirectory!;
    File('$programs/${next.program}')
      ..createSync(recursive: true)
      ..writeAsStringSync(nextTrace.program);
    app.dataPlane.store(next.program, nextTrace.program);
    app.socket.peer = next.peer(nextTrace);

    return SessionBench._(next, nextTrace, app);
  }

  final RecordedSession session;
  final SessionTrace trace;
  final ScriptedApp app;

  /// Connects, and returns the lines the opening wrote.
  Future<List<String>> open() async {
    app.socket.peerAnswers = true;
    final from = app.socket.written.length;
    await app.connect(until: session.opened);
    return _openingLines(session, app.socket.written.skip(from));
  }

  /// The operator selects the recorded program, unless the app already
  /// shows it: a LinuxCNC selection derives from the program the controller
  /// reports open.
  Future<void> selectProgram() async {
    if (app.files.state.selectedFile != null) return;
    await app.selectProgram(session.program);
  }

  /// The recorded messages, in order.
  List<InboundMessage> get messages =>
      trace.events.whereType<InboundMessage>().toList();

  /// Plays the recording through message [last], the operator starting
  /// the program where the recording marks the start. [afterEach] reads
  /// the app after each message, with the message's zero-based index.
  Future<void> playThrough(
    int last, {
    void Function(ScriptedApp app, int index)? afterEach,
  }) async {
    app.socket.peerAnswers = false;
    var index = 0;
    for (final event in trace.events) {
      switch (event) {
        case TraceMark(name: runStartMark):
          // The recorded run started, so its operator accepted whatever
          // the pre-run check found.
          app.getIt<PreRunValidationCubit>().setOverride(true);
          await app.startProgram();
        case TraceMark():
          break;
        case InboundMessage(:final raw):
          app.socket.say(raw);
          await app.settle();
          afterEach?.call(app, index);
          if (index++ == last) {
            noteReplayStep('the recording played through message $index');
            return;
          }
      }
    }
  }

  Future<void> dispose() => app.dispose();
}
