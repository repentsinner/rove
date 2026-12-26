import 'dart:async';
import 'dart:collection';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:logging/logging.dart';

import 'grbl_protocol_service.dart';
import 'outbound_line_record.dart';

final _log = Logger('CheckModeStreamingService');

/// Infrastructure implementation of [CheckModeValidationService].
///
/// Uses character-counting flow control to stream commands through
/// check mode, collecting per-line parse results.
///
/// The lines share the link with every other subsystem's, so the feed
/// reads the seam's record of outbound lines ([OutboundLineRecord]) as the
/// program sender does: the record says whether the next line may go,
/// a result is taken only from a reply to a line this validation sent, and
/// the feed ends when the record starts a new epoch.
///
/// A validation is keyed by the record's epoch when it starts
/// (§spec:memoized-derivations). A new epoch means the controller
/// restarted or the link closed, which leaves check mode, so the
/// validation ends without a report and sends no exit toggle: a toggle
/// then would put the controller into check mode.
///
/// Leaving check mode resets the controller, and a reset puts its parser
/// back in its default modal state. The program was checked in the modal
/// state the controller had, and a run streams it in whatever the
/// controller has then, so the validation reads the parser state before it
/// enters check mode and, after the reset it made, sends back every group
/// a plain word sets. A restart it did not make is the operator's or the
/// link's, and what it reset stays reset.
///
/// Left as the reset leaves them: the motion mode, the spindle, coolant and
/// program flow, which belong to a run; cutter compensation, which takes a
/// lead-in move; a tool length offset, which takes an H word or an offset
/// value; and scaling, which takes its factors.
class CheckModeStreamingService implements CheckModeValidationService {
  /// The reply the controller gives a line that passes.
  static const String _ok = 'ok';

  /// The feedback message grblHAL writes when `$C` turns check mode on.
  static const String _enabledMessage = '[MSG:Enabled]';

  /// How long the controller has to toggle check mode, and to answer the
  /// parser-state query.
  static const Duration _toggleTimeout = Duration(seconds: 5);

  /// The parser-state report's prefix, and the words in it that leaving
  /// check mode resets and the validation puts back: the work coordinate
  /// system (G54 to G59.3), the lathe diameter mode (G7, G8), the plane
  /// (G17 to G19), the units (G20, G21), the distance mode (G90, G91), the
  /// feed mode (G93 to G95) and the canned-cycle retract mode (G98, G99).
  static const String _parserStatePrefix = '[GC:';
  static final RegExp _keptModalWord = RegExp(
    r'^G(5[4-9](\.[1-3])?|[78]|1[7-9]|2[01]|9[01]|9[3-5]|9[89])$',
  );

  final CommunicationRepository _communicationRepository;
  final Stream<ControllerMessage> _messageStream;
  final OutboundLineRecord _lineRecord;

  /// The validation in progress, null when none is.
  _Validation? _validation;

  CheckModeStreamingService({
    required CommunicationRepository communicationRepository,
    required Stream<ControllerMessage> messageStream,
    required OutboundLineRecord lineRecord,
  }) : _communicationRepository = communicationRepository,
       _messageStream = messageStream,
       _lineRecord = lineRecord;

  /// A validation in progress is ended first, as [cancel] ends it, and this
  /// one starts once the controller has left check mode.
  @override
  Future<CheckModeReport> validate(List<String> commands) async {
    final previous = _validation;
    final validation = _Validation();
    _validation = validation;
    StreamSubscription<ControllerMessage>? restarts;

    try {
      if (previous != null) {
        previous.abandon('superseded');
        await previous.ended.future;
      }
      if (validation.abandonedFor case final reason?) {
        throw CheckModeValidationAbandoned(reason);
      }
      final epoch = _lineRecord.epoch;
      // The record counts the restart before any listener hears of the
      // message that announced it.
      restarts = _messageStream.listen((_) {
        if (_lineRecord.epoch != epoch) {
          validation.abandon('the controller restarted');
        }
      });
      final keptModes = await validation.unlessAbandoned(_readKeptModes);
      // A validation abandoned before its toggle goes out has nothing to
      // leave, and a toggle sent for it would enter check mode.
      final toggled = validation.abandonedFor == null;
      await validation.unlessAbandoned(_enterCheckMode);
      final results = validation.abandonedFor == null
          ? await _streamCommands(commands, validation, epoch)
          : const <CheckModeLineResult>[];
      // Leaving check mode restarts the controller, which is no reason to
      // abandon what it answered.
      await restarts.cancel();
      if (toggled && _lineRecord.epoch == epoch) {
        await _exitCheckMode();
        if (keptModes != null) _restoreModes(keptModes);
      }
      if (validation.abandonedFor case final reason?) {
        throw CheckModeValidationAbandoned(reason);
      }

      return CheckModeReport(results: results);
    } finally {
      await restarts?.cancel();
      if (identical(_validation, validation)) _validation = null;
      validation.ended.complete();
    }
  }

  @override
  Future<void> cancel() async {
    final validation = _validation;
    if (validation == null) return;
    validation.abandon('cancelled');
    await validation.ended.future;
  }

  /// The words of the controller's parser state that the validation puts
  /// back, or null when it did not report one in time.
  Future<String?> _readKeptModes() async {
    String? report;
    final answered = await _sendAwaiting(const ParserStateRequestCommand(), [
      (msg) {
        if (!msg.content.startsWith(_parserStatePrefix)) return false;
        report = msg.content;

        return true;
      },
      (msg) => msg.type == ControllerMessageType.acknowledgment,
    ]);
    final words = report
        ?.substring(_parserStatePrefix.length)
        .replaceAll(']', '')
        .split(' ')
        .where(_keptModalWord.hasMatch);
    if (!answered || words == null || words.isEmpty) {
      _log.warning(
        'Parser state not read: the modal state stays as leaving check '
        'mode resets it',
      );

      return null;
    }

    return words.join(' ');
  }

  /// Sends [modes] back after the reset that left check mode. The
  /// controller answers lines in order, so a line sent after this one is
  /// parsed in them, and the reply is not awaited.
  void _restoreModes(String modes) {
    _log.info('Restoring the modal state check mode reset (modes: $modes)');
    unawaited(_communicationRepository.sendCommand(SystemCommand(modes)));
  }

  /// Toggle check mode on and wait for `[MSG:Enabled]` and the toggle's
  /// `ok`.
  Future<void> _enterCheckMode() async {
    _log.info('Entering check mode');

    final entered = await _sendAwaiting(const CheckModeToggleCommand(), [
      (msg) => msg.content == _enabledMessage,
      (msg) => msg.type == ControllerMessageType.acknowledgment,
    ]);
    if (!entered) {
      throw TimeoutException(
        'Timed out waiting for check mode $_enabledMessage and ok',
      );
    }

    _log.info('Check mode enabled');
  }

  /// Send [command] and wait until a message has met each of
  /// [conditions]. [afterSend] runs in the call that sends, before any
  /// other line can follow [command] onto the wire, and [ifUnsent] runs
  /// if the link then reports that it did not send [command].
  ///
  /// The conditions are met in any order: grblHAL writes a toggle's
  /// feedback message and a query's report before the reply, and a reset
  /// after both. Returns false when [_toggleTimeout] passes first.
  Future<bool> _sendAwaiting(
    MachineCommand command,
    List<bool Function(ControllerMessage msg)> conditions, {
    void Function()? afterSend,
    void Function()? ifUnsent,
  }) async {
    final unmet = [...conditions];
    final completer = Completer<void>();

    final sub = _messageStream.listen((msg) {
      unmet.removeWhere((condition) => condition(msg));
      if (unmet.isEmpty && !completer.isCompleted) completer.complete();
    });

    final sent = _communicationRepository.sendCommand(command);
    afterSend?.call();
    unawaited(
      sent.then((wasSent) {
        if (!wasSent) ifUnsent?.call();
      }),
    );

    try {
      await completer.future.timeout(_toggleTimeout);

      return true;
    } on TimeoutException {
      return false;
    } finally {
      await sub.cancel();
    }
  }

  /// Stream commands using character-counting flow control. Ends with the
  /// results so far when [validation] is abandoned.
  ///
  /// grblHAL holds a refused line's error and refuses every later G-code
  /// line with it, unparsed, until an empty line arrives
  /// (§spec:grblhal-message-routing). After each refusal the record sends
  /// that empty line, and the lines sent behind the refused one are sent
  /// again after it, so each line gets a verdict of its own.
  Future<List<CheckModeLineResult>> _streamCommands(
    List<String> commands,
    _Validation validation,
    int epoch,
  ) async {
    if (commands.isEmpty) return [];

    final results = <CheckModeLineResult>[];
    // Counted once: the gate asks about a line again after every reply
    // until the line fits.
    final wireBytes = [
      for (final command in commands)
        GrblProtocolService.wireByteCount(command),
    ];
    final pendingLineIndices = Queue<int>();
    var sendIndex = 0;
    var finished = false;
    final completer = Completer<List<CheckModeLineResult>>();

    /// Ends the feed with the results so far.
    void finish() {
      finished = true;
      if (!completer.isCompleted) completer.complete(results);
    }

    // Replies still to come to lines sent before the held error was
    // cleared, which carry that error and say nothing of their lines.
    var heldReplies = 0;

    // The validation cannot go on past a line the controller never saw:
    // it ends with the results so far.
    void onSendRefused(int lineIndex) {
      if (finished) return;
      _log.severe('Check mode ended: line $lineIndex was not sent');
      finish();
    }

    void sendAvailable() {
      // A new epoch means the controller restarted or the link closed: it
      // no longer holds what was fed, and the record reads as empty.
      if (finished || _lineRecord.epoch != epoch) return;
      while (sendIndex < commands.length) {
        final command = commands[sendIndex];
        final bytes = wireBytes[sendIndex];

        if (!_lineRecord.mayFeed(bytes)) break;

        final lineIndex = sendIndex;
        pendingLineIndices.add(lineIndex);
        sendIndex++;
        unawaited(
          _communicationRepository
              .sendCommand(
                SystemCommand(command),
                origin: MessageOrigin.program,
              )
              .then((sent) {
                if (!sent) onSendRefused(lineIndex);
              }),
        );
      }
    }

    void onLineAnswered(String reply) {
      if (finished) return;
      if (heldReplies > 0) {
        heldReplies--;
        sendAvailable();
        return;
      }
      if (pendingLineIndices.isEmpty) return;

      final lineIndex = pendingLineIndices.removeFirst();
      final errorCode = _parseErrorCode(reply);
      results.add(
        errorCode == null
            ? CheckModeLineResult(lineIndex: lineIndex, ok: true)
            : CheckModeLineResult(
                lineIndex: lineIndex,
                ok: false,
                errorCode: errorCode,
              ),
      );

      if (results.length >= commands.length) {
        finish();
        return;
      }

      if (errorCode != null) {
        if (!_lineRecord.clearHeldError()) {
          // Every later line would inherit this one's error.
          _log.severe('Check mode ended: the held error was not cleared');
          finish();
          return;
        }
        heldReplies = pendingLineIndices.length;
        pendingLineIndices.clear();
        sendIndex = lineIndex + 1;
      }

      sendAvailable();
    }

    final run = LineRunCallbacks(
      lineAnswered: onLineAnswered,
      roomFreed: sendAvailable,
      // The controller checked the line; its verdict is unknown, and the
      // line counts as passed so the validation goes on.
      lineLost: () => onLineAnswered(_ok),
    );
    _lineRecord.beginRun(run);
    unawaited(validation.abandoned.future.then((_) => finish()));

    // Kick off initial send burst
    sendAvailable();

    try {
      return await completer.future.timeout(
        Duration(seconds: 30 + commands.length ~/ 100),
        onTimeout: () {
          _log.severe(
            'Check mode streaming timed out at '
            '${results.length}/${commands.length}',
          );
          return results;
        },
      );
    } finally {
      // A reply to a line of the validation still reaches the listener.
      finished = true;
      _lineRecord.endRun(run);
    }
  }

  /// Toggle check mode off and wait for the welcome banner of the soft
  /// reset that leaving check mode performs.
  ///
  /// The banner alone shows the restart. The reset can cut the
  /// controller's own `[MSG:Disabled]` short, and a wait for it would
  /// leave the controller in its power-on modal state, with the link open
  /// to every sender, until the wait timed out.
  ///
  /// The reset empties the controller's receive buffer. A line another
  /// subsystem sent behind the toggle would be cut, and the controller
  /// would answer what was left of it with an error after its banner. So
  /// the link is closed behind the toggle until the banner arrives
  /// (§spec:backend-seam).
  Future<void> _exitCheckMode() async {
    _log.info('Exiting check mode');

    final exited = await _sendAwaiting(
      const CheckModeToggleCommand(),
      [(msg) => msg.type == ControllerMessageType.welcome],
      afterSend: _lineRecord.closeUntilRestart,
      // A toggle that never reached the controller restarts nothing.
      ifUnsent: _lineRecord.reopen,
    );
    if (!exited) {
      _log.warning(
        'Timed out waiting for the welcome banner after check mode exit',
      );
      // No restart came to open the link again.
      _lineRecord.reopen();
    }

    _log.info('Check mode exited');
  }

  /// The numeric code of an `error:N` reply, -1 when it carries none, and
  /// null for `ok`.
  int? _parseErrorCode(String reply) {
    if (!reply.startsWith('error:')) return null;
    final match = RegExp(r'error:(\d+)').firstMatch(reply);

    return match == null ? -1 : int.parse(match.group(1)!);
  }
}

/// A validation in progress.
class _Validation {
  /// Completes when the validation is cancelled or its controller restarts.
  final Completer<void> abandoned = Completer<void>();

  /// Completes once [CheckModeStreamingService.validate] has returned.
  final Completer<void> ended = Completer<void>();

  /// Why the validation was abandoned, null while it was not.
  String? abandonedFor;

  void abandon(String reason) {
    if (abandonedFor != null) return;
    abandonedFor = reason;
    abandoned.complete();
  }

  /// What [step] returns, or null as soon as the validation is abandoned.
  /// A validation already abandoned does not start [step].
  Future<T?> unlessAbandoned<T>(Future<T> Function() step) {
    if (abandonedFor != null) return Future.value();
    final started = step()..ignore();

    return Future.any<T?>([started, abandoned.future.then((_) => null)]);
  }
}
