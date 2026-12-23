import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:logging/logging.dart';

import 'machine_halt_watch.dart';
import 'program_execution_policy.dart';
import 'program_motion_index.dart';
import 'program_runner.dart';
import 'refused_character_findings.dart';

final _log = Logger('SenderPacedProgramRunner');

/// Runs a program on a controller that has no file of its own
/// ([ProgramPacing.sender], §spec:program-execution).
///
/// The app is the controller's feeder: it holds the program, prefixes
/// each executable line with a line number so the controller's reports
/// can be mapped back to the file, and streams the lines through a
/// buffer-aware [CommandStreamingService]. Pause, resume, and stop act on
/// both the feed and the controller, because the controller keeps
/// executing whatever it has already buffered.
///
/// A run ends at the first line the controller refuses: the feed has
/// stopped, and the runner stops the run as [stop] does, resetting the
/// controller. grblHAL refuses each later line with the error it holds
/// until a `$` line or an empty line clears it, and a `$` line mid-run
/// would resume the program past the refused line. The reset discards the
/// lines it holds (§spec:program-execution).
///
/// The runner follows the controller's buffer reports for as long as it
/// lives, for the planner capacity a feed infers its position from. It
/// holds the last report under the link it arrived on, because the next
/// link may be to another controller (§spec:derived-state). The receive
/// capacity that gates the feed belongs to the backend's record of the
/// link.
///
/// The sender is the executor, so the run's status is the sender's own
/// account (§spec:execution-pacing): running from the first line fed, and
/// complete when the feed has finished and the machine is at rest,
/// because the controller still has buffered motion to drain.
///
/// The machine can come to rest before the feed finishes. A controller
/// answers a line it executes in step, such as the `M2` that ends a
/// program, only once the machine is at rest, and no change of activity
/// follows that answer. So the runner also judges the run when the feed
/// finishes, and when the link's record confirms the machine at rest
/// ([LinkMotionRecord.restConfirmed], §spec:derived-state). It reads the
/// rest from the record because a controller answers a motion line when it
/// has planned it: a short program is answered whole before the machine
/// moves, so neither the rest reported before that answer nor the first
/// report after it is the run's end. The record alone sees replies and
/// reports in the order the controller wrote them.
///
/// A halt of the machine ends the run as failed and stops its feed: the
/// controller keeps no line of the program for the sender to report, so
/// the outcome names the halt alone.
///
/// The runner sizes each burst of the feed from the controller's buffer
/// reports, so it follows the staleness of the transport and withholds
/// lines while those reports are stale (§spec:streaming-flow-hold). The
/// hold is derived from the run's status and the staleness last
/// announced, and applied when it differs from the hold the feed reports,
/// so it cannot outlive the staleness or the run that caused it.
///
/// A controller that restarts under the run discarded every line it was
/// fed, so the run ends as stopped (§spec:program-execution "External
/// State Reconciliation"). The runner notes the controller's start count
/// when the run starts and asks whether it has risen before it reads
/// anything else of the banner, a halt, or a report of activity, so the
/// three reach the same verdict in whatever order they arrive.
class SenderPacedProgramRunner implements ProgramRunner {
  final CommunicationRepository _communicationRepository;
  final CommandStreamingServiceFactory _streamingServiceFactory;

  final Stream<BufferStatusUpdate> _bufferStatus;
  late final StreamSubscription<BufferStatusUpdate> _bufferStatusSubscription;

  /// The link's record of what the controller has answered and reported.
  final LinkMotionRecord _linkMotion;
  late final StreamSubscription<void> _restConfirmedSubscription;
  late final StreamSubscription<void> _controllerRestartSubscription;
  late final StreamSubscription<void> _transportStaleSubscription;

  /// Whether the transport is stale, as its watcher last announced.
  final bool Function() _readTransportStale;

  /// The most recent buffer report on the open link.
  final LinkHeld<BufferStatusUpdate> _latestBufferStatus;

  /// Reads the halts of the machine off its reports.
  late final MachineHaltWatch _halts;

  /// The streaming service feeding the current run, if any.
  CommandStreamingService? _activeStreamingService;

  final StreamController<RunStatus> _statusChanges =
      StreamController<RunStatus>.broadcast(sync: true);

  RunStatus _status = const RunNotRunning();

  /// The plan of the run in progress, null with none.
  ProgramRunPlan? _plan;

  /// Whether the controller has answered the last line of the current
  /// run's feed.
  bool _feedDone = false;

  /// The controller's start count when the run began. A higher count
  /// means the controller restarted under the run and discarded what it
  /// was fed (§spec:program-execution "External State Reconciliation").
  int _startCountAtRunStart = 0;

  /// [bufferStatus] is the controller's stream of buffer availability
  /// reports. [readLinkGeneration] returns the generation of the open
  /// link, or null while the link is closed
  /// ([OpenLinkGeneration.openLinkGeneration]).
  ///
  /// [linkMotion] is the link's record, which owns whether the
  /// controller's reports show the machine at rest with no motion left.
  ///
  /// [controllerRestarts] emits each time the controller prints its
  /// start-up banner, which it does on power-up and after every reset.
  /// The runner takes nothing from the event: the seam has counted the
  /// start by the time it is delivered
  /// ([CommunicationRepository.controllerStartCount]).
  ///
  /// [readTransportStale] returns whether the transport is stale, as its
  /// watcher has published it, and [transportStaleChanges] says when to
  /// read it again: it emits each time that changes, and the runner takes
  /// nothing from the event. The value is read, because a runner built on
  /// a transport that is already stale hears of no change. The flow hold
  /// follows the published value, the one the stale-transport task
  /// follows, so the feed and the task change together.
  ///
  /// [schedule] opens the wait a machine reported off is held for
  /// ([MachineHaltWatch]).
  SenderPacedProgramRunner({
    required CommunicationRepository communicationRepository,
    required CommandStreamingServiceFactory streamingServiceFactory,
    required Stream<BufferStatusUpdate> bufferStatus,
    required int? Function() readLinkGeneration,
    required LinkMotionRecord linkMotion,
    required Stream<void> controllerRestarts,
    required Stream<void> transportStaleChanges,
    required bool Function() readTransportStale,
    required ScheduleOnce schedule,
  }) : _communicationRepository = communicationRepository,
       _streamingServiceFactory = streamingServiceFactory,
       _bufferStatus = bufferStatus,
       _linkMotion = linkMotion,
       _readTransportStale = readTransportStale,
       _latestBufferStatus = LinkHeld.keyedBy(readLinkGeneration) {
    _halts = MachineHaltWatch(schedule: schedule, onHalt: _onHalt);
    _bufferStatusSubscription = _bufferStatus.listen(_latestBufferStatus.hold);
    _restConfirmedSubscription = linkMotion.restConfirmations.listen(
      (_) => _judgeRest(),
    );
    _controllerRestartSubscription = controllerRestarts.listen(
      (_) => _onControllerBanner(),
    );
    _transportStaleSubscription = transportStaleChanges.listen(
      (_) => _syncFlowHold(),
    );
  }

  @override
  void dispose() {
    _halts.endWait();
    unawaited(_bufferStatusSubscription.cancel());
    unawaited(_restConfirmedSubscription.cancel());
    unawaited(_controllerRestartSubscription.cancel());
    unawaited(_transportStaleSubscription.cancel());
    unawaited(_statusChanges.close());
  }

  @override
  RunStatus get status => _status;

  @override
  Stream<RunStatus> get statusChanges => _statusChanges.stream;

  @override
  ProgramRunPlan? get plan => _plan;

  /// A jog line sent under the run would queue among the run's lines, and
  /// the jog's cancel would discard them, so the run excludes a jog from
  /// its start until it ends (§spec:jogging). The count of unanswered
  /// lines does not say so by itself: it reads zero before the first line
  /// goes.
  @override
  bool get excludesJog => _status.inProgress;

  @override
  Future<Result<ProgramRunPlan, ProgramError>> start(GCodeFile file) async {
    final startCount = _communicationRepository.controllerStartCount;
    // The link refuses a line that holds one of these, which would end the
    // run at that line. Pre-run validation reports them as findings no
    // override lifts; this refuses the run before any line goes, whoever
    // asked for it.
    final refused = refusedCharacterFindings(file.content);
    if (refused.isNotEmpty) {
      return Result.failure(
        ProgramError(type: .invalidFile, message: refused.first.description!),
      );
    }

    // Split file into lines and inject sparse N-words (file-line-based).
    // Comments and blanks are filtered out by the injector — only executable
    // lines are returned, each prefixed with N<1-based file line number>.
    final fileLines = file.content.split('\n');
    final injection = NWordInjector.injectFileLineNumbers(fileLines);
    final injectedCommands = injection.lines;

    if (injectedCommands.isEmpty) {
      return const Result.failure(
        ProgramError(
          type: .invalidFile,
          message: 'Selected file contains no valid G-code commands',
        ),
      );
    }

    final nWordToLineIndex = Map<int, int>.unmodifiable(
      injection.nWordToLineIndex,
    );
    // The parser places the moves the scene draws. Which lines move does
    // not depend on the start modes, so a parse in the power-on modes maps
    // the lines as the scene's parse does.
    final motionIndex = motionIndexByCommand(
      GCodeParser().parseString(file.content),
      injection.commandIndexToFileLineIndex,
    );

    // Create a per-execution streaming service. At program start the
    // machine is idle, so the planner availability the controller last
    // reported is its full capacity. With no report yet there is nothing
    // to infer planner drain from, so the service gets neither capacity
    // nor stream.
    final idleBuffer = _latestBufferStatus.open;
    final streamingService = _streamingServiceFactory.create(
      plannerBlockCapacity: idleBuffer?.plannerBlocksAvailable,
      bufferStatusStream: idleBuffer == null
          ? null
          : _bufferStatus.map(
              (update) => (
                plannerBlocksAvailable: update.plannerBlocksAvailable,
                rxBytesAvailable: update.rxBytesAvailable,
              ),
            ),
    );
    if (streamingService == null) {
      // The sender is the open link's, and this link has none: it closed,
      // or its controller paces its own program (§spec:backend-seam).
      return const Result.failure(
        ProgramError(
          type: .machineNotReady,
          message:
              'No controller that is fed its program line by line is '
              'connected',
        ),
      );
    }
    _activeStreamingService = streamingService;
    _feedDone = false;
    _startCountAtRunStart = startCount;

    // Start streaming — the returned stream emits progress asynchronously
    final progress = streamingService
        .streamProgram(
          injectedCommands,
          lineIndices: injection.commandIndexToFileLineIndex,
        )
        .transform(
          StreamTransformer<StreamingProgress, StreamingProgress>.fromHandlers(
            handleError: (error, stackTrace, sink) {
              // Passed on first, so the run has ended in error before the
              // controller's restart is reported.
              sink.addError(error, stackTrace);
              if (error is ProgramLineRefused &&
                  identical(_activeStreamingService, streamingService)) {
                unawaited(stop());
              }
            },
          ),
        );

    final plan = ProgramRunPlan(
      program: file,
      totalCommands: injectedCommands.length,
      progress: progress.transform(_notingFeedDone(streamingService)),
      nWordToLineIndex: nWordToLineIndex,
      programLines: fileLines,
      commandToMotionIndex: motionIndex.byFileLine,
      totalMotionCommands: motionIndex.totalMotionCommands,
    );
    _plan = plan;
    // The first line is on its way: the sender's run is running.
    _setStatus(const RunRunning());

    return Result.success(plan);
  }

  /// Passes a feed's progress through, and notes when the feed of
  /// [service] has had its last line answered, while it is still the
  /// run's feed.
  StreamTransformer<StreamingProgress, StreamingProgress> _notingFeedDone(
    CommandStreamingService service,
  ) => StreamTransformer.fromHandlers(
    handleDone: (sink) {
      if (identical(_activeStreamingService, service)) {
        _feedDone = true;
        if (_status is RunRunning) {
          _setStatus(const RunRunning(finishing: true));
        }
        _judgeRest();
      }
      sink.close();
    },
  );

  /// Judges the run against a report of the machine: a halt ends it, and
  /// otherwise its activity is judged.
  @override
  void observeMachine({
    required SafetyState safety,
    required ActivityState activity,
  }) {
    if (_halts.observe(safety, runInProgress: _status.inProgress)) return;
    _observeActivity(activity);
  }

  /// Whether the controller restarted since the run began.
  bool get _controllerRestarted =>
      _communicationRepository.controllerStartCount != _startCountAtRunStart;

  /// The controller printed its banner. The event only prompts the
  /// question: a banner that preceded the run's start is no restart of
  /// this run.
  void _onControllerBanner() {
    if (!_controllerRestarted || !_status.inProgress) return;
    _endFeed();
    _setStatus(const RunStopped());
  }

  /// Ends the run on a halt of the machine
  /// ([ProgramExecutionPolicy.onSenderHalt]), and stops its feed.
  void _onHalt(MachineHalt halt, {int? alarmCode}) {
    final reaction = ProgramExecutionPolicy.onSenderHalt(
      phase: _status.phase,
      controllerRestarted: _controllerRestarted,
    );
    switch (reaction) {
      case SenderHaltReaction.none:
        return;
      case SenderHaltReaction.stopAfterExternalReset:
        _endFeed();
        _setStatus(const RunStopped());
      case SenderHaltReaction.fail:
        _endFeed();
        _setStatus(RunFailed(halt, alarmCode: alarmCode));
    }
  }

  /// Stops the feed of a run that ended short, so nothing more of the
  /// program goes out. The feed is let go first: its progress closing is
  /// then not the feed finishing.
  void _endFeed() {
    final feed = _activeStreamingService;
    _activeStreamingService = null;
    feed?.stop();
  }

  /// Judges the run against the machine's activity
  /// ([ProgramExecutionPolicy.onSenderActivity]). A report from a
  /// controller that restarted under the run ends it whatever the report
  /// says.
  void _observeActivity(ActivityState activity) {
    final reaction = ProgramExecutionPolicy.onSenderActivity(
      phase: _status.phase,
      machineIdle: activity is ActivityIdle,
      toolChanging: activity is ActivityToolChanging,
      feedDone: _feedDone,
      controllerRestarted: _controllerRestarted,
    );
    switch (reaction) {
      case SenderActivityReaction.none:
        return;
      case SenderActivityReaction.stopAfterExternalReset:
        _endFeed();
        _setStatus(const RunStopped());
      case SenderActivityReaction.enterToolChange:
        // The controller stops reading at a tool change, so the feed
        // stops with it and does not wait on replies that cannot come.
        _activeStreamingService?.pause();
        _setStatus(const RunToolChange());
      case SenderActivityReaction.complete:
        // An idle report alone does not show the motion done: the
        // controller can write one with motion planned and not begun.
        if (_linkMotion.restConfirmed) _setStatus(const RunCompleted());
    }
  }

  /// Judges a run whose feed has finished as at rest, once the link's
  /// record confirms the rest.
  ///
  /// Called when the feed finishes and when the record confirms rest.
  /// The caller reports the machine as it changes ([observeMachine]), and
  /// a machine that was at rest when the feed finished shows no change.
  void _judgeRest() {
    if (!_feedDone || !_linkMotion.restConfirmed) return;
    _observeActivity(const ActivityIdle());
  }

  /// The sender held the run's only copy and has no controller to feed,
  /// so a run in progress ends as interrupted (§spec:derived-state). An
  /// interrupted run stands, however often the closed link is reported,
  /// and any other outcome clears with the controller it was read from.
  @override
  void linkClosed() {
    if (_status is RunInterrupted) return;
    if (!_status.inProgress) {
      reset();
      return;
    }
    _endFeed();
    _setStatus(const RunInterrupted());
  }

  @override
  void runEnded() => _setStatus(const RunNotRunning());

  /// Pause the feed and hold the controller's motion.
  @override
  Future<bool> pause() async {
    _activeStreamingService?.pause();
    final held = await _communicationRepository.sendCommand(
      const FeedHoldCommand(),
    );
    if (held && _status is RunRunning) _setStatus(const RunPaused());
    return held;
  }

  /// Release the controller's hold, then resume the feed.
  @override
  Future<bool> resume() async {
    final released = await _thenResumeFeed(const CycleStartCommand());
    if (released && _status is RunPaused) _setRunning();
    return released;
  }

  /// Stop the feed and reset the controller, which discards what it has
  /// buffered.
  @override
  Future<bool> stop() async {
    _activeStreamingService?.stop();
    _activeStreamingService = null;
    final reset = await _communicationRepository.sendCommand(
      const SoftResetCommand(),
    );
    if (reset) _setStatus(const RunNotRunning());
    return reset;
  }

  /// The controller's tool change paused the feed; acknowledge it, then
  /// resume the feed.
  @override
  Future<bool> confirmToolChange() async {
    final acknowledged = await _thenResumeFeed(const ToolChangedCommand());
    if (acknowledged && _status is RunToolChange) _setRunning();
    return acknowledged;
  }

  @override
  void reset() {
    _activeStreamingService = null;
    _setStatus(const RunNotRunning());
  }

  void _setRunning() => _setStatus(RunRunning(finishing: _feedDone));

  void _setStatus(RunStatus status) {
    if (status == _status) return;
    if (!status.inProgress) {
      _plan = null;
      // A machine off still waiting was this run's to wait out.
      _halts.endWait();
    }
    _status = status;
    _syncFlowHold();
    _statusChanges.add(status);
  }

  /// Applies the flow hold the run as it stands calls for, when it differs
  /// from the hold its feed reports (§spec:streaming-flow-hold,
  /// §spec:derived-state).
  ///
  /// The feed is held while a run is in progress on a stale transport,
  /// whatever its phase: a run that pauses or waits on a tool change while
  /// stale stays held, and the same facts release it in whatever phase it
  /// has reached.
  ///
  /// The feed owns whether it is held, so it is asked each time and no
  /// copy is kept. A change that leaves the hold as it is reaches the feed
  /// as nothing. Runs on every change of status and every announced
  /// change of staleness. With no feed there is nothing to hold.
  void _syncFlowHold() {
    final feed = _activeStreamingService;
    if (feed == null) return;
    final held = _status.inProgress && _readTransportStale();
    if (held == feed.isFlowHeld) return;
    if (held) {
      _log.info('Transport stale during a sender-paced run — flow held');
      feed.flowHold();
    } else {
      _log.info('Flow hold released');
      feed.flowRelease();
    }
  }

  Future<bool> _thenResumeFeed(MachineCommand command) async {
    final sent = await _communicationRepository.sendCommand(command);
    if (sent) _activeStreamingService?.resume();
    return sent;
  }
}
