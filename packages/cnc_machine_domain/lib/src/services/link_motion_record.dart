/// What the link's record of unanswered lines knows about the motion a jog
/// and a run put on the controller, as the jog and start rules read it
/// (§spec:jogging), and as a run reads it to learn that its motion is done
/// (§spec:program-execution).
///
/// The record sees every line in the order it reached the wire and every
/// reply and status report in the order the controller wrote them, so it
/// owns these facts. A component that kept its own copy would read it
/// behind the record, and the low reading is the unsafe one.
abstract interface class LinkMotionRecord {
  /// Whether a jog line has gone out and the controller has not yet shown
  /// the machine at rest after it.
  ///
  /// True from the moment the line reaches the wire, through its reply,
  /// until a status report written after that reply shows the controller
  /// not jogging. A line the controller refuses ends it at the refusal.
  bool get jogInMotion;

  /// Emits [jogInMotion] each time it changes.
  Stream<bool> get jogInMotionChanges;

  /// Lines of the run being fed that the controller has not answered.
  int get unansweredRunLines;

  /// Emits each time [unansweredRunLines] falls to zero: the controller
  /// answered the last line of a run, or the record dropped them.
  Stream<void> get runLinesAnswered;

  /// Whether the controller's reports show the machine at rest with no
  /// motion left to make.
  ///
  /// True when each of the last two status reports met all of these:
  ///
  /// - it shows the controller idle;
  /// - no line of any sender was unanswered when it arrived, so the
  ///   controller wrote it after its last reply;
  /// - if it carries the planner's free blocks, they are no fewer than
  ///   the most this link has reported, so the planner is empty.
  ///
  /// A report written after the last reply does not by itself show the
  /// motion done. A controller answers a motion line when it has planned
  /// it, and starts planned motion once it has no more input to read. It
  /// writes a status report it owes in that same pass, before the start,
  /// so one report after the last reply can show the controller idle with
  /// all its motion ahead of it. The start follows that report at once,
  /// so the next report shows the motion or the rest after it. The
  /// planner's count shows the same thing in the one report, on a
  /// controller that sends it and has once reported its planner empty.
  ///
  /// False from the moment a line reaches the wire, at any report that
  /// fails a condition, and when the controller restarts or the link
  /// closes.
  bool get restConfirmed;

  /// Emits each time [restConfirmed] becomes true.
  Stream<void> get restConfirmations;
}
