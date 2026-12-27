import 'dart:async';
import 'dart:convert';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart' show GCodeParser;

import 'machine_halt_watch.dart';
import 'program_execution_policy.dart';
import 'program_motion_index.dart';
import 'program_runner.dart';

/// Runs a program on a controller that holds and paces it itself
/// ([ProgramPacing.controller], §spec:linuxcnc-program-execution).
///
/// The app puts the file on the controller, opens it, and starts it.
/// From there the controller owns the run: there is no feed to manage,
/// the cursor follows the line the controller reports, and pause, resume,
/// and stop are single requests to the controller's own interpreter.
///
/// The run's status is a projection of what the controller reports
/// (§spec:execution-pacing): the program it has open, the activity of its
/// interpreter, the line it has read up to, and the errors it drains. A
/// request the controller accepted has not necessarily taken effect, so a
/// start stays [RunStarting] until the interpreter is seen executing, and
/// a run found in progress on connect is taken up with no start at all.
///
/// A halt of the machine ends the run. An e-stop, or the machine turning
/// off, under a program the controller was executing or holding ends it
/// as an abort, because the controller's lines are the account of where
/// it stopped (§spec:linuxcnc-program-execution). An alarm, and an e-stop
/// under a start not yet confirmed, end it as failed.
///
/// NOTE: [start] uploads the bytes to obtain a controller path before
/// opening, rather than opening the path the file already has on the
/// controller. The uploaded bytes are identical to the fetched bytes, so
/// rendering and the cursor are unaffected; opening in place needs a
/// controller path on [GCodeFile].
class ControllerPacedProgramRunner implements ProgramRunner {
  final CommunicationRepository _communicationRepository;
  final ProgramUploadClient _uploadClient;
  final int? Function() _readLinkGeneration;
  final GCodeFile? Function() _readSelectedProgram;
  final ScheduleOnce _schedule;

  /// Reads the halts of the machine off its reports.
  late final MachineHaltWatch _halts;

  /// How long a start waits for the interpreter to be seen executing
  /// before the runner reports it refused. A controller that is not homed
  /// accepts the run request and stays idle.
  final Duration startConfirmTimeout;

  late final List<StreamSubscription<Object?>> _subscriptions;

  final StreamController<RunStatus> _statusChanges =
      StreamController<RunStatus>.broadcast(sync: true);

  RunStatus _status = const RunNotRunning();

  /// The plan of the run in progress, null with none.
  ProgramRunPlan? _plan;

  /// The index of the last line of code in [_plan], found when the plan is
  /// taken. Null when the plan has no code to judge the run's end against.
  int? _lastLineIndex;

  /// Closes the confirmation window of a start in flight, or null with no
  /// window open.
  void Function()? _closeStartConfirmWindow;

  /// The path of the program the controller reports open (`stat.file`),
  /// held as a fact of the link it was reported on. A path is the gate for
  /// projecting a run: with no program open, motion is not a run of one.
  final LinkHeld<String> _loadedProgramPath;

  /// The line the controller last reported reading (0-based), held while
  /// it reports one. A run taken up seeds its frontier from it.
  final LinkHeld<int> _reportedReadLineIndex;

  /// The program this runner last uploaded and opened on the controller,
  /// and where, held as a fact of the link it was opened on.
  ///
  /// Only another start replaces it. The end of a run and [reset] change
  /// neither the path nor the bytes the controller holds there.
  final LinkHeld<({String path, GCodeFile file})> _openedProgram;

  /// The link a stop was accepted on, until the machine is seen at rest
  /// there. The controller goes on reporting the run while it stops, and
  /// those reports are not a run to take up.
  final LinkHeld<Object> _stopInFlight;

  /// The furthest line the controller has read in this run (0-based).
  /// LinuxCNC reports no read line at the idle that ends a run, so the
  /// run keeps the furthest it saw for the end-of-file test.
  int? _readFrontierLineIndex;

  /// Whether the controller reports a line its motion is on in this run,
  /// null until it has reported one.
  ///
  /// LinuxCNC keeps the line of the last move once a program has ended,
  /// and drops it when it aborts one. A run that moved nothing has no line
  /// to drop.
  bool? _executingLineStands;

  /// The first error drained with no run under way, held for the run it
  /// may belong to ([_onControllerError]).
  final LinkHeld<String> _faultBeforeRun;

  /// The plan last derived for an open program, with what it was derived
  /// from (§spec:memoized-derivations): the path, the link, and the
  /// identity of the program held for the path, null when none is.
  ({String path, int link, GCodeFile? program, ProgramRunPlan plan})?
  _derivedPlan;

  /// [readLinkGeneration] returns the generation of the open link, or null
  /// while the link is closed
  /// ([OpenLinkGeneration.openLinkGeneration]).
  ///
  /// [loadedProgram], [interpreterReadLine], [executingLine] and
  /// [controllerErrors] are the controller's reports of its open program,
  /// the line its interpreter has read, the line its motion is on, and the
  /// errors it drains. [readSelectedProgram] returns the
  /// program the app holds selected, which stands for the open program
  /// when it was fetched from the same controller path.
  ///
  /// [schedule] opens the window a start waits in for the controller to
  /// confirm it ([startConfirmTimeout]), and the wait a machine reported
  /// off is held for ([MachineHaltWatch]).
  ControllerPacedProgramRunner({
    required CommunicationRepository communicationRepository,
    required ProgramUploadClient uploadClient,
    required int? Function() readLinkGeneration,
    required Stream<LoadedProgramUpdate> loadedProgram,
    required Stream<int?> interpreterReadLine,
    required Stream<LineNumberUpdate> executingLine,
    required Stream<ErrorUpdate> controllerErrors,
    required GCodeFile? Function() readSelectedProgram,
    required ScheduleOnce schedule,
    this.startConfirmTimeout = const Duration(seconds: 5),
  }) : _communicationRepository = communicationRepository,
       _uploadClient = uploadClient,
       _readLinkGeneration = readLinkGeneration,
       _readSelectedProgram = readSelectedProgram,
       _schedule = schedule,
       _loadedProgramPath = LinkHeld.keyedBy(readLinkGeneration),
       _reportedReadLineIndex = LinkHeld.keyedBy(readLinkGeneration),
       _openedProgram = LinkHeld.keyedBy(readLinkGeneration),
       _faultBeforeRun = LinkHeld.keyedBy(readLinkGeneration),
       _stopInFlight = LinkHeld.keyedBy(readLinkGeneration) {
    _halts = MachineHaltWatch(schedule: schedule, onHalt: _onHalt);
    _subscriptions = [
      loadedProgram.listen(_onLoadedProgram),
      interpreterReadLine.listen(_onInterpreterReadLine),
      executingLine.listen(_onExecutingLine),
      controllerErrors.listen(_onControllerError),
    ];
  }

  /// What the operator is told when the link changed before the open was
  /// sent: no controller was asked to open or run anything.
  static const _linkChangedBeforeOpen = ProgramError(
    type: .communicationFailed,
    message:
        'the connection to the controller changed while the program was '
        'uploading, so it was not opened or started',
  );

  /// What the operator is told when the link changed after the open or the
  /// run was sent. The request went to the controller of the link that was
  /// open then, and its outcome there is unknown, so the operator is told
  /// to look at that machine.
  static const _linkChangedAfterOpen = ProgramError(
    type: .communicationFailed,
    message:
        'the connection to the controller changed while the program was '
        'starting, and it may have been opened or started on the '
        'controller it was sent to',
  );

  /// What the operator is told when the interpreter stayed idle through
  /// the confirmation window.
  static const _startNotBegun =
      'the controller did not begin the program — it may not be homed or '
      'ready';

  @override
  void dispose() {
    _halts.endWait();
    _cancelStartConfirm();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    unawaited(_statusChanges.close());
  }

  @override
  RunStatus get status => _status;

  /// Whether the controller is running or holding the run, as opposed to
  /// a run not yet confirmed, waiting on a tool change, or aborting.
  bool get _underWay => _status is RunRunning || _status is RunPaused;

  @override
  Stream<RunStatus> get statusChanges => _statusChanges.stream;

  @override
  ProgramRunPlan? get plan => _plan;

  /// The run holds no line in the controller's receive buffer, and the
  /// controller refuses a jog while it runs, so the run excludes none
  /// (§spec:jogging).
  @override
  bool get excludesJog => false;

  /// Uploads [file], opens it, and runs it, all on the link that is open
  /// when the start begins.
  ///
  /// The upload, the open and the run are three requests with a wait
  /// between them, and the link can drop and open to another controller in
  /// either wait. The start keeps the generation of the link it began on
  /// and compares it before the open and before the run
  /// (§spec:memoized-derivations), so neither reaches a controller that
  /// did not receive the upload.
  ///
  /// A start the controller accepted leaves the run [RunStarting]: the
  /// interpreter confirms it by being seen executing, and a window that
  /// closes first reports [RunStartRefused].
  @override
  Future<Result<ProgramRunPlan, ProgramError>> start(GCodeFile file) async {
    final link = _readLinkGeneration();
    if (link == null) {
      return const Result.failure(
        ProgramError(
          type: .machineNotReady,
          message: 'No controller connected to run the program',
        ),
      );
    }
    bool linkChanged() => _readLinkGeneration() != link;

    final UploadedProgram uploaded;
    try {
      uploaded = await _uploadClient.upload(
        file.filename,
        utf8.encode(file.content),
      );
    } on ProgramUploadException catch (error) {
      // An upload cut off by its link failed for that reason.
      if (linkChanged()) return const Result.failure(_linkChangedBeforeOpen);
      return Result.failure(
        ProgramError(type: .executionFailed, message: error.message),
      );
    }
    if (linkChanged()) return const Result.failure(_linkChangedBeforeOpen);

    final opened = await _communicationRepository.sendCommand(
      ProgramOpenCommand(uploaded.controllerPath),
    );
    if (linkChanged()) return const Result.failure(_linkChangedAfterOpen);
    if (!opened) {
      return const Result.failure(
        ProgramError(
          type: .communicationFailed,
          message: 'Failed to open the uploaded program on the controller',
        ),
      );
    }
    // The open went to this link, so the open link holds these bytes at
    // this path.
    _openedProgram.hold((path: uploaded.controllerPath, file: file));

    final started = await _communicationRepository.sendCommand(
      const ProgramRunCommand(),
    );
    // A run sent as the link closed started nothing the app can follow.
    if (linkChanged()) return const Result.failure(_linkChangedAfterOpen);
    if (!started) {
      return const Result.failure(
        ProgramError(
          type: .communicationFailed,
          message: 'Failed to start the program on the controller',
        ),
      );
    }

    final plan = _planFor(file, controllerPath: uploaded.controllerPath);
    // The controller reports this path open once it runs the program, and
    // the plan for it is this one.
    _derivedPlan = (
      path: uploaded.controllerPath,
      link: link,
      program: file,
      plan: plan,
    );
    // A report of the program executing may have arrived while the run
    // request was in flight, and that run is already taken up.
    if (!_status.inProgress) {
      _takePlan(plan);
      _readFrontierLineIndex = null;
      _stopInFlight.forget();
      _setStatus(const RunStarting());
      // No window is open: whatever ended the last run closed its own.
      _closeStartConfirmWindow = _schedule(
        startConfirmTimeout,
        _onStartConfirmWindowClosed,
      );
    }

    return Result.success(plan);
  }

  /// Judges the run against a report of the machine: a halt ends it, and
  /// otherwise its activity is projected and judged. A report of the open
  /// program carries its own snapshot's activity, so nothing of this report
  /// is kept for it.
  @override
  void observeMachine({
    required SafetyState safety,
    required ActivityState activity,
  }) {
    if (_halts.observe(safety, runInProgress: _status.inProgress)) return;
    _observeActivity(activity);
  }

  /// Ends the run on a halt of the machine
  /// ([ProgramExecutionPolicy.onControllerHalt]).
  void _onHalt(MachineHalt halt, {int? alarmCode}) {
    final reaction = ProgramExecutionPolicy.onControllerHalt(
      phase: _status.phase,
      stopsAllMotion: halt.stopsAllMotion,
    );
    switch (reaction) {
      case ControllerHaltReaction.none:
        return;
      case ControllerHaltReaction.finalizeAbort:
        _finalizeAbort();
      case ControllerHaltReaction.abort:
        // The machine is at rest. The line read is reported for a program
        // the controller was executing, and not for one it was holding.
        _end(
          RunAborted(
            faultLineIndex: _status is RunRunning
                ? _readFrontierLineIndex
                : null,
            haltedBy: halt,
          ),
        );
      case ControllerHaltReaction.fail:
        _end(RunFailed(halt, alarmCode: alarmCode));
    }
  }

  /// Ends an abort whose drain is over, with the fault it began on.
  void _finalizeAbort() {
    final aborting = _status;
    if (aborting is! RunAborting) return;
    _end(
      RunAborted(
        faultLineIndex: aborting.faultLineIndex,
        controllerMessage: aborting.controllerMessage,
      ),
    );
  }

  /// Projects the run from the controller's activity, then judges it.
  ///
  /// The projection takes up a run the controller is executing or holding
  /// and follows its holds. Entering a run and following a hold change the
  /// phase, and the report has then been answered. Otherwise the report is
  /// judged by [ProgramExecutionPolicy.onControllerActivity]: the idle
  /// that follows the program's last line completes the run, and an idle
  /// short of it is an abort (§spec:linuxcnc-program-execution).
  void _observeActivity(ActivityState activity) {
    if (!ProgramExecutionPolicy.machineInMotion(activity)) {
      _stopInFlight.forget();
    }

    final phase = _status.phase;
    _project(activity);
    if (_status.phase != phase) return;

    final lastLineIndex = _lastLineIndex;
    final reaction = ProgramExecutionPolicy.onControllerActivity(
      phase: phase,
      machineIdle: activity is ActivityIdle,
      toolChanging: activity is ActivityToolChanging,
      // A run of a program the app holds no bytes for has no last line to
      // judge, so an idle with no drained error ends it as complete.
      readFrontierReachedEnd:
          lastLineIndex == null ||
          ProgramExecutionPolicy.readFrontierReachedLine(
            _readFrontierLineIndex,
            lastLineIndex,
          ),
      executingLineDropped: _executingLineStands == false,
    );
    switch (reaction) {
      case ControllerActivityReaction.none:
        return;
      case ControllerActivityReaction.finalizeAbort:
        _finalizeAbort();
      case ControllerActivityReaction.failAtIdle:
        _end(RunAborted(faultLineIndex: _readFrontierLineIndex));
      case ControllerActivityReaction.stopAfterExternalReset:
        _end(const RunStopped());
      case ControllerActivityReaction.enterToolChange:
        _setStatus(const RunToolChange());
      case ControllerActivityReaction.complete:
        _end(const RunCompleted());
    }
  }

  /// The controller still holds the run, so it clears here and is taken
  /// up again from what the controller reports on the next link
  /// (§spec:derived-state). An outcome clears with it.
  @override
  void linkClosed() => reset();

  @override
  void runEnded() => _end(const RunNotRunning());

  @override
  Future<bool> pause() async {
    final accepted = await _communicationRepository.sendCommand(
      const ProgramPauseCommand(),
    );
    if (accepted && _status is RunRunning) _setStatus(const RunPaused());
    return accepted;
  }

  @override
  Future<bool> resume() async {
    final accepted = await _communicationRepository.sendCommand(
      const ProgramResumeCommand(),
    );
    if (accepted && _status is RunPaused) _setStatus(const RunRunning());
    return accepted;
  }

  /// An accepted stop ends the run here. The controller reports the
  /// program executing until it has stopped, and those reports take up no
  /// run ([_stopInFlight]).
  @override
  Future<bool> stop() async {
    final accepted = await _communicationRepository.sendCommand(
      const ProgramStopCommand(),
    );
    if (accepted) {
      _stopInFlight.hold(const Object());
      _end(const RunNotRunning());
    }
    return accepted;
  }

  /// The interpreter owns the tool change and waits only on the
  /// acknowledgement, then advances on its own.
  @override
  Future<bool> confirmToolChange() async {
    final accepted = await _communicationRepository.sendCommand(
      const ToolChangedCommand(),
    );
    if (accepted && _status is RunToolChange) _setStatus(const RunRunning());
    return accepted;
  }

  @override
  void reset() => _end(const RunNotRunning());

  /// Projects the run from the controller's open program and [activity]
  /// (§spec:execution-pacing).
  ///
  /// With no run, or a start awaiting confirmation, a program executing or
  /// held is a run to take up: one this app started, or one found in
  /// progress on connect. A run already running or paused takes the plan
  /// of the program held for the open path, then follows the controller's
  /// holds. Abort and tool change are left to the judgment of the report.
  void _project(ActivityState? activity) {
    final path = _loadedProgramPath.open;
    if (path == null) return;

    // A program-context execute or a wait within a run is running, and a
    // hold is paused. Anything else (idle, homing, jogging, an MDI
    // execute) is not a paced run.
    final RunStatus? projected = switch (activity) {
      ActivityExecuting(context: ExecutionContext.program) ||
      ActivityWaiting() => const RunRunning(),
      ActivityHolding() => const RunPaused(),
      _ => null,
    };

    switch (_status) {
      case RunRunning() || RunPaused():
        // Whatever the activity: the idle that ends a run is judged
        // against the lines of the program held at that report.
        _takePlanFor(path);
        if (projected != null) _setStatus(projected);
      case RunToolChange() || RunAborting():
        return;
      case RunStarting() ||
          RunNotRunning() ||
          RunCompleted() ||
          RunStopped() ||
          RunAborted() ||
          RunFailed() ||
          RunInterrupted() ||
          RunStartRefused():
        if (projected == null || _stopInFlight.open != null) return;

        // Null while the link is closed.
        final plan = _planAt(path);
        if (plan == null) return;

        _cancelStartConfirm();
        _takePlan(plan);
        _readFrontierLineIndex = _reportedReadLineIndex.open;
        _setStatus(projected);
        if (_faultBeforeRun.open case final fault?) _fault(fault);
    }
  }

  /// Replaces the run's plan when the program held for [path] is another
  /// than the plan's (§spec:memoized-derivations).
  ///
  /// A run taken up on connect is first shown before the program has been
  /// fetched, with a name and no lines. This runs on every report and
  /// takes the fetched program once the app holds it.
  void _takePlanFor(String path) {
    final plan = _planAt(path);
    if (plan == null || identical(plan.program, _plan?.program)) return;
    _takePlan(plan);
    // The status stands, and its plan changed.
    _statusChanges.add(_status);
  }

  /// The controller reported its open program, which it does with every
  /// snapshot, an empty path meaning none.
  void _onLoadedProgram(LoadedProgramUpdate update) {
    final linkOpen = _readLinkGeneration() != null;
    // A path reported with no link open belongs to no link, and is not
    // held.
    if (update.path.isNotEmpty) {
      _loadedProgramPath.hold(update.path);
    } else {
      _loadedProgramPath.forget();
    }
    // A run the controller paced has no program left behind it, so it
    // ended outside the app. A closed link is judged when the caller
    // reports it ([linkClosed]).
    if (linkOpen && update.path.isEmpty && _underWay) {
      _end(const RunStopped());
      return;
    }
    // The snapshot that reports the program shows the activity with it, so
    // a program and its run that appear together are projected at once.
    _project(update.activity);
    // No run began in the snapshot after the error's, so the error was not
    // of one. A start still waiting may yet be the run.
    if (_status is! RunStarting) _faultBeforeRun.forget();
  }

  /// The controller reported the line its interpreter has read (1-based),
  /// a non-positive value or null meaning none.
  void _onInterpreterReadLine(int? readLine) {
    final index = ProgramExecutionPolicy.reportedLineIndex(readLine);
    if (index == null) {
      _reportedReadLineIndex.forget();
    } else {
      _reportedReadLineIndex.hold(index);
    }
    if (!_status.inProgress) return;
    _readFrontierLineIndex =
        ProgramExecutionPolicy.advancedReadFrontier(
          current: _readFrontierLineIndex,
          reportedReadLine: readLine,
        ) ??
        _readFrontierLineIndex;
  }

  /// The controller reported the line its motion is on, which it does with
  /// every snapshot.
  ///
  /// Only a run under way takes it: until the controller runs a program,
  /// the line is the last program's.
  void _onExecutingLine(LineNumberUpdate update) {
    if (!_underWay) return;
    if (update.lineNumber != null) {
      _executingLineStands = true;
    } else if (_executingLineStands != null) {
      _executingLineStands = false;
    }
  }

  /// The controller drained an operator or interpreter error. Under a
  /// running program that is the interpreter faulting.
  ///
  /// The error can arrive before the status that shows its program
  /// executing: the interpreter reads a short file to its end at once, and
  /// the controller publishes its status once a cycle. An error with no
  /// run under way is held until the next snapshot, or until the start
  /// that waits on the controller is confirmed or refused.
  void _onControllerError(ErrorUpdate error) {
    switch (_status) {
      case RunRunning():
        _fault(error.description);
      case RunPaused() || RunToolChange() || RunAborting():
        return;
      case RunStarting() ||
          RunNotRunning() ||
          RunCompleted() ||
          RunStopped() ||
          RunAborted() ||
          RunFailed() ||
          RunInterrupted() ||
          RunStartRefused():
        if (_faultBeforeRun.open == null) {
          _faultBeforeRun.hold(error.description);
        }
    }
  }

  /// Aborts a running program on the interpreter's fault: it stops reading
  /// while the motion it committed drains to rest.
  void _fault(String message) {
    if (_status is! RunRunning) return;
    _setStatus(
      RunAborting(
        faultLineIndex: _readFrontierLineIndex,
        controllerMessage: message,
      ),
    );
  }

  void _onStartConfirmWindowClosed() {
    _closeStartConfirmWindow = null;
    if (_status is! RunStarting) return;
    _end(RunStartRefused(_faultBeforeRun.open ?? _startNotBegun));
  }

  void _cancelStartConfirm() {
    _closeStartConfirmWindow?.call();
    _closeStartConfirmWindow = null;
  }

  /// Takes [plan] as the plan of the run in progress.
  void _takePlan(ProgramRunPlan plan) {
    _plan = plan;
    _lastLineIndex = ProgramExecutionPolicy.lastProgramLineIndex(
      plan.programLines,
    );
  }

  /// Leaves the run in progress for [status]: an outcome, or no run.
  void _end(RunStatus status) {
    _cancelStartConfirm();
    _setStatus(status);
  }

  void _setStatus(RunStatus status) {
    if (status == _status) return;
    if (!status.inProgress) {
      _plan = null;
      _executingLineStands = null;
      _faultBeforeRun.forget();
      // A machine off still waiting was this run's to wait out.
      _halts.endWait();
    }
    _status = status;
    _statusChanges.add(status);
  }

  /// The plan of the program open at [path], or null while the link is
  /// closed.
  ///
  /// The bytes are the program this runner opened there on this link, or
  /// a selection fetched for that path. Any other selection is a different
  /// program, so with no bytes for the path the plan carries the path's
  /// name and no lines, and the cursor follows the controller's line
  /// alone.
  ProgramRunPlan? _planAt(String path) {
    final link = _readLinkGeneration();
    if (link == null) return null;

    final program = _programOpenAt(path);
    final derived = _derivedPlan;
    if (derived != null &&
        derived.path == path &&
        derived.link == link &&
        identical(derived.program, program)) {
      return derived.plan;
    }

    final plan = program == null ? _unheldPlan(path) : _planFor(program);
    _derivedPlan = (path: path, link: link, program: program, plan: plan);
    return plan;
  }

  /// The bytes of the program open at [path] on the open link, or null
  /// when the app holds none.
  GCodeFile? _programOpenAt(String path) {
    final opened = _openedProgram.open;
    if (opened != null && opened.path == path) return opened.file;
    final selected = _readSelectedProgram();
    if (selected == null || selected.content.isEmpty) return null;
    return selected.controllerPath == path ? selected : null;
  }

  /// The plan of a program the controller runs whose bytes the app does
  /// not hold, named by the last segment of [path].
  static ProgramRunPlan _unheldPlan(String path) => ProgramRunPlan(
    program: GCodeFile(filename: path.split('/').last),
    totalCommands: 0,
    progress: const Stream<StreamingProgress>.empty(),
    programLines: const [],
    commandToMotionIndex: const {},
    totalMotionCommands: 0,
    reportedLines: const ReportedLines.ofFile(),
  );

  /// The cursor advances over the app's own copy of the file. The
  /// controller reports the executing file line directly, so the motion
  /// mapping is keyed by file line index and the progress denominator is
  /// the file's line count.
  static ProgramRunPlan _planFor(GCodeFile file, {String? controllerPath}) {
    final programLines = file.content.split('\n');
    // The parser places the moves the scene draws. Which lines move does
    // not depend on the start modes, so a parse in the power-on modes maps
    // the lines as the scene's parse does.
    final motionIndex = motionIndexByFileLine(
      GCodeParser().parseString(file.content),
      programLines.length,
    );
    return ProgramRunPlan(
      program: file,
      totalCommands: reportedLineCount(programLines),
      progress: const Stream<StreamingProgress>.empty(),
      programLines: programLines,
      commandToMotionIndex: motionIndex.byFileLine,
      totalMotionCommands: motionIndex.totalMotionCommands,
      controllerPath: controllerPath,
      reportedLines: const ReportedLines.ofFile(),
    );
  }
}
