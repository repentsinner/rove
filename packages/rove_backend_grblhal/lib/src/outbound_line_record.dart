/// Receives what the link's record of outbound lines learns about one
/// run's lines (§spec:program-execution).
///
/// The record calls these in the call stack that handles the controller's
/// message, so a run hears of its replies in the order the controller
/// wrote them, with nothing queued in between.
abstract interface class LineRunListener {
  /// Handles the controller's [reply] (`ok` or `error:N`) to the oldest
  /// unanswered line of this run.
  void onLineAnswered(String reply);

  /// Handles a reply to a line that is not this run's. The reply freed the
  /// bytes that line held, which may admit this run's next line.
  void onRoomFreed();

  /// Handles the loss of the reply to the oldest unanswered line of this
  /// run. The controller executed the line, so the run retires it and goes
  /// on, and does not send it again.
  void onLineLost();
}

/// A [LineRunListener] made of two callbacks. Each run makes its own, so
/// a reply to a line of an earlier run never reaches a later one.
class LineRunCallbacks implements LineRunListener {
  LineRunCallbacks({
    required this.lineAnswered,
    required this.roomFreed,
    required this.lineLost,
  });

  final void Function(String reply) lineAnswered;
  final void Function() roomFreed;
  final void Function() lineLost;

  @override
  void onLineAnswered(String reply) => lineAnswered(reply);

  @override
  void onRoomFreed() => roomFreed();

  @override
  void onLineLost() => lineLost();
}

/// The seam's one record of the lines sent and not yet answered, as a
/// sender that feeds a run reads it (§spec:program-execution).
///
/// Every subsystem's lines share one receive buffer and one stream of
/// replies that name no line. A sender that kept its own count would fill
/// space another subsystem's line holds and claim replies that are not
/// its own. The grblHAL origin router implements this; a sender depends on
/// the abstraction.
abstract interface class OutboundLineRecord {
  /// Whether a run may send a line of [bytes] now, which is when both of
  /// these hold:
  ///
  /// - the line fits: either no line is unanswered, or every unanswered
  ///   line on the link plus this one fits in the controller's receive
  ///   capacity; and
  /// - no other subsystem's waiting line is due the room first.
  ///
  /// A line longer than the capacity therefore goes alone.
  ///
  /// The record owns the capacity, so a sender holds no copy of it that
  /// could differ. The count is an upper bound on what the controller
  /// holds: it frees a line's bytes when it parses the line, before its
  /// reply arrives. A refusal tells the record the run wants room, which
  /// keeps the run's turn at the room the next reply frees.
  bool mayFeed(int bytes);

  /// Counts the times the record was emptied because its lines will never
  /// be answered: the controller printed its start-up banner, or the link
  /// closed.
  ///
  /// A sender reads it when its run starts and before every send. A later
  /// value means the controller no longer holds what the run fed, so
  /// feeding more would run the middle of a program on a fresh controller.
  int get epoch;

  /// Starts a run: every program-origin line recorded from here on belongs
  /// to [run], until another run starts.
  ///
  /// A reply to a line of an earlier run goes to that run's listener, so a
  /// run that starts while an earlier one's replies are on their way does
  /// not take them for its own.
  void beginRun(LineRunListener run);

  /// Ends [run], when it is the run lines are recorded for. A reply to one
  /// of its lines still reaches it.
  ///
  /// While a run holds the link, an error reply leaves the controller's
  /// held error standing, so the run executes none of its later lines
  /// (§spec:grblhal-message-routing).
  void endRun(LineRunListener run);

  /// Closes the link to further text lines until the controller prints
  /// its next start-up banner, or [reopen] is called.
  ///
  /// A sender calls it right after it sends a line that makes the
  /// controller restart. The restart empties the controller's receive
  /// buffer, so a line that followed would be cut, and the controller
  /// would answer what was left of it as a line of its own. While the
  /// link is closed the record refuses every text line, whoever sends
  /// it, and sends none itself. A line that already waits for room waits
  /// ahead of the restarting line, so it still goes, before that line. A
  /// real-time command passes.
  void closeUntilRestart();

  /// Opens a link [closeUntilRestart] closed, for a restart that did not
  /// come. On a link that is not closed it does nothing.
  void reopen();

  /// Sends the empty line that clears the error the controller holds after
  /// a refused line, ahead of every line still to be sent. Returns whether
  /// it was sent.
  ///
  /// A run that goes on past a refused line calls it from
  /// [LineRunListener.onLineAnswered]. The lines it sent after the refused
  /// one are refused with the held error, unparsed, and the lines it sends
  /// from here on are parsed (§spec:grblhal-message-routing).
  bool clearHeldError();
}
