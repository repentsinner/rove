import 'dart:async';

import 'package:rove_domain/rove_domain.dart';

// The error types live with the runner port; re-exported so this file
// remains the one import for program execution.
export 'package:rove_domain/rove_domain.dart'
    show ProgramError, ProgramErrorType;

/// Use case for program execution operations.
///
/// The operator's run / pause / resume / stop intent is backend-neutral.
/// The mechanism beneath it depends on who paces the program
/// ([ProgramPacing], §spec:backend-seam): the use case selects the
/// [ProgramRunner] for the connected backend's pacing and delegates to
/// it. It names no backend and holds no mechanism of its own.
///
/// Each runner owns the status of its run (§spec:execution-pacing). The
/// use case reports the status of the one run there is, whichever runner
/// drives it, so the caller shows a run without knowing who paces it.
class ProgramExecutionUseCase {
  final CommunicationRepository _communicationRepository;
  final FileRepository _fileRepository;
  final Map<ProgramPacing, ProgramRunner> _runners;

  /// The runner of the last run: the one a start used, or one that took up
  /// a run its controller was already executing. Pause, resume and stop
  /// route to it, so they reach the mechanism the run uses.
  ProgramRunner? _activeRunner;

  ProgramExecutionUseCase({
    required CommunicationRepository communicationRepository,
    required FileRepository fileRepository,
    required Map<ProgramPacing, ProgramRunner> runners,
  }) : _communicationRepository = communicationRepository,
       _fileRepository = fileRepository,
       _runners = runners;

  /// Start program execution.
  ///
  /// Validates the selected file and starts it on the runner for the
  /// connected backend. The returned [StartProgramResult] carries the
  /// run's plan and its status as the start left it.
  Future<Result<StartProgramResult, ProgramError>> startProgram() async {
    // Two starts in flight would both reach a runner, and a sender-paced
    // runner would feed the program twice from its first line.
    if (_startInFlight) {
      return const Result.failure(
        ProgramError(
          type: .executionFailed,
          message: 'A program start is already in progress',
        ),
      );
    }
    _startInFlight = true;
    try {
      return await _start();
    } finally {
      _startInFlight = false;
    }
  }

  /// The program the file repository holds selected, which a start runs.
  GCodeFile? get selectedProgram => _fileRepository.selectedFile;

  /// Emits each time [selectedProgram] changes.
  Stream<GCodeFile?> get selectedProgramChanges =>
      _fileRepository.getSelectedFileStream();

  /// Whether a [startProgram] call has not returned yet.
  bool _startInFlight = false;

  Future<Result<StartProgramResult, ProgramError>> _start() async {
    // Get selected file
    final selectedFile = await _fileRepository.getSelectedFile();
    if (selectedFile == null) {
      return const Result.failure(
        ProgramError(
          type: .noFileSelected,
          message: 'No file selected for execution',
        ),
      );
    }

    // Validate file content
    if (selectedFile.content.isEmpty) {
      return const Result.failure(
        ProgramError(
          type: .invalidFile,
          message: 'Selected file has no content to execute',
        ),
      );
    }

    final pacing = await _connectedPacing();
    final runner = _runners[pacing];
    if (pacing == null || runner == null) {
      return const Result.failure(
        ProgramError(
          type: .machineNotReady,
          message: 'No controller connected to run the program',
        ),
      );
    }

    final started = await runner.start(selectedFile);
    if (started.isFailure) return Result.failure(started.error);

    final plan = started.value;
    _activeRunner = runner;

    return Result.success(
      StartProgramResult(plan: plan, status: runner.status),
    );
  }

  /// Where the run stands, as its runner reports it
  /// (§spec:execution-pacing). [RunNotRunning] with no run.
  RunStatus get runStatus =>
      _reportingRunner()?.status ?? const RunNotRunning();

  /// Emits each time a runner's status changes, or the plan under it does.
  ///
  /// The event carries nothing. It reaches the listener after the runner
  /// has made the change, so the listener reads [runStatus] and [runPlan]
  /// as the change left them, or as they stand when it gets to them.
  Stream<void> get runStatusChanges => Stream.multi((listener) {
    final subscriptions = [
      for (final runner in _runners.values)
        runner.statusChanges.listen((_) => listener.addSync(null)),
    ];
    listener.onCancel = () {
      for (final subscription in subscriptions) {
        unawaited(subscription.cancel());
      }
    };
  });

  /// What the run in progress consists of, or null with no run. A run its
  /// runner took up from the controller has a plan no start returned.
  ProgramRunPlan? get runPlan => _reportingRunner()?.plan;

  /// Whether the run in progress excludes a jog, as its runner says
  /// ([ProgramRunner.excludesJog]). False with no run.
  bool get runExcludesJog => _reportingRunner()?.excludesJog ?? false;

  /// Reports the machine's [safety] and [activity] to every runner
  /// ([ProgramRunner.observeMachine]). Each decides what the report means
  /// for its run, a halt of the machine included, and a runner whose
  /// controller holds a program may take up a run from it.
  void observeMachine({
    required SafetyState safety,
    required ActivityState activity,
  }) {
    for (final runner in _runners.values) {
      runner.observeMachine(safety: safety, activity: activity);
    }
  }

  /// Tells every runner the link closed ([ProgramRunner.linkClosed]).
  /// Each decides what becomes of its run, and [runStatus] then says
  /// whether the run there was ended as interrupted.
  void linkClosed() {
    for (final runner in _runners.values) {
      runner.linkClosed();
    }
  }

  /// Tells the run's runner that the caller ended the run, or has shown
  /// the outcome the runner reported ([ProgramRunner.runEnded]).
  void runEnded() => _reportingRunner()?.runEnded();

  /// The runner whose run [runStatus] describes: one with a run in
  /// progress, which becomes the active runner, or else the active one.
  ProgramRunner? _reportingRunner() {
    final active = _activeRunner;
    if (active != null && active.status.inProgress) return active;
    for (final runner in _runners.values) {
      if (runner.status.inProgress) return _activeRunner = runner;
    }
    return active;
  }

  /// Resets the active runner and forgets it, so the next control request
  /// routes by the connected backend.
  void reset() {
    _activeRunner?.reset();
    _activeRunner = null;
  }

  /// Stops every runner following its controller
  /// ([ProgramRunner.dispose]). The use case is not used again.
  void dispose() {
    for (final runner in _runners.values) {
      runner.dispose();
    }
  }

  /// Pause program execution.
  Future<Result<ProgramControlResult, ProgramError>> pauseProgram() =>
      _control('pause', (runner) => runner.pause());

  /// Resume program execution.
  Future<Result<ProgramControlResult, ProgramError>> resumeProgram() =>
      _control('resume', (runner) => runner.resume());

  /// Acknowledge a manual tool change, completing the M6 handshake
  /// (§spec:linuxcnc-display-supplant).
  Future<Result<ProgramControlResult, ProgramError>> confirmToolChange() =>
      _control('confirm tool change', (runner) => runner.confirmToolChange());

  /// Stop program execution.
  Future<Result<ProgramControlResult, ProgramError>> stopProgram() =>
      _control('stop', (runner) => runner.stop());

  /// Who paces a program on the connected backend, or null when
  /// disconnected.
  Future<ProgramPacing?> _connectedPacing() async {
    final backend = await _communicationRepository.getConnectionBackend();
    return backend?.programPacing;
  }

  /// Apply [request] to the active run's runner, or to the connected
  /// backend's runner when no run is active, and map a refusal to a
  /// [ProgramError].
  Future<Result<ProgramControlResult, ProgramError>> _control(
    String action,
    Future<bool> Function(ProgramRunner runner) request,
  ) async {
    final runner = _activeRunner ?? _runners[await _connectedPacing()];
    final accepted = runner != null && await request(runner);
    if (!accepted) {
      return const Result.failure(
        ProgramError(
          type: .communicationFailed,
          message: 'Failed to send program control command to machine',
        ),
      );
    }

    return Result.success(ProgramControlResult(commandSent: action));
  }
}

/// Result of starting program execution: the run the start began.
class StartProgramResult {
  /// What the run consists of, as its runner planned it.
  final ProgramRunPlan plan;

  /// Where the run stood as the start returned ([ProgramRunner.status]):
  /// running when the start itself set the program going, starting when
  /// the controller has yet to confirm it.
  final RunStatus status;

  const StartProgramResult({
    required this.plan,
    this.status = const RunRunning(),
  });
}

/// Result of program control operations (pause/resume/stop)
class ProgramControlResult {
  final String commandSent;

  const ProgramControlResult({required this.commandSent});
}

/// Disposes [useCase] when its composition root lets it go.
void disposeProgramExecutionUseCase(ProgramExecutionUseCase useCase) =>
    useCase.dispose();
