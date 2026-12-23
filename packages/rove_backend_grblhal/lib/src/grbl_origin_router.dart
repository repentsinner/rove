import 'dart:async';
import 'dart:collection';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:logging/logging.dart';

import 'outbound_line_record.dart';
import 'outbound_origin_sink.dart';

final _log = Logger('GrblOriginRouter');

/// A line sent and not yet answered.
class _SentLine {
  _SentLine(
    this.origin,
    this.bytes, {
    this.text,
    this.run,
    this.reportsParserState = false,
    this.isMarker = false,
    this.isEmptyLine = false,
    this.isJog = false,
    this.command,
  });

  final MessageOrigin origin;
  final int bytes;

  /// The line as sent, null where the sender did not record it.
  final String? text;

  /// Whether the line commands a jog.
  final bool isJog;

  /// The run a program-origin line belongs to.
  final LineRunListener? run;

  /// Whether the controller answers the line with a parser-state report
  /// before its acknowledgement.
  final bool reportsParserState;

  /// Whether the record sent the line itself, to prove lost replies.
  final bool isMarker;

  /// Whether the line is the empty line the record sends itself, to clear
  /// a held error or free the room its markers hold.
  final bool isEmptyLine;

  /// The command the line was sent for, null where the sender named none.
  final MachineCommand? command;

  /// The line's place in the order the record sent its lines.
  int sequence = 0;
}

/// A line held back until the receive buffer has room for it.
class _WaitingLine {
  _WaitingLine(this.line, this.send);

  final _SentLine line;
  final void Function() send;
  final Completer<bool> sent = Completer<bool>();

  /// Ends the wait unsent when it fires.
  late final Timer deadline;
}

/// Reconstructs LinuxCNC-style message-plane separation over grblHAL's single
/// channel (§spec:grblhal-message-routing).
///
/// grblHAL multiplexes operator input, system polls, push reports, and
/// `ok`/`error` over one stream with no sequence numbers. This router
/// attributes each reply to its originating command by ORDER: queued
/// line-commands enter a FIFO tagged with their origin, and grblHAL
/// acknowledges in send order, so each `ok`/`error` retires the queue head.
/// Real-time commands (`?`, `!`, `~`, single-byte 0x8x) bypass the queue —
/// they are unacknowledged.
///
/// The router decides the console echo and tells a run of the replies to
/// its lines. Reply DATA always feeds the UI models upstream of this
/// decision — a fresh snapshot is current regardless of who asked. So an
/// operator-typed `$pinstate` echoes its `[PINSTATE:…]` and `ok` to the
/// console *and* updates the pin model, while the identical poll updates
/// the model silently.
///
/// The queue is the one record of what the link holds unanswered
/// ([OutboundLineRecord]). A sender asks it whether its next line fits and
/// hears of its replies from it (§spec:program-execution), because a count
/// of its own that assumed it was alone on the link would claim another
/// subsystem's replies. The record owns the receive capacity too: the
/// largest availability a status report has shown on the open link.
///
/// **Admission** ([admitLine]). A line reaches the wire only when every
/// unanswered line plus that line fits in the capacity, less the room the
/// record keeps for its markers. A line that does not fit waits here, in
/// the order offered, for at most [waitDeadline].
///
/// **Turns.** While lines wait and a run feeds, the two take turns at the
/// room replies free: at most one waiting line is sent between two lines of
/// the run, and at most one line of the run between two waiting lines. The
/// side whose turn it is keeps the room until its line fits, so neither a
/// subsystem that keeps offering lines nor a run of short lines can hold
/// the other off. A run therefore waits for one waiting line at most
/// before its next line goes.
///
/// **Lost replies** ([recordStatus]). A reply that never arrives would
/// leave its line at the head of the queue for good. The record proves the
/// loss with a marker: a parser-state query of its own, whose answer is a
/// `[GC:…]` report followed at once by its acknowledgement. The controller
/// answers lines strictly in order, so when that pair arrives every earlier
/// line has been answered, and one still in the queue lost its reply.
///
/// A status report answers a request written before it arrived, so it can
/// show the buffer empty while the controller has yet to read a marker. A
/// marker the record retires is therefore remembered, with its room, until
/// an answer is taken for its own. A reply names no line, so the record
/// takes an ambiguous one for the marker's: it may underfeed the
/// controller, and never overfeeds it.
class GrblOriginRouter
    implements OutboundOriginSink, OutboundLineRecord, LinkMotionRecord {
  /// [openLinkGeneration] returns the generation of the open link, or
  /// null while the link is closed; the capacity and the pendant mode are
  /// held under it. It is a function because the connection, which owns
  /// the link, is built from this record and so does not exist yet.
  ///
  /// [lostReplyBound] and [waitDeadline] default to the bounds the link
  /// runs with. A test passes shorter ones.
  GrblOriginRouter({
    required int? Function() openLinkGeneration,
    this.lostReplyBound = defaultLostReplyBound,
    this.waitDeadline = defaultWaitDeadline,
  }) : _heldRxCapacity = LinkHeld.keyedBy(openLinkGeneration),
       _heldPlannerCapacity = LinkHeld.keyedBy(openLinkGeneration),
       _pendantMode = LinkHeld.keyedBy(openLinkGeneration);

  /// Most lines that wait for room at once. A subsystem that offers lines
  /// faster than the controller answers them has the excess refused, so a
  /// stalled controller cannot grow the waiting set without limit.
  static const int maxWaitingLines = 32;

  /// How long the record holds unanswered lines and sends none before a
  /// report of an idle controller with an empty receive buffer draws a
  /// marker. It shall exceed the time a message takes to cross the link
  /// and back, so the report reflects every line the record holds.
  static const Duration defaultLostReplyBound = Duration(seconds: 1);

  /// How long a line waits for room before it is reported unsent. The
  /// controller withholds replies through a feed hold or a tool change, and
  /// a line released after one would act long after its caller asked.
  static const Duration defaultWaitDeadline = Duration(seconds: 2);

  /// Receive capacity a run is held to until the controller reports its
  /// own: the smallest receive buffer a grblHAL build ships with.
  static const int assumedRxCapacity = 128;

  /// Most markers the record holds retired at once. With that many held,
  /// an unanswered marker is not retired and no other is drawn, so the
  /// record waits for an answer rather than hold more room than it keeps.
  static const int maxRetiredMarkers = 1;

  /// Markers the record holds at most: those retired and one unanswered.
  static const int maxHeldMarkers = maxRetiredMarkers + 1;

  /// The opening of the report that answers a parser-state query.
  static const String _parserStateReportPrefix = '[GC:';

  /// The opening of a reply that refuses a line.
  static const String _errorPrefix = 'error';

  final Duration lostReplyBound;
  final Duration waitDeadline;

  final Queue<_SentLine> _inFlight = Queue();
  final Queue<_WaitingLine> _waiting = Queue();

  /// Markers retired without a reply whose answer may still come, oldest
  /// first. Their bytes stay in [_bytesInFlight], because the controller
  /// may not have read them.
  final Queue<_SentLine> _retiredMarkers = Queue();

  int _bytesInFlight = 0;

  /// The bytes of the markers in [_bytesInFlight], retired or not.
  int _markerBytesHeld = 0;
  int _nextSequence = 0;

  /// Jog lines sent and not yet answered.
  int _unansweredJogLines = 0;

  /// Whether a jog line was accepted and no status report written since
  /// has shown the controller not jogging.
  bool _jogAwaitingRest = false;

  final StreamController<bool> _jogInMotionChanges =
      StreamController<bool>.broadcast(sync: true);

  @override
  bool get jogInMotion => _unansweredJogLines > 0 || _jogAwaitingRest;

  @override
  Stream<bool> get jogInMotionChanges => _jogInMotionChanges.stream;

  final StreamController<void> _runLinesAnswered =
      StreamController<void>.broadcast(sync: true);

  @override
  Stream<void> get runLinesAnswered => _runLinesAnswered.stream;

  /// Lines the record holds unanswered, its own markers left out. A
  /// marker whose answer was lost may stay held, which costs room and
  /// attributes nothing.
  int get unansweredLines => _inFlight.where((line) => !line.isMarker).length;

  /// The bytes of the markers the record holds, retired or not.
  int get markerBytesHeld => _markerBytesHeld;

  /// The bytes of the lines the record holds unanswered, its own markers
  /// left out.
  int get unansweredLineBytes => _bytesInFlight - _markerBytesHeld;

  @override
  int get unansweredRunLines =>
      _inFlight.where((line) => line.origin == MessageOrigin.program).length;

  /// Status reports in a row that showed the machine at rest
  /// ([_showsRest]), counted to [_reportsThatConfirmRest].
  int _reportsAtRest = 0;

  /// How many reports in a row confirm rest. The controller starts the
  /// motion it has planned in the pass that writes the first report after
  /// its last reply, so that report can show it idle with motion ahead,
  /// and the one after it cannot.
  static const int _reportsThatConfirmRest = 2;

  final StreamController<void> _restConfirmations =
      StreamController<void>.broadcast(sync: true);

  @override
  bool get restConfirmed => _reportsAtRest >= _reportsThatConfirmRest;

  @override
  Stream<void> get restConfirmations => _restConfirmations.stream;

  /// The most free planner blocks the controller has reported, held under
  /// the generation of the link that reported it (§spec:derived-state). A
  /// report taken with motion planned shows fewer, so only the largest
  /// counts, and it is the planner's capacity once the controller has
  /// reported its planner empty.
  final LinkHeld<int> _heldPlannerCapacity;

  /// Whether a report shows the machine at rest with no motion left: the
  /// controller [idle], no line unanswered, so it was written after the
  /// last reply, and the planner empty where the report says
  /// ([plannerBlocksAvailable], null when it does not).
  bool _showsRest({required bool idle, required int? plannerBlocksAvailable}) {
    if (!idle || _inFlight.isNotEmpty) return false;
    if (plannerBlocksAvailable == null) return true;
    final capacity = _heldPlannerCapacity.open;

    return capacity == null || plannerBlocksAvailable >= capacity;
  }

  /// Takes a status report into the count of reports at rest, and tells
  /// the listeners when the count confirms rest.
  void _recordRest({required bool atRest}) {
    if (!atRest) {
      _reportsAtRest = 0;

      return;
    }
    if (restConfirmed) return;
    _reportsAtRest++;
    if (restConfirmed) _restConfirmations.add(null);
  }

  /// Runs [change] on the jog facts and publishes [jogInMotion] if it
  /// changed.
  void _updateJog(void Function() change) {
    final before = jogInMotion;
    change();
    if (jogInMotion != before) _jogInMotionChanges.add(jogInMotion);
  }

  /// Takes [line] off the jog facts once it leaves the record: [executed]
  /// when the controller ran it, so the machine may still be moving.
  void _retireJog(_SentLine line, {required bool executed}) {
    if (!line.isJog) return;
    _updateJog(() {
      _unansweredJogLines--;
      if (executed) _jogAwaitingRest = true;
    });
  }

  /// The largest receive-buffer availability the controller has reported,
  /// held under the generation of the link that reported it
  /// (§spec:derived-state). A report taken with lines in the buffer shows
  /// less than the capacity, so only the largest counts.
  final LinkHeld<int> _heldRxCapacity;

  /// The capacity the open link's controller has reported, or null before
  /// its first report.
  int? get _rxCapacity => _heldRxCapacity.open;

  /// Advances whenever the queue is emptied: on a start-up banner and when
  /// the session ends. The message plane counts the banners alone, because
  /// the execution bloc ends a run differently for a restart than for a
  /// closed link.
  int _epoch = 0;

  /// The run that program-origin lines belong to as they are recorded.
  LineRunListener? _currentRun;

  /// Armed by an operator-typed `?`: echo the next status report once.
  bool _pendingStatusEcho = false;

  /// Whether the next line to take contested room is the run's.
  bool _runsTurn = false;

  /// Whether a sender closed the link behind a line that restarts the
  /// controller ([closeUntilRestart]).
  bool _closedUntilRestart = false;

  /// Whether the controller may hold the error of a refused line, which
  /// no empty line has cleared since. A `$` line clears it too, unseen
  /// here, so the record may send an empty line it did not need.
  bool _errorHeld = false;

  /// The empty line the record sent last, to clear a held error.
  _SentLine? _clearingLine;

  /// Whether the run asked for room since it was last told of a reply, and
  /// was refused.
  bool _runRefused = false;

  /// Sends the marker line, once the link is attached.
  void Function()? _sendMarker;
  int _markerBytes = 0;

  /// Sends the empty line that clears a held error or frees a retired
  /// marker's room, once the link is attached.
  void Function()? _sendEmptyLine;
  int _emptyLineBytes = 0;

  /// Runs while the queue holds a line, and sets [_overdue] when no line
  /// has been sent for [lostReplyBound].
  Timer? _overdueTimer;
  bool _overdue = false;

  /// Whether the message before this one was a parser-state report that a
  /// queued line asked for.
  bool _parserStateJustReported = false;

  /// Whether a real-time parser-state request is unanswered. Its report
  /// answers no queued line, so it proves nothing.
  bool _realtimeParserStatePending = false;

  String? _answeredLine;

  /// The text of the line the message [shouldEcho] last classified
  /// answered, null when it answered no line or the line was recorded
  /// without its text.
  String? get answeredLine => _answeredLine;

  MessageOrigin? _answeredOrigin;

  /// Who sent the line the message [shouldEcho] last classified answered,
  /// null when it answered no line.
  MessageOrigin? get answeredOrigin => _answeredOrigin;

  MachineCommand? _answeredCommand;

  /// The command the line the message [shouldEcho] last classified
  /// answered was sent for, null when it answered no line or the line's
  /// sender named none.
  MachineCommand? get answeredCommand => _answeredCommand;

  List<RecordedLine> _lostLines = const [];

  /// The lines the message [shouldEcho] last classified proved lost.
  List<RecordedLine> get lostLines => _lostLines;

  /// Whether a pendant (MPG) holds the controller's input, null until
  /// the controller reports it.
  ///
  /// grblHAL writes `MPG:` only when the mode changes and in its complete
  /// report (`report.c`, `report_realtime_status`), so the last value
  /// holds until the controller restarts. It is held under the link
  /// generation, so the next link reads none (§spec:derived-state).
  final LinkHeld<bool> _pendantMode;

  @override
  int get epoch => _epoch;

  /// Whether a pendant holds the controller's input, null until the
  /// controller reports it.
  bool? get pendantMode => _pendantMode.open;

  /// Whether a pendant holds the controller's input, so it reads none of
  /// the lines this link sends.
  bool get pendantHoldsInput => _pendantMode.open ?? false;

  /// Records the pendant mode a status report shows.
  ///
  /// grblHAL stops reading the sender's stream while a pendant holds its
  /// input, and resets that stream's read buffer when the pendant lets go
  /// (`stream.c`, `stream_mpg_enable`). Either change leaves the
  /// unanswered lines unanswered for good, so they are discarded and a
  /// new [epoch] starts, as at a restart. A first report that no pendant
  /// holds the input changes nothing.
  void recordPendantMode(bool mode) {
    final previous = _pendantMode.open;
    if (mode == previous) return;
    _pendantMode.hold(mode);
    if (previous != null || mode) _discardLines();
  }

  @override
  void closeUntilRestart() => _closedUntilRestart = true;

  @override
  void reopen() => _closedUntilRestart = false;

  @override
  void beginRun(LineRunListener run) => _currentRun = run;

  /// A run's refused line may have been the last one unanswered, so no
  /// later reply settles the error it left held.
  @override
  void endRun(LineRunListener run) {
    if (!identical(run, _currentRun)) return;
    _currentRun = null;
    _clearHeldErrorWhenIdle();
  }

  @override
  bool mayFeed(int bytes) {
    final fits = _fitsIn(_rxCapacity ?? assumedRxCapacity, bytes);
    final allowed = fits && (_waiting.isEmpty || _runsTurn);
    if (!allowed) _runRefused = true;

    return allowed;
  }

  /// Gives the record the means to send its marker line of [bytes], and
  /// the empty line of [emptyLineBytes] that clears a held error or frees
  /// a retired marker's room.
  void attachMarker({
    required int bytes,
    required void Function() send,
    required int emptyLineBytes,
    required void Function() sendEmptyLine,
  }) {
    _markerBytes = bytes;
    _sendMarker = send;
    _emptyLineBytes = emptyLineBytes;
    _sendEmptyLine = sendEmptyLine;
  }

  /// Sends the empty line that clears the error the controller holds after
  /// a refused line, when nothing else is unanswered and no run holds the
  /// link.
  ///
  /// grblHAL answers every G-code line after a refused line with the same
  /// error, unparsed, until an empty line or a `$` line reaches it
  /// (`protocol.c`, `protocol_main_loop`). Every refusal holds it, a `$`
  /// line's and a state refusal's included. A line still unanswered is
  /// answered after the error, and the next refusal or a `$` line settles
  /// it, so the record waits for that. A run executes none of its lines
  /// after its first refused one, so nothing is cleared under it unless
  /// the run asks ([clearHeldError]).
  void _clearHeldErrorWhenIdle() {
    if (!_errorHeld || _inFlight.isNotEmpty || _currentRun != null) return;
    clearHeldError();
  }

  /// The empty line goes without waiting its turn, because every line
  /// behind it would draw the held error. The refused line's reply has
  /// just freed more room than the empty line takes.
  @override
  bool clearHeldError() {
    final send = _sendEmptyLine;
    if (send == null || pendantHoldsInput || !_fits(_emptyLineBytes)) {
      return false;
    }

    return _sendEmptyLineNow(send);
  }

  /// Sends the empty line by [send]. Whatever it was sent for, it clears
  /// any error the controller holds.
  bool _sendEmptyLineNow(void Function() send) {
    final line = _SentLine(
      MessageOrigin.system,
      _emptyLineBytes,
      isEmptyLine: true,
    );
    final sent = _send(line, send);
    if (sent) {
      _errorHeld = false;
      _clearingLine = line;
    }

    return sent;
  }

  /// Tag a queued line-command (one grblHAL acknowledges with `ok`/`error`)
  /// with its [origin] and the [bytes] it takes in the receive buffer.
  /// Enqueued in send order so the head is the oldest unacknowledged command.
  @override
  void recordLine(MessageOrigin origin, {required int bytes, String? text}) =>
      _add(_SentLine(origin, bytes, text: text, run: _runOf(origin)));

  LineRunListener? _runOf(MessageOrigin origin) =>
      origin == MessageOrigin.program ? _currentRun : null;

  void _add(_SentLine line) {
    line.sequence = _nextSequence++;
    _inFlight.add(line);
    _bytesInFlight += line.bytes;
    if (line.isMarker) _markerBytesHeld += line.bytes;
    // The reports that showed rest were written before this line.
    _reportsAtRest = 0;
    if (line.isJog) _updateJog(() => _unansweredJogLines++);
    _restartOverdueWatch();
  }

  /// Takes [line] out of the record. [executed] is whether the controller
  /// ran it, which keeps a jog in motion until the machine shows rest.
  void _remove(_SentLine line, {bool executed = false}) {
    if (!_inFlight.remove(line)) return;
    _release(line);
    _retireJog(line, executed: executed);
    if (_inFlight.isEmpty) _restartOverdueWatch();
    if (line.origin == MessageOrigin.program && unansweredRunLines == 0) {
      _runLinesAnswered.add(null);
    }
  }

  /// Restarts the wait for [lostReplyBound] to pass with a line unanswered
  /// and none sent. A line just sent may not have reached the controller
  /// when it wrote the status report now arriving, so that report says
  /// nothing of it.
  void _restartOverdueWatch() {
    _overdueTimer?.cancel();
    _overdueTimer = null;
    _overdue = false;
    if (_inFlight.isNotEmpty) {
      _overdueTimer = Timer(lostReplyBound, () => _overdue = true);
    }
  }

  /// Sends a line of [bytes] by calling [send] once every unanswered line
  /// plus this one fits in the controller's receive capacity, less the
  /// room kept for markers. Completes with whether the line was sent.
  ///
  /// A line that fits with nothing waiting is sent before this returns. A
  /// line that does not fit waits behind those already waiting. It
  /// completes false, unsent, when [waitDeadline] passes, when the
  /// controller restarts, or when the session ends, and at once when
  /// [maxWaitingLines] already wait.
  ///
  /// A [LineAdmission.nowOrNever] line never waits: it is sent in this
  /// call if it fits, whatever waits, and refused otherwise.
  ///
  /// Two cases send without that fit. Before the controller reports its
  /// capacity there is nothing to measure against. And a line longer than
  /// the room left goes when the link holds nothing unanswered, because
  /// waiting frees no more room, provided it fits beside a retired marker's
  /// bytes.
  ///
  /// The line is recorded before [send] runs and taken back if [send]
  /// throws, so a reply delivered inside [send] retires the right line. An
  /// exception from [send] completes the line false.
  Future<bool> admitLine(
    MessageOrigin origin, {
    required int bytes,
    required void Function() send,
    LineAdmission admission = LineAdmission.mayWait,
    bool reportsParserState = false,
    String? text,
    bool isJog = false,
    MachineCommand? command,
  }) {
    // Every line crosses here, so no sender can send one the controller
    // will not read.
    if (pendantHoldsInput) {
      _log.info('Line refused: a pendant holds the controller input');
      return Future.value(false);
    }
    // The restart on its way empties the controller's receive buffer, so
    // it would cut this line.
    if (_closedUntilRestart) {
      _log.info('Line refused: the controller is about to restart');
      return Future.value(false);
    }
    final line = _SentLine(
      origin,
      bytes,
      text: text,
      run: _runOf(origin),
      reportsParserState: reportsParserState,
      isJog: isJog,
      command: command,
    );
    final ahead = admission == LineAdmission.nowOrNever || _waiting.isEmpty;
    if (ahead && _fits(bytes)) {
      final sent = _send(line, send);
      // A line of the feeding run that goes while lines wait has used the
      // run's turn.
      final run = line.run;
      if (sent &&
          _waiting.isNotEmpty &&
          run != null &&
          identical(run, _currentRun)) {
        _runsTurn = false;
      }

      return Future.value(sent);
    }
    if (admission == LineAdmission.nowOrNever) return Future.value(false);
    if (_waiting.length >= maxWaitingLines) {
      _log.warning('Line refused: waiting set full');

      return Future.value(false);
    }
    final waiting = _WaitingLine(line, send);
    waiting.deadline = Timer(waitDeadline, () => _expire(waiting));
    _waiting.add(waiting);

    return waiting.sent.future;
  }

  bool _fits(int bytes) {
    final capacity = _rxCapacity;

    return capacity == null || _fitsIn(capacity, bytes);
  }

  /// Whether a line of [bytes] fits in [capacity] beside the lines the
  /// record holds and the room it keeps for its markers.
  ///
  /// The room kept takes every marker the record may hold, so a marker
  /// drawn when lines fill the rest still fits. A line longer than what is
  /// left goes when the queue is empty: waiting frees no more room, and the
  /// controller reads the line out of its buffer as it arrives. A retired
  /// marker held then may still be unread, so the line goes only when it
  /// fits beside the marker's bytes.
  bool _fitsIn(int capacity, int bytes) => _inFlight.isEmpty
      ? _markerBytesHeld == 0 || _markerBytesHeld + bytes <= capacity
      : _bytesInFlight - _markerBytesHeld + bytes + _markerRoom <= capacity;

  /// The room kept for markers, none until the record can send them.
  int get _markerRoom =>
      _sendMarker == null ? 0 : maxHeldMarkers * _markerBytes;

  /// Frees the room [line] held.
  void _release(_SentLine line) {
    _bytesInFlight -= line.bytes;
    if (line.isMarker) _markerBytesHeld -= line.bytes;
  }

  /// Records [line], sends it, and takes the record back if the send
  /// fails. Returns whether it was sent.
  bool _send(_SentLine line, void Function() send) {
    _add(line);
    var sent = false;
    try {
      send();
      sent = true;
    } on Exception catch (error) {
      _log.severe('Line not sent', error);
    } finally {
      if (!sent) _remove(line);
    }

    return sent;
  }

  /// Sends the oldest waiting line if it fits, and reports the outcome to
  /// its caller. Returns whether a line left the waiting set.
  bool _releaseOne() {
    if (_waiting.isEmpty || !_fits(_waiting.first.line.bytes)) return false;
    final waiting = _waiting.removeFirst();
    waiting.deadline.cancel();
    var sent = false;
    try {
      sent = _send(waiting.line, waiting.send);
    } finally {
      waiting.sent.complete(sent);
    }

    return true;
  }

  /// Hands freed room to the waiting lines and the run in turn, until
  /// neither can use it.
  void _shareRoom() {
    // The run holds its turn only when it asked for room and was refused:
    // a run that is paused or finished claims nothing.
    while (!(_runsTurn && _runRefused) && _releaseOne()) {
      _runsTurn = true;
      _runRefused = false;
      _currentRun?.onRoomFreed();
    }
  }

  /// Tells the feeding run that room was freed by something other than a
  /// reply to its own line, then shares what is left.
  void _tellRunOfRoom() {
    _runRefused = false;
    try {
      _currentRun?.onRoomFreed();
    } finally {
      _shareRoom();
    }
  }

  void _expire(_WaitingLine waiting) {
    if (!_waiting.remove(waiting)) return;
    _log.warning('Line not sent: no room before the deadline');
    waiting.sent.complete(false);
    // The line behind it may fit where it did not.
    _shareRoom();
  }

  /// Record an operator-typed real-time status query (`?`). It takes no queue
  /// slot (unacknowledged); instead it arms a one-shot flag so the NEXT status
  /// report echoes to the console once. Status snapshots are interchangeable,
  /// so echoing whichever report arrives next is correct.
  void recordOperatorStatusQuery() => _pendingStatusEcho = true;

  /// Records a real-time parser-state request. The next parser-state
  /// report answers it and no queued line.
  void recordRealtimeParserStateRequest() => _realtimeParserStatePending = true;

  /// Takes what a status report shows: whether the controller is [idle],
  /// and the bytes free in its receive buffer, null when the report
  /// carries no buffer field.
  ///
  /// The largest [rxBytesAvailable] seen is the capacity. A larger one
  /// sends the waiting lines it admits.
  ///
  /// The report also triggers the marker. When the controller is idle with
  /// its receive buffer entirely free, it has read every line, so a line
  /// still unanswered [lostReplyBound] after the last line was sent is
  /// being executed or has lost its reply. A status report cannot tell
  /// which: the controller reports idle through a dwell while it withholds
  /// that line's reply. The marker can, because its answer comes only after
  /// the line before it is answered. The report may predate lines still
  /// unread, so it does not show the buffer empty, and the marker is sent
  /// only when it fits.
  ///
  /// One marker is outstanding at a time. A marker the controller has not
  /// read keeps the buffer short of empty, so none follows it. A marker
  /// still unanswered when the buffer shows empty again a bound later is
  /// retired, so the next one can go. The report may predate the marker on
  /// a slow link, so the retired marker is remembered with its room until
  /// an answer is taken for its own. With [maxRetiredMarkers] retired, the
  /// unanswered marker stays and none follows it.
  ///
  /// The marker is drawn only when it fits beside everything the record
  /// holds, retired markers included, and otherwise at a later report. The
  /// room the record keeps for markers makes it fit whenever the lines it
  /// holds were sent against that room.
  ///
  /// With a retired marker held and no line but markers in flight, the
  /// markers' bytes can leave a waiting line no room, and no reply may be
  /// on its way. A report of an idle controller with its buffer empty then
  /// sends an empty line instead ([_sendEmptyLineForRoom]), whose reply frees a
  /// marker or the empty line in order.
  ///
  /// A report that shows the controller not [jogging] ends a jog whose line
  /// was answered before the report was written: the machine is at rest
  /// after it ([jogInMotion]). A report that shows it [idle] with no line
  /// unanswered, and its planner empty where [plannerBlocksAvailable]
  /// says, counts towards the machine at rest ([restConfirmed]).
  void recordStatus({
    required bool idle,
    required bool jogging,
    required int? rxBytesAvailable,
    int? plannerBlocksAvailable,
  }) {
    if (!jogging && _jogAwaitingRest) {
      _updateJog(() => _jogAwaitingRest = false);
    }
    if (plannerBlocksAvailable != null) {
      final known = _heldPlannerCapacity.open;
      if (known == null || plannerBlocksAvailable > known) {
        _heldPlannerCapacity.hold(plannerBlocksAvailable);
      }
    }
    _recordRest(
      atRest: _showsRest(
        idle: idle,
        plannerBlocksAvailable: plannerBlocksAvailable,
      ),
    );
    if (rxBytesAvailable == null) return;
    final known = _rxCapacity;
    if (known == null || rxBytesAvailable > known) {
      _heldRxCapacity.hold(rxBytesAvailable);
      _shareRoom();
    }
    final send = _sendMarker;
    // A first report has nothing to be measured against, so it cannot
    // show the buffer empty.
    final bufferEmpty = known != null && rxBytesAvailable >= known;
    if (!idle || !bufferEmpty) return;
    // A marker or an empty line is a line, which the restart on its way
    // would cut.
    if (_closedUntilRestart) return;
    _sendEmptyLineForRoom();
    if (send == null || !_overdue) return;
    final stale = _inFlight.where((line) => line.isMarker).toList();
    if (stale.isNotEmpty) {
      if (_retiredMarkers.length + stale.length > maxRetiredMarkers) return;
      stale.forEach(_inFlight.remove);
      _retiredMarkers.addAll(stale);
      if (_inFlight.isEmpty) _restartOverdueWatch();
      _log.warning('Markers retired without a reply: ${stale.length}');
      // With the queue empty, a line longer than the room left may go
      // beside the retired marker.
      _tellRunOfRoom();
      // Lines may have gone, so this report no longer shows the buffer as
      // it is. A later one draws the next marker.
      return;
    }
    final capacity = _rxCapacity;
    if (_inFlight.isEmpty ||
        capacity == null ||
        _bytesInFlight + _markerBytes > capacity) {
      return;
    }
    // Sending it restarts the wait, so the next marker waits out the bound
    // again, whatever becomes of this one.
    _send(
      _SentLine(
        MessageOrigin.system,
        _markerBytes,
        reportsParserState: true,
        isMarker: true,
      ),
      send,
    );
  }

  /// Sends an empty line when a line waits for room or the run was refused
  /// it, a retired marker is held, the record holds no line but its own,
  /// fewer empty lines than markers are in flight, and the empty line fits
  /// beside everything held. [recordStatus] calls it only at a report of
  /// an idle controller with its buffer empty, where grblHAL answers it
  /// without delay: a hold, a program pause, a tool change and executing
  /// motion all delay its reply.
  ///
  /// A marker would not free the room: its answer is taken for an older
  /// marker's, and it holds the room in turn. An empty line's reply is a
  /// lone acknowledgement, taken for the oldest retired marker's if that
  /// marker was sent first, and otherwise for the queue head's: an
  /// unanswered marker, or the empty line itself once the markers' own
  /// answers have come. One empty line per marker frees them all. A later
  /// marker's answer retires an empty line whose reply was taken for a
  /// marker's, and the line goes. The empty lines fit beside the markers,
  /// because no other line is in flight.
  ///
  /// The empty line is one line feed on the wire, which grblHAL's line loop
  /// reads as one line. An empty line sent to clear a held error frees a
  /// marker in the same way.
  void _sendEmptyLineForRoom() {
    final sendEmptyLine = _sendEmptyLine;
    final capacity = _rxCapacity;
    if (sendEmptyLine == null ||
        capacity == null ||
        _retiredMarkers.isEmpty ||
        !(_runRefused || _waiting.isNotEmpty) ||
        _inFlight.any((line) => !line.isMarker && !line.isEmptyLine) ||
        _inFlight.where((line) => line.isEmptyLine).length >=
            _retiredMarkers.length +
                _inFlight.where((line) => line.isMarker).length ||
        _bytesInFlight + _emptyLineBytes > capacity) {
      return;
    }
    _sendEmptyLineNow(sendEmptyLine);
  }

  /// Classify [message] by form and decide whether it echoes to the operator
  /// console. Mutates queue state: an `ok`/`error` retires the head and is
  /// handed to the run that sent the line; a status report consumes the
  /// one-shot echo flag.
  bool shouldEcho(GrblStringMessage message) {
    final answersParserStateQuery = _parserStateJustReported;
    _parserStateJustReported = false;
    _answeredLine = null;
    _answeredOrigin = null;
    _answeredCommand = null;
    _lostLines = const [];

    if (message.isStatusReport) {
      final echo = _pendingStatusEcho;
      _pendingStatusEcho = false;
      return echo;
    }
    if (message.isAcknowledgement) {
      // A parser-state query never draws an error, so an error is a line's.
      final refused = message.content.startsWith(_errorPrefix);
      if (answersParserStateQuery && !refused) {
        if (_answerRetiredMarker(_oldestParserStateQuery)) return false;
        _retireLostLines(_linesAheadOfParserStateQuery());
      } else if (!refused && _answerRetiredMarker(_inFlight.firstOrNull)) {
        // A lone acknowledgement may be a retired marker's whose report
        // was lost or taken by a real-time request.
        return false;
      }
      // A reply with nothing in flight answers no recorded line. It stays
      // off the console, as system traffic does.
      if (_inFlight.isEmpty) return false;
      final line = _inFlight.first;
      // A refused line moved nothing.
      _remove(line, executed: !refused);
      // An empty line still unanswered behind the refused line clears the
      // error it leaves. The run is told after, and may clear it itself.
      if (refused) _errorHeld = !_inFlight.contains(_clearingLine);
      _answeredLine = line.text;
      _answeredOrigin = line.origin;
      _answeredCommand = line.command;
      _runRefused = false;
      try {
        // The queue is settled before a run is told: it may send its next
        // line from inside the call.
        line.run?.onLineAnswered(message.content);
        if (!identical(line.run, _currentRun)) _currentRun?.onRoomFreed();
      } finally {
        // Ahead of the waiting lines, which the held error would refuse.
        if (refused) _clearHeldErrorWhenIdle();
        _shareRoom();
      }
      return line.origin == MessageOrigin.operator;
    }
    if (message.content.startsWith(_parserStateReportPrefix)) {
      if (_realtimeParserStatePending) {
        _realtimeParserStatePending = false;
      } else {
        _parserStateJustReported = true;
      }
    }
    // A parser-state report that may be a retired marker's stays off the
    // console.
    if (message.content.startsWith(_parserStateReportPrefix) &&
        _retiredMarkerIsAhead(_oldestParserStateQuery)) {
      return false;
    }
    // Push reports (`[…]`), welcome banners, and other unsolicited lines echo
    // when the in-flight command is operator-origin, or when nothing is in
    // flight — a spontaneous controller message the operator should see.
    return _inFlight.isEmpty ||
        _inFlight.first.origin == MessageOrigin.operator;
  }

  /// The lines ahead of the oldest parser-state query in the queue, none
  /// when the queue holds no such query. A parser-state report and
  /// acknowledgement that arrive together answer that query or a later
  /// one, so those lines were answered and the replies never came.
  ///
  /// The oldest query is the latest the report can answer, whichever query
  /// drew it, so no line still to be answered is among them.
  List<_SentLine> _linesAheadOfParserStateQuery() {
    final ahead = _inFlight
        .takeWhile((line) => !line.reportsParserState)
        .toList();

    return ahead.length == _inFlight.length ? const [] : ahead;
  }

  /// The oldest parser-state query in the queue, null when it holds none.
  _SentLine? get _oldestParserStateQuery =>
      _inFlight.where((line) => line.reportsParserState).firstOrNull;

  /// Whether the oldest retired marker went before [line], or there is no
  /// [line]: a reply that [line] could own may then be the marker's.
  bool _retiredMarkerIsAhead(_SentLine? line) =>
      _retiredMarkers.isNotEmpty &&
      (line == null || _retiredMarkers.first.sequence < line.sequence);

  /// Takes a reply for the oldest retired marker's when that marker went
  /// before [line], the line the reply would otherwise answer, or [line]
  /// is null. Returns whether it did.
  ///
  /// The reply belongs to that marker or a later line. Taking it for the
  /// marker's keeps the later line in the record, so the record may
  /// underfeed and never overfeeds. The lines sent before the marker were
  /// answered, and those still in the queue lost their replies. A line sent
  /// after it may still be unread, and is kept.
  bool _answerRetiredMarker(_SentLine? line) {
    if (!_retiredMarkerIsAhead(line)) return false;
    final marker = _retiredMarkers.removeFirst();
    _release(marker);
    _retireLostLines(
      _inFlight.takeWhile((line) => line.sequence < marker.sequence).toList(),
    );
    _tellRunOfRoom();

    return true;
  }

  /// Retires [lost], lines whose replies never came, though the controller
  /// answered a later line. It executed them, and their runs are told so
  /// they go on without them.
  void _retireLostLines(List<_SentLine> lost) {
    if (lost.isEmpty) return;
    for (final line in lost) {
      _remove(line, executed: true);
    }
    _restartOverdueWatch();
    _lostLines = [
      for (final line in lost) RecordedLine(line.text ?? '', line.origin),
    ];
    _log.warning('Lines retired without a reply: ${lost.length}');
    for (final line in lost) {
      line.run?.onLineLost();
    }
  }

  /// Records that the controller printed its start-up banner. It cleared
  /// its line buffer, so everything in flight is discarded, and the lines
  /// waiting were meant for the controller as it was, so they are dropped.
  /// The link stays open, so its capacity stands.
  void recordControllerStart() {
    _pendantMode.forget();
    _discardLines();
  }

  /// Ends the session: discards every line as [recordControllerStart]
  /// does. What the controller reported is keyed by the link, so nothing
  /// of it is cleared here.
  void reset() => _discardLines();

  /// Discards all in-flight attribution, whose replies will never arrive,
  /// drops the waiting lines unsent, and disarms the one-shot flags. Starts
  /// a new [epoch], which stops a run that was feeding.
  void _discardLines() {
    final heldRunLines = unansweredRunLines > 0;
    _inFlight.clear();
    _retiredMarkers.clear();
    _bytesInFlight = 0;
    _markerBytesHeld = 0;
    if (heldRunLines) _runLinesAnswered.add(null);
    // A report from before a restart shows nothing of the controller
    // since, and a closed link shows nothing more.
    _reportsAtRest = 0;
    // A restart stops the machine, and a closed link shows nothing more.
    _updateJog(() {
      _unansweredJogLines = 0;
      _jogAwaitingRest = false;
    });
    _restartOverdueWatch();
    _epoch++;
    // The restart a sender closed the link for has come, or the link it
    // closed is gone.
    _closedUntilRestart = false;
    // A restart clears the held error, and the next link holds its own.
    _errorHeld = false;
    _pendingStatusEcho = false;
    _parserStateJustReported = false;
    _realtimeParserStatePending = false;
    _answeredLine = null;
    _runRefused = false;
    final dropped = _waiting.toList();
    _waiting.clear();
    for (final waiting in dropped) {
      waiting.deadline.cancel();
      waiting.sent.complete(false);
    }
  }
}
