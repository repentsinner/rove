import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:fake_async/fake_async.dart';
import 'package:rove_backend_grblhal/src/character_counting_streaming_service.dart';
import 'package:rove_backend_grblhal/src/grbl_message_plane.dart';
import 'package:rove_backend_grblhal/src/grbl_origin_router.dart';
import 'package:rove_backend_grblhal/src/grbl_protocol_service.dart';
import 'package:rove_backend_grblhal/src/outbound_line_record.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';

/// Model-based test support for the character-counting sender
/// (§spec:seam-correctness-testing).
///
/// A [SenderModelCase] is a program, a model controller's buffer sizes, and
/// a schedule of [ModelStep]s. The schedule interleaves lines from another
/// subsystem before and during the run, because the sender shares the link.
/// Another subsystem sends whenever it wants, with no regard for room: the
/// message plane holds its line until the receive buffer has room. The
/// schedule also loses replies on their way and has the controller dwell,
/// withholding a reply while it reports idle with its buffer empty.
/// [SenderModelCase.generate] derives one from a
/// seed, [runSenderModelCase] plays it against the real sender under fake
/// time, and [shrinkSenderModelCase] reduces a failing case to a minimal
/// reproduction.

/// A buffer report as the sender consumes it.
typedef BufferReport = ({int plannerBlocksAvailable, int rxBytesAvailable});

/// Bytes a line occupies in the controller's receive buffer: its characters
/// plus the terminator the protocol service frames it with.
int wireBytes(String line) => GrblProtocolService.wireByteCount(line);

/// A line another subsystem sends on the link the run feeds: a parser-state
/// query, which takes receive-buffer bytes, no planner block, and an `ok`.
const String foreignLine = r'$G';

/// A line another subsystem sends that is sent at once or refused: a
/// homing cycle.
const String nowOrNeverLine = r'$H';

/// The report the model controller answers [foreignLine] with, before its
/// acknowledgement.
const String parserStateReport = '[GC:G0 G54 G17 G21 G90 G94 M5 M9 T0 F0 S0]';

/// The banner the model controller prints when it starts up.
const String startupBanner = "GrblHAL 1.1f ['\$' or '\$HELP' for help]";

/// A reply the model controller has produced for one received line, or the
/// banner it printed on a reset.
class ModelReply {
  const ModelReply(this.errorCode, {required this.answersProgram})
    : isBanner = false,
      isParserState = false,
      status = null;

  /// A status report, which travels the one stream in the order the
  /// controller wrote it, as every message does.
  const ModelReply.status(String report)
    : errorCode = null,
      answersProgram = false,
      isBanner = false,
      isParserState = false,
      status = report;

  const ModelReply.banner()
    : errorCode = null,
      answersProgram = false,
      isBanner = true,
      isParserState = false,
      status = null;

  /// The report a parser-state query draws before its acknowledgement.
  const ModelReply.parserState()
    : errorCode = null,
      answersProgram = false,
      isBanner = false,
      isParserState = true,
      status = null;

  /// The status report this message is, or null when it is another kind.
  final String? status;

  /// Whether this is the start-up banner and not a reply.
  final bool isBanner;

  /// Whether this is a parser-state report and not a reply.
  final bool isParserState;

  /// The `error:N` code, or null for `ok`.
  final int? errorCode;

  /// Whether the line this reply answers was a line of the program.
  final bool answersProgram;

  /// The message as the controller writes it. A reply names no line.
  String get wire =>
      status ??
      (isBanner
          ? startupBanner
          : isParserState
          ? parserStateReport
          : errorCode == null
          ? 'ok'
          : 'error:$errorCode');
}

/// A deterministic fake grblHAL with a finite receive buffer and planner.
///
/// Lines the sender transmits land in the receive buffer at once, which is
/// the worst case for occupancy. [parseLine] moves the oldest line into the
/// planner and queues its reply in [outbox]; the test decides when the
/// sender sees that reply. A line that does not fit is recorded in
/// [overruns] instead of thrown, so the test asserts on it.
///
/// A line longer than the whole buffer fits when it arrives with the buffer
/// empty and no dwell in progress. grblHAL is then waiting for a line, and
/// reads each byte out of its receive buffer as it arrives.
///
/// The model also stands in for the command seam: it offers each line to
/// [plane], as the communication repository does, and receives the line
/// when the plane sends it.
class ModelGrblController implements CommunicationRepository {
  ModelGrblController({
    required this.rxCapacity,
    required this.plannerCapacity,
    required List<int?> errorCodes,
    required GrblMessagePlane plane,
  }) : _errorCodes = errorCodes,
       _plane = plane;

  final GrblMessagePlane _plane;

  /// Receive buffer size in bytes.
  final int rxCapacity;

  /// Planner size in blocks.
  final int plannerCapacity;

  /// Reply for the n-th program line: an error code, or null for `ok`.
  final List<int?> _errorCodes;

  /// Received lines not yet parsed, each with the program lines received
  /// before it.
  final Queue<({String line, bool program, int programLinesBefore})> _rxLines =
      Queue();
  int _rxBytesUsed = 0;
  int _plannerBlocksUsed = 0;

  /// Every program line received, in arrival order.
  final List<String> received = [];

  /// Empty lines received. The record sends one to clear a held error,
  /// and one to free the room its markers hold.
  int emptyLinesReceived = 0;

  /// Empty lines parsed while an error stood: the record's clears of a
  /// held error.
  int heldErrorClears = 0;

  /// Program lines received before the first empty line that cleared a
  /// held error, or null before one has.
  int? programLinesAtFirstClear;

  /// One entry per line that arrived without room in the receive buffer.
  final List<String> overruns = [];

  /// Replies produced but not yet delivered to the sender.
  final Queue<ModelReply> outbox = Queue<ModelReply>();

  int _programLinesParsed = 0;

  /// Replies to program lines the controller has written, delivered or
  /// not. A sender that counts more lines answered retired one early.
  int get programRepliesWritten => programReplyCodes.length;

  /// The `error:N` code, or null for `ok`, of each reply to a program
  /// line the controller has written, in the order written.
  final List<int?> programReplyCodes = [];

  /// The error a rejected G-code line left standing, or null. grblHAL
  /// answers every later G-code line with it, unparsed, until a `$` line
  /// or an empty line clears it (`protocol.c`, `protocol_main_loop`).
  int? _standingError;

  /// Whether the protocol service ends a line with a carriage return and
  /// a line feed. grblHAL skips the second character of such a pair, but
  /// not after a G-code line it rejects: it parses the line feed as an
  /// empty line, answers `ok`, and clears the standing error.
  static bool get _crlf => GrblProtocolService.commandTerminator == '\r\n';

  /// Whether the next valid program line the controller parses is a
  /// dwell: it leaves the receive buffer and its reply is withheld.
  bool dwellNext = false;

  /// The reply a dwell in progress withholds.
  ModelReply? _withheld;

  /// Called as each line comes off the wire, with whether it is a line of
  /// the run under test, and whether it is the record's own marker.
  void Function({required bool program, required bool marker})? onReceive;

  /// Whether the run under test has started. A program-origin line that
  /// arrives before it belongs to an earlier run, which the model counts
  /// with the other subsystems' lines.
  bool runStarted = false;

  /// Whether the controller holds no line and has no reply on its way.
  bool get isQuiet => _rxLines.isEmpty && outbox.isEmpty && _withheld == null;

  /// The status report a poll would return at this instant. The
  /// controller reports idle whenever its planner is empty, a dwell
  /// included.
  String get statusReport {
    final report = bufferReport;
    final state = _plannerBlocksUsed == 0 ? 'Idle' : 'Run';

    return '<$state|MPos:0,0,0|Bf:${report.plannerBlocksAvailable},'
        '${report.rxBytesAvailable}>';
  }

  /// The report a status poll would return at this instant.
  BufferReport get bufferReport => (
    plannerBlocksAvailable: plannerCapacity - _plannerBlocksUsed,
    rxBytesAvailable: rxCapacity - _rxBytesUsed,
  );

  @override
  Future<bool> sendCommand(
    MachineCommand command, {
    MessageOrigin origin = MessageOrigin.system,
  }) {
    // A homing command stands for every line that is sent now or never.
    final wire = command is HomingCommand
        ? const TextWireCommand(
            nowOrNeverLine,
            admission: LineAdmission.nowOrNever,
          )
        : TextWireCommand((command as SystemCommand).command);
    // Decided when the line is offered: a line of an earlier run that
    // waits for room into the run under test is still not that run's.
    final program = origin == MessageOrigin.program && runStarted;

    return _plane.outbound(
      wire,
      origin,
      send: () => receive(wire.text, program: program),
    );
  }

  /// Takes [line] off the wire into the receive buffer.
  void receive(String line, {bool program = false, bool marker = false}) {
    onReceive?.call(program: program, marker: marker);
    if (line.isEmpty) {
      emptyLinesReceived++;
    }
    final bytes = wireBytes(line);
    // A line sent between a reset and the arrival of its banner is
    // answered after the record was emptied, so the record undercounts
    // from there. The model's byte account ends at the reset, as its
    // account of the run does.
    final readAsItArrives = _rxBytesUsed == 0 && _withheld == null;
    if (!wasReset && !readAsItArrives && _rxBytesUsed + bytes > rxCapacity) {
      overruns.add(
        'line ${received.length} ($bytes B) arrived with $_rxBytesUsed of '
        '$rxCapacity B in use',
      );
    }
    _rxLines.add((
      line: line,
      program: program,
      programLinesBefore: received.length,
    ));
    _rxBytesUsed += bytes;
    if (program) received.add(line);
  }

  /// Parse the oldest received line and queue its reply.
  ///
  /// A valid program line needs a free planner block; with the planner full
  /// the reply is held and the line keeps its receive-buffer bytes. A line
  /// the controller rejects replies `error:N` and takes no block, and so
  /// does every program line after it while the error stands. A line from
  /// another subsystem is a `$` line: it takes no block, replies `ok`,
  /// after a parser-state report when it is [foreignLine], and clears the
  /// standing error.
  ///
  /// A dwell in progress blocks the controller: it parses nothing until
  /// [endDwell].
  bool parseLine() {
    if (_rxLines.isEmpty || _withheld != null) return false;

    final next = _rxLines.first;
    int? errorCode;
    var rejectedByParser = false;
    if (next.program) {
      final verdict = _programLinesParsed < _errorCodes.length
          ? _errorCodes[_programLinesParsed]
          : null;
      errorCode = _standingError ?? verdict;
      rejectedByParser = _standingError == null && verdict != null;
      final dwell = errorCode == null && dwellNext;
      if (errorCode == null && !dwell) {
        if (_plannerBlocksUsed >= plannerCapacity) return false;
        _plannerBlocksUsed++;
      }
      _programLinesParsed++;
      if (dwell) {
        dwellNext = false;
        _rxLines.removeFirst();
        _rxBytesUsed -= wireBytes(next.line);
        _withheld = const ModelReply(null, answersProgram: true);

        return true;
      }
    }
    _rxLines.removeFirst();
    _rxBytesUsed -= wireBytes(next.line);
    if (next.line == foreignLine) outbox.add(const ModelReply.parserState());
    _write(ModelReply(errorCode, answersProgram: next.program));
    if (!next.program) {
      if (next.line.isEmpty && _standingError != null) {
        heldErrorClears++;
        programLinesAtFirstClear ??= next.programLinesBefore;
      }
      _standingError = null;
    } else if (rejectedByParser) {
      _standingError = errorCode;
      if (_crlf) {
        // The line feed after the rejected line, parsed as an empty line.
        _write(const ModelReply(null, answersProgram: false));
        _standingError = null;
      }
    }

    return true;
  }

  void _write(ModelReply reply) {
    if (reply.answersProgram) programReplyCodes.add(reply.errorCode);
    outbox.add(reply);
  }

  /// Ends a dwell in progress: the controller writes the reply it
  /// withheld.
  void endDwell() {
    final withheld = _withheld;
    if (withheld == null) return;
    _withheld = null;
    _write(withheld);
  }

  /// Whether the controller has been reset.
  bool wasReset = false;

  /// Resets the controller: it discards what it holds and prints its
  /// banner. Replies it wrote before the reset are still on their way.
  void reset() {
    _rxLines.clear();
    _rxBytesUsed = 0;
    _plannerBlocksUsed = 0;
    _withheld = null;
    _standingError = null;
    dwellNext = false;
    wasReset = true;
    outbox.add(const ModelReply.banner());
  }

  /// Finish executing the oldest planner block.
  bool executeBlock() {
    if (_plannerBlocksUsed == 0) return false;
    _plannerBlocksUsed--;

    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The invariants the model test asserts.
enum SenderInvariant {
  rxOverrun('bytes in flight exceeded the receive buffer'),
  lineOrder('lines were not sent once each, in program order'),
  sentWhileHeld('a line was sent during a pause or a flow hold'),
  sentAfterStop('a line was sent after stop'),
  sentAfterRefusal(
    'a program line was sent after the controller refused a line of the run',
  ),
  sentAfterReset(
    'a program line was sent after the controller\'s start-up banner arrived',
  ),
  replyMatching('a reply was not matched to the line it answers'),
  runEnds('the run did not end within the step bound'),
  retiredEarly('a line was retired before the controller answered it'),
  runHeldOff(
    'more than one line of the run went ahead of a waiting line of another '
    'subsystem',
  ),
  foreignSettles(
    'a line from another subsystem was neither sent nor reported dropped',
  ),
  recordEmpties(
    'the record of outbound lines held a line after every reply arrived',
  ),
  clearedUnderRun(
    'the record cleared the held error while the run fed lines, or more '
    'than once',
  );

  const SenderInvariant(this.statement);

  final String statement;
}

/// One broken invariant, with the observation that broke it.
class SenderViolation {
  const SenderViolation(this.invariant, this.detail);

  final SenderInvariant invariant;
  final String detail;

  @override
  String toString() =>
      '${invariant.name}: ${invariant.statement}\n'
      '  $detail';
}

/// What one step of the schedule does.
enum StepKind {
  /// The controller parses one line.
  parse,

  /// The controller finishes one planner block.
  execute,

  /// The sender receives the oldest queued replies.
  deliver,

  /// The sender receives a buffer report taken at this instant.
  freshStatus,

  /// The sender receives a buffer report taken earlier.
  staleStatus,

  /// The sender's message stream carries a message that is not a reply.
  unrelatedMessage,

  /// Another subsystem sends [foreignLine], whether or not the controller
  /// has room for it.
  foreignCommand,

  /// Another subsystem sends [nowOrNeverLine].
  nowOrNeverCommand,

  /// The oldest message on its way from the controller is lost.
  loseReply,

  /// The next valid program line the controller parses is a dwell.
  dwell,

  /// A dwell in progress ends.
  endDwell,

  /// The controller is reset from outside the app.
  reset,
  pause,
  resume,
  flowHold,
  flowRelease,

  /// Time passes with nothing happening.
  elapse,
  stop,
}

/// One step of the schedule. [amount] is a reply count for
/// [StepKind.deliver], a report selector for [StepKind.staleStatus],
/// milliseconds for [StepKind.elapse], and unused otherwise.
class ModelStep {
  const ModelStep(this.kind, [this.amount = 0]);

  final StepKind kind;
  final int amount;

  bool get _hasAmount =>
      kind == StepKind.deliver ||
      kind == StepKind.staleStatus ||
      kind == StepKind.elapse;

  @override
  String toString() => _hasAmount ? '${kind.name}($amount)' : kind.name;
}

/// One program line and the reply the model controller gives it.
class ProgramLine {
  const ProgramLine({
    required this.text,
    required this.fileLineIndex,
    this.errorCode,
  });

  final String text;
  final int fileLineIndex;

  /// The `error:N` code the controller replies with, or null for `ok`.
  final int? errorCode;

  ProgramLine withText(String text) => ProgramLine(
    text: text,
    fileLineIndex: fileLineIndex,
    errorCode: errorCode,
  );

  ProgramLine withoutError() =>
      ProgramLine(text: text, fileLineIndex: fileLineIndex);

  @override
  String toString() {
    final reply = errorCode == null ? 'ok' : 'error:$errorCode';

    return '"$text" (${wireBytes(text)} B, file line $fileLineIndex, $reply)';
  }
}

/// A complete input to the model test.
class SenderModelCase {
  const SenderModelCase({
    required this.rxCapacity,
    required this.plannerCapacity,
    required this.lines,
    required this.steps,
    this.foreignBeforeRun = 0,
    this.foreignParsedBeforeRun = 0,
    this.linkLags = false,
  });

  /// Shortest line the generator and the shrinker produce.
  static const int minLineLength = 2;

  static const int _minRxCapacity = 8;
  static const int _maxRxCapacity = 200;
  static const int _maxPlannerCapacity = 16;
  static const int _maxProgramLines = 30;
  static const int _maxSteps = 150;

  /// Longest "short" line; several of these are in flight at once.
  static const int _shortLineLength = 8;

  /// Lines this close to the buffer size fill it alone.
  static const int _nearBufferSlack = 3;

  static const int _errorReplyPercent = 12;
  static const int _stopPercent = 10;
  static const int _resetPercent = 10;
  static const int _lossPercent = 30;
  static const int _lagPercent = 30;

  /// Most replies one case loses.
  static const int _maxLosses = 2;
  static const int _percent = 100;

  /// Highest `error:N` code the model replies with.
  static const int _maxErrorCode = 79;
  static const int _maxFileLineGap = 3;
  static const int _maxDeliverBatch = 3;
  static const int _maxElapseMs = 500;

  /// Most lines another subsystem has in flight when the run starts.
  static const int _maxForeignBeforeRun = 3;

  /// Relative frequency of each step kind. `stop` is placed separately, at
  /// most once per case, so that most runs reach the end of their program.
  static const Map<StepKind, int> _stepWeights = {
    StepKind.parse: 25,
    StepKind.execute: 20,
    StepKind.deliver: 25,
    StepKind.freshStatus: 5,
    StepKind.staleStatus: 5,
    StepKind.unrelatedMessage: 3,
    StepKind.foreignCommand: 6,
    StepKind.nowOrNeverCommand: 2,
    StepKind.dwell: 2,
    StepKind.endDwell: 3,
    StepKind.pause: 4,
    StepKind.resume: 5,
    StepKind.flowHold: 3,
    StepKind.flowRelease: 4,
    StepKind.elapse: 3,
  };

  final int rxCapacity;
  final int plannerCapacity;
  final List<ProgramLine> lines;
  final List<ModelStep> steps;

  /// Lines another subsystem sent before the run starts: the queries the
  /// app sends on becoming operational.
  final int foreignBeforeRun;

  /// How many of those the controller has parsed when the run starts. Their
  /// replies are still on the way.
  final int foreignParsedBeforeRun;

  /// Whether a status report can take longer than the record's bound to
  /// arrive. It then shows the controller as it was before lines the
  /// record sent since, a marker included: a slow network, or a controller
  /// that reads its input more slowly than the app writes it.
  final bool linkLags;

  /// Derive a case from [seed]. The same seed always yields the same case.
  factory SenderModelCase.generate(int seed) {
    final random = Random(seed);
    final rxCapacity =
        _minRxCapacity + random.nextInt(_maxRxCapacity - _minRxCapacity + 1);
    final plannerCapacity = 1 + random.nextInt(_maxPlannerCapacity);
    final maxLineLength =
        rxCapacity - GrblProtocolService.commandTerminator.length;

    final lines = <ProgramLine>[];
    var fileLineIndex = random.nextInt(_maxFileLineGap);
    final lineCount = random.nextInt(_maxProgramLines + 1);
    for (var i = 0; i < lineCount; i++) {
      final length = switch (random.nextInt(4)) {
        0 => maxLineLength - random.nextInt(_nearBufferSlack),
        1 => minLineLength + random.nextInt(_shortLineLength),
        _ => minLineLength + random.nextInt(maxLineLength - minLineLength + 1),
      }.clamp(minLineLength, maxLineLength);
      lines.add(
        ProgramLine(
          text: _lineText(i, length),
          fileLineIndex: fileLineIndex,
          errorCode: random.nextInt(_percent) < _errorReplyPercent
              ? 1 + random.nextInt(_maxErrorCode)
              : null,
        ),
      );
      fileLineIndex += 1 + random.nextInt(_maxFileLineGap);
    }

    final totalWeight = _stepWeights.values.fold(0, (a, b) => a + b);
    final steps = <ModelStep>[];
    final stepCount = random.nextInt(_maxSteps + 1);
    for (var i = 0; i < stepCount; i++) {
      var pick = random.nextInt(totalWeight);
      final kind = _stepWeights.entries.firstWhere((entry) {
        pick -= entry.value;

        return pick < 0;
      }).key;
      steps.add(
        ModelStep(kind, switch (kind) {
          StepKind.deliver => 1 + random.nextInt(_maxDeliverBatch),
          StepKind.staleStatus => random.nextInt(_maxSteps),
          StepKind.elapse => 1 + random.nextInt(_maxElapseMs),
          _ => 0,
        }),
      );
    }
    if (random.nextInt(_percent) < _stopPercent) {
      steps.insert(
        random.nextInt(steps.length + 1),
        const ModelStep(StepKind.stop),
      );
    }

    if (random.nextInt(_percent) < _resetPercent) {
      steps.insert(
        random.nextInt(steps.length + 1),
        const ModelStep(StepKind.reset),
      );
    }
    // Placed apart, in a minority of cases: a case with no loss is held to
    // the exact account of every reply.
    if (random.nextInt(_percent) < _lossPercent) {
      final losses = 1 + random.nextInt(_maxLosses);
      for (var i = 0; i < losses; i++) {
        steps.insert(
          random.nextInt(steps.length + 1),
          const ModelStep(StepKind.loseReply),
        );
      }
    }
    final foreignBeforeRun = random.nextInt(_maxForeignBeforeRun + 1);
    final foreignParsedBeforeRun = random.nextInt(foreignBeforeRun + 1);

    return SenderModelCase(
      rxCapacity: rxCapacity,
      plannerCapacity: plannerCapacity,
      lines: lines,
      steps: steps,
      foreignBeforeRun: foreignBeforeRun,
      foreignParsedBeforeRun: foreignParsedBeforeRun,
      linkLags: random.nextInt(_percent) < _lagPercent,
    );
  }

  /// A line of exactly [length] characters, numbered so that each is distinct.
  static String _lineText(int ordinal, int length) =>
      'N${ordinal + 1}G1X'.padRight(length, '0').substring(0, length);

  SenderModelCase copyWith({
    List<ProgramLine>? lines,
    List<ModelStep>? steps,
    int? foreignBeforeRun,
    int? foreignParsedBeforeRun,
  }) {
    return SenderModelCase(
      rxCapacity: rxCapacity,
      plannerCapacity: plannerCapacity,
      lines: lines ?? this.lines,
      steps: steps ?? this.steps,
      foreignBeforeRun: foreignBeforeRun ?? this.foreignBeforeRun,
      foreignParsedBeforeRun:
          foreignParsedBeforeRun ?? this.foreignParsedBeforeRun,
      linkLags: linkLags,
    );
  }

  @override
  String toString() {
    final program = lines.isEmpty
        ? '    (none)'
        : lines.map((line) => '    $line').join('\n');

    return 'receive buffer $rxCapacity B, planner $plannerCapacity blocks\n'
        '  before the run: $foreignBeforeRun foreign lines sent, '
        '$foreignParsedBeforeRun parsed\n'
        '  status reports ${linkLags ? 'may arrive late' : 'arrive at once'}\n'
        '  program:\n$program\n'
        '  schedule: ${steps.isEmpty ? '(none)' : steps.join(', ')}';
  }
}

/// A run that ended without a controller reset, with lines unanswered.
class _EarlierRun implements LineRunListener {
  const _EarlierRun();

  @override
  void onLineAnswered(String reply) {}

  @override
  void onRoomFreed() {}

  @override
  void onLineLost() {}
}

/// Rounds the drain may take beyond one per program line.
const int _drainSlackRounds = 4;

/// Rounds the recovery from one lost message may take: the bound, the
/// marker, and its answer, twice over when the marker's answer finds an
/// older query ahead of it.
const int _roundsPerLoss = 6;

/// How long the model's record waits before it sends a marker, and how
/// long a line waits for room. Short enough that the schedule's pauses
/// pass both.
const Duration _lostReplyBound = Duration(milliseconds: 150);

/// The bytes of one of the record's markers.
final int _markerBytes = wireBytes(foreignLine);
const Duration _waitDeadline = Duration(milliseconds: 300);

/// What became of the lines another subsystem offered during one case.
class ForeignTally {
  /// Lines the message plane held back for want of room.
  int held = 0;

  /// Lines reported unsent.
  int dropped = 0;

  /// Empty lines the record sent to clear a held error.
  int emptyLines = 0;
}

/// Play [testCase] against a real [CharacterCountingStreamingService] and
/// return the first invariant it breaks, or null.
///
/// The schedule runs first. Then, unless the schedule stopped the run, the
/// operator's holds are lifted and the model drains: the run shall complete
/// within one round per program line, with more for each message lost.
/// Last, the controller answers what it still holds: every line another
/// subsystem offered shall be sent or reported dropped, and the record of
/// outbound lines shall be empty.
///
/// [reportedRxCapacity] has the controller report a buffer size other than
/// the model's, to the sender and to the message plane alike, which is how
/// the suite proves that an overrun is detected. [tally] receives what
/// became of the other subsystem's lines.
SenderViolation? runSenderModelCase(
  SenderModelCase testCase, {
  int? reportedRxCapacity,
  ForeignTally? tally,
}) {
  SenderViolation? violation;
  fakeAsync((async) {
    final run = _Run(
      testCase,
      async,
      reportedRxCapacity ?? testCase.rxCapacity,
      tally ?? ForeignTally(),
    );
    violation = run.play();
    run.dispose();
  });

  return violation;
}

class _Run {
  _Run(this._case, this._async, this._reportedRxCapacity, this._tally) {
    _model = ModelGrblController(
      rxCapacity: _case.rxCapacity,
      plannerCapacity: _case.plannerCapacity,
      errorCodes: [for (final line in _case.lines) line.errorCode],
      plane: _plane,
    );
    _model.onReceive = _onReceive;
    _plane.attachLink((line) => _model.receive(line, marker: true));
    _sender = CharacterCountingStreamingService(
      communicationRepository: _model,
      lineRecord: _router,
      bufferStatusStream: _bufferReports.stream,
      plannerBlockCapacity: _case.plannerCapacity,
    );
    // The report taken while idle, before anything is sent. Replayed later
    // it claims an empty planner, which is the stale report that matters.
    _reportsTaken.add(_model.bufferReport);
    // The record reads the receive capacity off the same report, and the
    // sender takes it from the record.
    _plane.inbound('<Idle|Bf:${_case.plannerCapacity},$_reportedRxCapacity>');
  }

  final SenderModelCase _case;
  final FakeAsync _async;
  final int _reportedRxCapacity;
  final ForeignTally _tally;

  /// Messages the schedule lost on their way from the controller.
  int _lost = 0;

  /// Lines of the run sent since a waiting line of another subsystem last
  /// went, while one waited.
  int _runLinesAheadOfWaiting = 0;

  /// Lines of another subsystem that have reached the controller.
  int _foreignOnWire = 0;
  SenderViolation? _fairnessViolation;

  /// Whether each line another subsystem offered was sent, or null while
  /// the message plane holds it.
  final List<bool?> _foreignSent = [];

  /// The real record of outbound lines, which attributes every reply.
  final FakeConnectionStateProvider _link =
      FakeConnectionStateProvider.opened();
  late final GrblOriginRouter _router = GrblOriginRouter(
    openLinkGeneration: () => _link.openLinkGeneration,
    lostReplyBound: _lostReplyBound,
    waitDeadline: _waitDeadline,
  );
  late final GrblMessagePlane _plane = GrblMessagePlane(_router);
  late final ModelGrblController _model;
  late final CharacterCountingStreamingService _sender;

  final _bufferReports = StreamController<BufferReport>.broadcast();
  StreamSubscription<StreamingProgress>? _progressSubscription;

  final List<BufferReport> _reportsTaken = [];
  StreamingProgress? _latest;
  bool _done = false;
  bool _paused = false;
  bool _flowHeld = false;
  bool _stopped = false;

  /// Replies to program lines handed to the sender so far.
  int _delivered = 0;

  /// Program lines the model had received, and replies to them handed to
  /// the sender, when the first refusal of a program line was handed over,
  /// or null while none has been.
  ({int received, int delivered})? _atRefusal;

  /// The refusal the sender ended the feed with, or null.
  Object? _feedEnding;

  /// Lines the model had received when the last check ran.
  int _receivedAtLastCheck = 0;

  /// Program lines the model had received when the banner of a reset
  /// reached the app, or null while none has.
  int? _receivedAtBanner;

  SenderViolation? play() {
    // Every second line sent before the run is a line of an earlier run,
    // still unanswered: a stop that did not reset the controller.
    _router.beginRun(const _EarlierRun());
    for (var i = 0; i < _case.foreignBeforeRun; i++) {
      _sendForeign(asEarlierRun: i.isOdd);
    }
    for (var i = 0; i < _case.foreignParsedBeforeRun; i++) {
      _model.parseLine();
    }
    _model.runStarted = true;
    _progressSubscription = _sender
        .streamProgram(
          [for (final line in _case.lines) line.text],
          lineIndices: [for (final line in _case.lines) line.fileLineIndex],
        )
        .listen(
          (progress) => _latest = progress,
          onError: (Object error) => _feedEnding ??= error,
          onDone: () => _done = true,
        );
    _async.flushMicrotasks();
    // Nothing is held yet, so the opening burst is checked for overrun and
    // order only.
    var violation = _check();
    if (violation != null) return violation;

    for (final step in _case.steps) {
      _apply(step);
      _async.flushMicrotasks();
      violation = _check();
      if (violation != null) return violation;
    }

    violation = _stopped
        ? null
        : _model.wasReset
        ? _settleAfterReset()
        : _drain();

    return violation ?? _settleLink();
  }

  /// One round per line the controller may still parse, the record's
  /// marker included, and the rounds a recovery takes for each message
  /// lost.
  int get _settleRoundBound =>
      _case.lines.length +
      _foreignSent.length +
      _lost * _roundsPerLoss +
      _drainSlackRounds;

  /// One turn of the controller with the schedule over: time passes, it
  /// reports its status, ends a dwell, finishes a block, and parses a
  /// line.
  void _turnController() {
    _async.elapse(_lostReplyBound);
    _reportStatus();
    _model
      ..endDwell()
      ..executeBlock()
      ..parseLine();
  }

  /// Whether the record holds no line. It may still hold markers whose
  /// answers were lost, which costs room and attributes nothing.
  bool get _recordEmpty => _router.unansweredLines == 0;

  /// Whether a message was lost and the record holds one line alone,
  /// with no room beside it and the markers it holds for one more marker.
  /// The record cannot prove that line answered without a marker the
  /// controller may not have room for, so the line stays held until the
  /// operator stops the run or the controller restarts
  /// (§spec:grblhal-message-routing).
  bool get _strandedWithoutMarkerRoom =>
      _lost > 0 &&
      _router.unansweredLines == 1 &&
      _router.unansweredLineBytes + _router.markerBytesHeld + _markerBytes >
          _case.rxCapacity;

  /// Lets the controller answer everything it holds, and checks that no
  /// line is left waiting in the message plane or unanswered in the
  /// record.
  SenderViolation? _settleLink() {
    final roundBound = _settleRoundBound;
    for (var round = 0; round < roundBound; round++) {
      _deliver(_model.outbox.length);
      _async.flushMicrotasks();
      if (_model.isQuiet && _recordEmpty) break;
      _turnController();
    }
    final fairness = _fairnessViolation;
    if (fairness != null) return fairness;

    if (_model.overruns.isNotEmpty) {
      return SenderViolation(SenderInvariant.rxOverrun, _model.overruns.first);
    }
    _tally
      ..dropped = _foreignSent.where((sent) => sent == false).length
      ..emptyLines = _model.emptyLinesReceived;
    final unsettled = _foreignSent.where((sent) => sent == null).length;
    if (unsettled > 0) {
      return SenderViolation(
        SenderInvariant.foreignSettles,
        '$unsettled of ${_foreignSent.length} lines were still waiting '
        'with the controller quiet: ${_model.isQuiet}',
      );
    }
    // The drain's checks hold to the end: a reply that arrives as the link
    // settles shall retire no line before the controller answered it.
    final acknowledged = _latest?.commandsAcknowledged ?? 0;
    if (!_model.wasReset &&
        !_stopped &&
        acknowledged > _model.programRepliesWritten) {
      return SenderViolation(
        SenderInvariant.retiredEarly,
        'as the link settled the sender counts $acknowledged lines '
        'answered, and the controller has answered '
        '${_model.programRepliesWritten}',
      );
    }
    if (!_recordEmpty && !_strandedWithoutMarkerRoom) {
      return SenderViolation(
        SenderInvariant.recordEmpties,
        'a line remained after $roundBound rounds with the controller '
        'quiet: ${_model.isQuiet}, and $_lost messages lost',
      );
    }
    // Every line of another subsystem is a `$` line, which never leaves an
    // error held, so only the end of a run leaves one to clear.
    // An empty line that frees the markers' room while no error stands
    // clears nothing.
    final atClear = _model.programLinesAtFirstClear;
    if (_model.heldErrorClears > 1 ||
        (atClear != null && _model.received.length > atClear)) {
      return SenderViolation(
        SenderInvariant.clearedUnderRun,
        '${_model.heldErrorClears} clears of a held error, the first after '
        '$atClear of ${_model.received.length} program lines',
      );
    }

    return null;
  }

  /// Delivers everything the reset controller wrote, banner included, and
  /// lifts the operator's holds: nothing shall be fed after the banner.
  SenderViolation? _settleAfterReset() {
    _deliver(_model.outbox.length);
    _sender
      ..resume()
      ..flowRelease();
    _paused = false;
    _flowHeld = false;
    while (_model.parseLine()) {}
    _deliver(_model.outbox.length);
    _async.flushMicrotasks();

    return _check();
  }

  void dispose() {
    unawaited(_progressSubscription?.cancel());
    unawaited(_bufferReports.close());
    _async.flushMicrotasks();
  }

  void _apply(ModelStep step) {
    switch (step.kind) {
      case StepKind.parse:
        _model.parseLine();
      case StepKind.execute:
        _model.executeBlock();
      case StepKind.deliver:
        _deliver(step.amount);
      case StepKind.freshStatus:
        final report = _model.bufferReport;
        _reportsTaken.add(report);
        _bufferReports.add(report);
        _reportStatus();
      case StepKind.staleStatus:
        _bufferReports.add(_reportsTaken[step.amount % _reportsTaken.length]);
      case StepKind.unrelatedMessage:
        _plane.inbound('<Run|Bf:0,0>');
      case StepKind.foreignCommand:
        _sendForeign();
      case StepKind.nowOrNeverCommand:
        _sendForeign(nowOrNever: true);
      case StepKind.loseReply:
        _loseReply();
      case StepKind.dwell:
        _model.dwellNext = true;
      case StepKind.endDwell:
        _model.endDwell();
      case StepKind.pause:
        _sender.pause();
        _paused = true;
      case StepKind.resume:
        _sender.resume();
        _paused = false;
      case StepKind.flowHold:
        _sender.flowHold();
        _flowHeld = true;
      case StepKind.flowRelease:
        _sender.flowRelease();
        _flowHeld = false;
      case StepKind.reset:
        _model.reset();
      case StepKind.elapse:
        if (!_case.linkLags) _forgetStatusReports();
        _async.elapse(Duration(milliseconds: step.amount));
      case StepKind.stop:
        _sender.stop();
        _stopped = true;
    }
  }

  /// Another subsystem offers a line, whether or not it fits. The message
  /// plane sends it when the controller has room.
  void _sendForeign({bool asEarlierRun = false, bool nowOrNever = false}) {
    final index = _foreignSent.length;
    _foreignSent.add(null);
    unawaited(
      _model
          .sendCommand(
            nowOrNever
                ? const HomingCommand()
                : const SystemCommand(foreignLine),
            origin: asEarlierRun ? MessageOrigin.program : MessageOrigin.system,
          )
          .then((sent) => _foreignSent[index] = sent),
    );
    _async.flushMicrotasks();
    if (_foreignSent[index] == null) _tally.held++;
  }

  /// The controller writes a status report, from which the record learns
  /// the controller is idle with its buffer empty. The report follows the
  /// replies written before it: one stream carries both, in order.
  void _reportStatus() =>
      _model.outbox.add(ModelReply.status(_model.statusReport));

  /// Drops the status reports still on their way. On a link that does not
  /// lag, a report crosses in far less time than the record's bound, so
  /// one that would arrive after time has passed never happens; a reply
  /// has no such limit, because the controller may withhold it.
  void _forgetStatusReports() =>
      _model.outbox.removeWhere((message) => message.status != null);

  /// Loses the oldest reply or parser-state report on its way from the
  /// controller. The banner is spared: a reset whose banner never arrives
  /// is the link-loss case.
  void _loseReply() {
    final lost = _model.outbox
        .where((message) => message.status == null && !message.isBanner)
        .firstOrNull;
    if (lost == null) return;
    _model.outbox.remove(lost);
    _lost++;
  }

  /// Notes each line as it reaches the controller: a waiting line of
  /// another subsystem shall see at most one line of the run go ahead.
  void _onReceive({required bool program, required bool marker}) {
    if (!program && !marker) _foreignOnWire++;
    // A line just released is on the wire before its caller hears of it.
    final waiting =
        _foreignSent.where((sent) => sent != false).length - _foreignOnWire;
    if (!program || waiting == 0) {
      _runLinesAheadOfWaiting = 0;
      return;
    }
    _runLinesAheadOfWaiting++;
    if (_runLinesAheadOfWaiting > 1) {
      _fairnessViolation ??= SenderViolation(
        SenderInvariant.runHeldOff,
        '$_runLinesAheadOfWaiting lines of the run went with $waiting '
        'lines waiting',
      );
    }
  }

  /// Hands the sender the oldest [count] replies, whoever they answer. The
  /// plane attributes each one, as it does at the command seam.
  void _deliver(int count) {
    for (var i = 0; i < count && _model.outbox.isNotEmpty; i++) {
      final reply = _model.outbox.removeFirst();
      if (reply.isBanner) _receivedAtBanner ??= _model.received.length;
      final receivedBefore = _model.received.length;
      _plane.inbound(reply.wire);
      if (reply.answersProgram) {
        _delivered++;
        if (reply.errorCode != null) {
          _atRefusal ??= (received: receivedBefore, delivered: _delivered);
        }
      }
    }
  }

  /// Lift the operator's holds and let the model run until the sender
  /// reports completion.
  SenderViolation? _drain() {
    _sender
      ..resume()
      ..flowRelease();
    _paused = false;
    _flowHeld = false;

    final roundBound = _settleRoundBound;
    var rounds = 0;
    while (true) {
      _deliver(_model.outbox.length);
      _async.flushMicrotasks();
      final violation = _check();
      if (violation != null) return violation;
      if (_done || _feedEnding != null || rounds == roundBound) break;
      _turnController();
      rounds++;
    }

    // A refusal ends the feed, and the runner then stops it.
    if (_feedEnding is ProgramLineRefused) return _stopAfterRefusal();

    final latest = _latest;
    if (!_done && _strandedWithoutMarkerRoom) return null;
    if (!_done || latest == null || !latest.isComplete) {
      return SenderViolation(
        SenderInvariant.runEnds,
        'after $rounds drain rounds the progress stream was '
        '${_done ? 'closed' : 'still open'}; last progress: $latest; '
        'the controller received ${_model.received.length} of '
        '${_case.lines.length} lines',
      );
    }

    return null;
  }

  /// Stops the feed a refusal ended, as the runner does. The runner resets
  /// the controller too; the model leaves it running, so the record's
  /// clearing of the held error after the run is played out.
  SenderViolation? _stopAfterRefusal() {
    final latest = _latest;
    if (_done || latest == null || latest.isComplete) {
      return SenderViolation(
        SenderInvariant.runEnds,
        'the feed ended with $_feedEnding, and the progress stream was '
        '${_done ? 'closed' : 'still open'}; last progress: $latest',
      );
    }
    _sender.stop();
    _stopped = true;
    _async.flushMicrotasks();

    return _check();
  }

  /// Compare what the sender did and reported with what the model saw.
  SenderViolation? _check() {
    final received = _model.received;
    final newLines = received.length - _receivedAtLastCheck;
    final firstNew = _receivedAtLastCheck;
    _receivedAtLastCheck = received.length;

    if (_model.overruns.isNotEmpty) {
      return SenderViolation(SenderInvariant.rxOverrun, _model.overruns.first);
    }
    for (var i = firstNew; i < received.length; i++) {
      if (i >= _case.lines.length || received[i] != _case.lines[i].text) {
        return SenderViolation(
          SenderInvariant.lineOrder,
          'transmission $i was "${received[i]}"',
        );
      }
    }
    final atBanner = _receivedAtBanner;
    if (atBanner != null && received.length > atBanner) {
      return SenderViolation(
        SenderInvariant.sentAfterReset,
        '${received.length - atBanner} lines arrived, starting at line '
        '$atBanner',
      );
    }
    final fairness = _fairnessViolation;
    if (fairness != null) return fairness;
    // With a reply lost, the record may hand the refusal to another line,
    // so the run's first refusal is known only for a case that lost
    // nothing.
    final atRefusal = _atRefusal;
    if (_lost == 0 &&
        atRefusal != null &&
        received.length > atRefusal.received) {
      return SenderViolation(
        SenderInvariant.sentAfterRefusal,
        '${received.length - atRefusal.received} lines arrived, starting at '
        'line ${atRefusal.received}',
      );
    }
    // A reset discards lines the sender still counts, so the model's
    // account of the run ends here. The run ends with the banner, which
    // is the execution bloc's to handle.
    if (_model.wasReset) return null;
    final acknowledged = _latest?.commandsAcknowledged ?? 0;
    if (!_stopped && acknowledged > _model.programRepliesWritten) {
      return SenderViolation(
        SenderInvariant.retiredEarly,
        'the sender counts $acknowledged lines answered, and the controller '
        'has answered ${_model.programRepliesWritten}',
      );
    }
    if (newLines > 0 && _stopped) {
      return SenderViolation(
        SenderInvariant.sentAfterStop,
        '$newLines lines arrived, starting at line $firstNew',
      );
    }
    if (newLines > 0 && (_paused || _flowHeld)) {
      return SenderViolation(
        SenderInvariant.sentWhileHeld,
        '$newLines lines arrived, starting at line $firstNew, with '
        'paused: $_paused, flow held: $_flowHeld',
      );
    }
    if (_stopped) {
      return _done
          ? null
          : const SenderViolation(
              SenderInvariant.runEnds,
              'the progress stream stayed open after stop',
            );
    }

    // A lost reply leaves the sender's account behind the model's until
    // the record proves the loss, so the exact account holds only for a
    // case that lost nothing.
    return _lost == 0 ? _checkReplyMatching() : null;
  }

  /// The sender's own account shall equal the model's: every delivered
  /// reply retired the oldest outstanding line, and nothing else did. The
  /// account ends at the first refusal, which ends the feed.
  SenderViolation? _checkReplyMatching() {
    final atRefusal = _atRefusal;
    final sent = atRefusal?.received ?? _model.received.length;
    final answered = atRefusal?.delivered ?? _delivered;
    var bytesInFlight = 0;
    for (var i = answered; i < sent; i++) {
      bytesInFlight += wireBytes(_model.received[i]);
    }
    final errors = [
      if (atRefusal != null)
        StreamingError(
          lineIndex: _case.lines[answered - 1].fileLineIndex,
          errorCode: _model.programReplyCodes[answered - 1]!,
          commandText: _case.lines[answered - 1].text,
        ),
    ];
    final expected = StreamingProgress(
      commandsSent: sent,
      commandsAcknowledged: answered,
      errors: errors,
      bytesInFlight: bytesInFlight,
      isComplete: atRefusal == null && answered == _case.lines.length,
    );
    if (atRefusal != null) {
      final ending = _feedEnding;
      final expectedEnding = ProgramLineRefused(
        lineIndex: errors.single.lineIndex,
        errorCode: errors.single.errorCode,
      );
      if (ending != null && ending != expectedEnding) {
        return SenderViolation(
          SenderInvariant.replyMatching,
          'the model expects the feed to end with $expectedEnding, and it '
          'ended with $ending',
        );
      }
    }

    final latest = _latest;
    final matches =
        latest != null &&
        latest.commandsSent == expected.commandsSent &&
        latest.commandsAcknowledged == expected.commandsAcknowledged &&
        latest.bytesInFlight == expected.bytesInFlight &&
        latest.isComplete == expected.isComplete &&
        _sameErrors(latest.errors, expected.errors);
    if (matches) return null;

    return SenderViolation(
      SenderInvariant.replyMatching,
      'after $_delivered replies the model expects $expected with errors '
      '${expected.errors}, and the sender reported $latest with errors '
      '${latest?.errors}',
    );
  }

  static bool _sameErrors(List<StreamingError> a, List<StreamingError> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }

    return true;
  }
}

/// Reduce [failing] to a smaller case for which [stillFails] holds.
///
/// Greedy delta debugging: drop the lines sent before the run, drop runs of
/// schedule steps, drop runs of program lines, shorten lines, turn error
/// replies into `ok`, and deliver one reply at a time. Every accepted change makes the case smaller, so
/// the loop ends; the result is minimal in that no single change of those
/// kinds still fails.
SenderModelCase shrinkSenderModelCase(
  SenderModelCase failing,
  bool Function(SenderModelCase candidate) stillFails,
) {
  var current = failing;
  var changed = true;

  bool accept(SenderModelCase candidate) {
    if (!stillFails(candidate)) return false;
    current = candidate;
    changed = true;

    return true;
  }

  while (changed) {
    changed = false;

    if (current.foreignBeforeRun > 0) {
      accept(current.copyWith(foreignBeforeRun: 0, foreignParsedBeforeRun: 0));
    }
    if (current.foreignParsedBeforeRun > 0) {
      accept(current.copyWith(foreignParsedBeforeRun: 0));
    }

    for (
      var chunk = max(1, current.steps.length ~/ 2);
      chunk >= 1;
      chunk ~/= 2
    ) {
      var start = 0;
      while (start < current.steps.length) {
        final end = min(start + chunk, current.steps.length);
        final kept = [
          ...current.steps.sublist(0, start),
          ...current.steps.sublist(end),
        ];
        if (!accept(current.copyWith(steps: kept))) start = end;
      }
    }

    for (
      var chunk = max(1, current.lines.length ~/ 2);
      chunk >= 1;
      chunk ~/= 2
    ) {
      var start = 0;
      while (start < current.lines.length) {
        final end = min(start + chunk, current.lines.length);
        final kept = [
          ...current.lines.sublist(0, start),
          ...current.lines.sublist(end),
        ];
        if (!accept(current.copyWith(lines: kept))) start = end;
      }
    }

    for (var i = 0; i < current.lines.length; i++) {
      final line = current.lines[i];
      for (final length in [
        SenderModelCase.minLineLength,
        line.text.length ~/ 2,
        line.text.length - 1,
      ]) {
        if (length < SenderModelCase.minLineLength ||
            length >= line.text.length) {
          continue;
        }
        final shorter = line.withText(line.text.substring(0, length));
        if (accept(
          current.copyWith(lines: _replaced(current.lines, i, shorter)),
        )) {
          break;
        }
      }
      if (current.lines[i].errorCode != null) {
        accept(
          current.copyWith(
            lines: _replaced(current.lines, i, current.lines[i].withoutError()),
          ),
        );
      }
    }

    for (var i = 0; i < current.steps.length; i++) {
      final step = current.steps[i];
      if (step.kind == StepKind.deliver && step.amount > 1) {
        accept(
          current.copyWith(
            steps: _replaced(
              current.steps,
              i,
              const ModelStep(StepKind.deliver, 1),
            ),
          ),
        );
      }
    }
  }

  return current;
}

List<T> _replaced<T>(List<T> list, int index, T value) => [
  ...list.sublist(0, index),
  value,
  ...list.sublist(index + 1),
];
