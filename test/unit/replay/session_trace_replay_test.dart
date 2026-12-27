import 'package:cnc_machine_domain/testing.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart'
    show GrblMessageParser, GrblRealtimeReportParser;
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_backend_grblhal/src/grblhal_backend_parser.dart';
import 'package:rove_backend_grblhal/src/grblhal_message_translator.dart';
import 'package:rove_backend_linuxcnc/src/linuxcnc_backend_parser.dart';
import 'package:test/test.dart';

import '../../utils/empty_alarm_error_metadata.dart';
import '../../utils/session_trace.dart';

/// What replaying a recorded run through the execution policy produced.
class _ReplayOutcome {
  /// Every verdict that changed the run, in order.
  final List<_ReplayVerdict> verdicts = [];

  /// Status reports seen between the run request and the first verdict.
  int statusReportsBeforeVerdict = 0;

  /// Machine positions reported during the run.
  final List<({double x, double y, double z})> positions = [];

  /// Messages the parser turned into no update at all.
  final List<String> unparsed = [];
}

/// Lines a grblHAL controller identifies itself and its network with. A
/// trace holds none: recording starts after the connection handshake.
final RegExp _grblIdentityLine = RegExp(
  r'^\[(VER|OPT|NEWOPT|FIRMWARE|NVS STORAGE|DRIVER|DRIVER VERSION|'
  r'DRIVER OPTIONS|BOARD|AUX IO|PLUGIN|FREE MEMORY|IP|MAC|NETCON|WIFI MAC|'
  r'SSID|HOSTNAME)[:\]]',
);

/// Tolerance for the square returning to its start, in millimetres.
const double _positionToleranceMm = 0.01;

/// The link a recorded session ran on: open, its handshake done.
const CncConnectionState _openLink = CncConnected(
  url: 'ws://trace',
  machineStatus: MachineStatus.idle,
  backend: ControllerBackend.grblHal,
);

/// Each way a link closes: by request or loss, and by failure.
const List<CncConnectionState> _closedLinks = [
  CncDisconnected(),
  CncConnectionError(reason: ConnectionErrorReason.transportFailed),
];

/// What closing the link after each message of a recorded session
/// produced (§spec:derived-state).
class _LinkCutSweep {
  /// The phase after each message, with the link still open.
  final List<SystemPhase> phasesBeforeCut = [];

  /// The phase after each message, with the link closed straight after
  /// it: one entry per message and way of closing.
  final List<SystemPhase> phasesAfterCut = [];

  /// How many messages arrived before the first status report.
  int messagesBeforeFirstReport = 0;
}

/// @spec §spec:seam-correctness-testing — a session recorded from a live
/// controller replays through its backend parser and the execution
/// policy, and reaches the outcome the live run reached.
void main() {
  group('a sender-paced run recorded from a grblHAL controller', () {
    late SessionTrace trace;
    late _ReplayOutcome outcome;

    setUpAll(() {
      trace = SessionTrace.read('grblhal_square');
      outcome = _replaySenderPaced(trace);
    });

    test('is the recording of a grblHAL session', () {
      expect(trace.backend, ControllerBackend.grblHal.name);
    });

    test('carries no controller or network identity', () {
      final identityLines = [
        for (final event in trace.events)
          if (event case InboundMessage(
            :final raw,
          ) when _grblIdentityLine.hasMatch(raw))
            raw,
      ];
      expect(identityLines, isEmpty);
    });

    test('every message parses into at least one update or an ack', () {
      expect(outcome.unparsed, isEmpty);
    });

    test('completes exactly once, as its only verdict', () {
      expect(outcome.verdicts, [_ReplayVerdict.complete]);
    });

    test('stays running while the controller reports motion', () {
      expect(outcome.statusReportsBeforeVerdict, greaterThan(1));
    });

    test('ends where it started, as the square program does', () {
      final start = outcome.positions.first;
      final end = outcome.positions.last;
      expect(end.x, closeTo(start.x, _positionToleranceMm));
      expect(end.y, closeTo(start.y, _positionToleranceMm));
      expect(end.z, closeTo(start.z, _positionToleranceMm));
    });

    _linkCutTests(() {
      final parser = GrblHalBackendParser(
        GrblMessageParser(GrblRealtimeReportParser()),
        EmptyAlarmErrorMetadata(),
        link: FakeConnectionStateProvider.opened(),
        pendantMode: () => null,
      );
      try {
        return _cutLinkAfterEachMessage(
          trace,
          (raw) => parser.parse(MessageTranslator.fromRaw(raw)).toList(),
        );
      } finally {
        parser.dispose();
      }
    });
  });

  group('a controller-paced run recorded from the LinuxCNC sim', () {
    late SessionTrace trace;
    late _ReplayOutcome outcome;

    setUpAll(() {
      trace = SessionTrace.read('linuxcnc_square');
      outcome = _replayControllerPaced(trace);
    });

    test('is the recording of a LinuxCNC session', () {
      expect(trace.backend, ControllerBackend.linuxCnc.name);
    });

    test('completes exactly once, and never reads as an abort', () {
      expect(outcome.verdicts, [_ReplayVerdict.complete]);
    });

    test('stays running while the interpreter executes', () {
      expect(outcome.statusReportsBeforeVerdict, greaterThan(1));
    });

    test('ends where it started, as the square program does', () {
      final start = outcome.positions.first;
      final end = outcome.positions.last;
      expect(end.x, closeTo(start.x, _positionToleranceMm));
      expect(end.y, closeTo(start.y, _positionToleranceMm));
      expect(end.z, closeTo(start.z, _positionToleranceMm));
    });

    _linkCutTests(() {
      final parser = LinuxCncBackendParser(
        link: FakeConnectionStateProvider.opened(),
      );
      return _cutLinkAfterEachMessage(
        trace,
        (raw) => parser
            .parse(
              ControllerMessage(
                content: raw,
                type: ControllerMessageType.other,
              ),
            )
            .toList(),
      );
    });
  });
}

/// What only a recorded session can show of the phase
/// (§spec:derived-state): its sequence under real traffic, and under a
/// cut after each message. The policy's own table is checked
/// exhaustively in its package.
void _linkCutTests(_LinkCutSweep Function() run) {
  group('with the link closed after each message in turn', () {
    late _LinkCutSweep sweep;

    setUpAll(() => sweep = run());

    test('initializes until the first status report, then stays '
        'operational', () {
      expect(sweep.phasesBeforeCut, [
        for (var i = 0; i < sweep.phasesBeforeCut.length; i++)
          i < sweep.messagesBeforeFirstReport
              ? SystemPhase.initializing
              : SystemPhase.operational,
      ]);
      expect(sweep.phasesBeforeCut, contains(SystemPhase.operational));
    });

    test('is disconnected after a cut at every message', () {
      expect(
        sweep.phasesAfterCut,
        hasLength(sweep.phasesBeforeCut.length * _closedLinks.length),
      );
      expect(sweep.phasesAfterCut, everyElement(SystemPhase.disconnected));
    });
  });
}

/// Replay [trace] through [parse] into the lifecycle policy, and close
/// the link after each message in turn.
///
/// The facts after a message are a value, so each cut is derived from
/// them without replaying the messages before it again.
_LinkCutSweep _cutLinkAfterEachMessage(
  SessionTrace trace,
  List<MachineUpdate> Function(String raw) parse,
) {
  final sweep = _LinkCutSweep();
  // A trace starts after the handshake: the link is open and
  // initialization has begun.
  var phase = SystemPhase.initializing;
  var reportSeen = false;

  SystemPhase phaseOn(CncConnectionState link) => SystemLifecyclePolicy.phase(
    connection: link,
    initializationComplete: false,
    machineStateKnown: reportSeen,
    readinessTimeoutElapsed: false,
    current: phase,
  );

  for (final event in trace.events) {
    if (event is! InboundMessage) continue;

    // The readiness predicate is met by the first status report
    // (§spec:system-lifecycle).
    if (parse(event.raw).whereType<StatusUpdate>().isNotEmpty) {
      reportSeen = true;
    }
    if (!reportSeen) sweep.messagesBeforeFirstReport++;

    phase = phaseOn(_openLink);
    sweep.phasesBeforeCut.add(phase);
    sweep.phasesAfterCut.addAll(_closedLinks.map(phaseOn));
  }
  return sweep;
}

/// The raw text of a grblHAL acknowledgement.
const String _grblAck = 'ok';

/// Replay a sender-paced trace. The app is the executor, so the run is
/// Running from the request on, and its feed is complete once every
/// command has been acknowledged.
_ReplayOutcome _replaySenderPaced(SessionTrace trace) {
  final parser = GrblHalBackendParser(
    GrblMessageParser(GrblRealtimeReportParser()),
    EmptyAlarmErrorMetadata(),
    link: FakeConnectionStateProvider.opened(),
    pendantMode: () => null,
  );
  final outcome = _ReplayOutcome();
  var phase = RunPhase.notRunning;
  var totalCommands = 0;
  var acknowledged = 0;

  try {
    for (final event in trace.events) {
      switch (event) {
        case TraceMark(name: runStartMark, :final data):
          phase = RunPhase.running;
          totalCommands = data['totalCommands']! as int;
        case TraceMark():
          break;
        case InboundMessage(:final raw):
          final updates = parser.parse(MessageTranslator.fromRaw(raw)).toList();
          final isAck = raw.trim() == _grblAck;
          if (isAck && phase == RunPhase.running) acknowledged++;
          if (updates.isEmpty && !isAck) outcome.unparsed.add(raw);
          _recordPositions(updates, outcome);

          for (final status in updates.whereType<StatusUpdate>()) {
            final verdict = ProgramExecutionPolicy.onSenderActivity(
              phase: phase,
              machineIdle: status.activityState is ActivityIdle,
              toolChanging: status.activityState is ActivityToolChanging,
              feedDone: acknowledged >= totalCommands,
              // The recorded sessions hold no controller restart.
              controllerRestarted: false,
            );
            phase = _afterVerdict(phase, switch (verdict) {
              SenderActivityReaction.none => null,
              SenderActivityReaction.stopAfterExternalReset =>
                _ReplayVerdict.stopAfterExternalReset,
              SenderActivityReaction.enterToolChange =>
                _ReplayVerdict.enterToolChange,
              SenderActivityReaction.complete => _ReplayVerdict.complete,
            }, outcome);
          }
      }
    }
  } finally {
    parser.dispose();
  }
  return outcome;
}

/// Replay a controller-paced trace. The controller is the executor, so
/// the run is Starting until the controller is seen executing, and it
/// completes only if the interpreter read the program to its end.
_ReplayOutcome _replayControllerPaced(SessionTrace trace) {
  final parser = LinuxCncBackendParser(
    link: FakeConnectionStateProvider.opened(),
  );
  final programLines = trace.program.split('\n');
  final outcome = _ReplayOutcome();
  var phase = RunPhase.notRunning;
  int? frontier;
  var lineReported = false;
  var lineDropped = false;

  for (final event in trace.events) {
    switch (event) {
      case TraceMark(name: runStartMark):
        phase = RunPhase.starting;
      case TraceMark():
        break;
      case InboundMessage(:final raw):
        final updates = parser
            .parse(
              ControllerMessage(
                content: raw,
                type: ControllerMessageType.other,
              ),
            )
            .toList();
        _recordPositions(updates, outcome);

        for (final update in updates.whereType<InterpreterReadLineUpdate>()) {
          frontier =
              ProgramExecutionPolicy.advancedReadFrontier(
                current: frontier,
                reportedReadLine: update.readLine,
              ) ??
              frontier;
        }

        if (phase == RunPhase.running) {
          for (final update in updates.whereType<LineNumberUpdate>()) {
            lineReported |= update.lineNumber != null;
            lineDropped = lineReported && update.lineNumber == null;
          }
        }

        for (final status in updates.whereType<StatusUpdate>()) {
          final idle = status.activityState is ActivityIdle;
          // The status projection promotes an awaited start to Running
          // once the controller is seen executing.
          if (phase == RunPhase.starting && !idle) {
            phase = RunPhase.running;
          }
          final verdict = ProgramExecutionPolicy.onControllerActivity(
            phase: phase,
            machineIdle: idle,
            toolChanging: status.activityState is ActivityToolChanging,
            readFrontierReachedEnd:
                ProgramExecutionPolicy.readFrontierReachedEnd(
                  frontier,
                  programLines,
                ),
            executingLineDropped: lineDropped,
          );
          phase = _afterVerdict(phase, switch (verdict) {
            ControllerActivityReaction.none => null,
            ControllerActivityReaction.finalizeAbort =>
              _ReplayVerdict.finalizeAbort,
            ControllerActivityReaction.stopAfterExternalReset =>
              _ReplayVerdict.stopAfterExternalReset,
            ControllerActivityReaction.enterToolChange =>
              _ReplayVerdict.enterToolChange,
            ControllerActivityReaction.failAtIdle => _ReplayVerdict.failAtIdle,
            ControllerActivityReaction.complete => _ReplayVerdict.complete,
          }, outcome);
        }
    }
  }
  return outcome;
}

void _recordPositions(List<MachineUpdate> updates, _ReplayOutcome outcome) {
  for (final update in updates.whereType<CoordinateUpdate>()) {
    final position = update.machinePosition;
    if (position != null) {
      outcome.positions.add((x: position.x, y: position.y, z: position.z));
    }
  }
}

/// What a replayed report did to the run, whichever pacing's decision
/// judged it.
enum _ReplayVerdict {
  finalizeAbort,
  stopAfterExternalReset,
  enterToolChange,
  failAtIdle,
  complete,
}

/// Record [verdict], null when the report changed nothing, and return the
/// phase the run is in after it.
RunPhase _afterVerdict(
  RunPhase phase,
  _ReplayVerdict? verdict,
  _ReplayOutcome outcome,
) {
  if (verdict == null) {
    if (phase == RunPhase.running && outcome.verdicts.isEmpty) {
      outcome.statusReportsBeforeVerdict++;
    }
    return phase;
  }
  outcome.verdicts.add(verdict);
  return switch (verdict) {
    _ReplayVerdict.enterToolChange => RunPhase.toolChange,
    _ReplayVerdict.finalizeAbort ||
    _ReplayVerdict.stopAfterExternalReset ||
    _ReplayVerdict.failAtIdle ||
    _ReplayVerdict.complete => RunPhase.ended,
  };
}
