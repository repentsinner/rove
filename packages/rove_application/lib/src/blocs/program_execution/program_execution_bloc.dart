import 'dart:async';
import 'dart:collection';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart' show Point;
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';
import 'package:rove_domain/rove_domain.dart';

import '../../services/execution_time_profile_builder.dart';
import '../../services/jog_activity.dart';
import '../../services/pre_run_validation_gate.dart';
import '../../services/status_report_watchdog.dart';
import '../../services/timer_factory.dart';
import '../../use_cases/program_execution_use_case.dart';
import '../alarm_error_metadata/alarm_error_metadata_cubit.dart';
import '../alarm_error_metadata/alarm_error_metadata_state.dart';
import '../event_journal/event_journal.dart';
import '../machine_configuration_cubit.dart';
import '../machine_coordinates_cubit.dart';
import '../machine_performance_cubit.dart';
import '../system_lifecycle/system_lifecycle_cubit.dart';
import '../system_lifecycle/system_lifecycle_state.dart';
import 'run_outcome.dart';
import 'run_state_transition.dart';

part 'program_execution_event.dart';
part 'program_execution_state.dart';

final _log = Logger('ProgramExecutionBloc');

/// BLoC for program execution.
///
/// Projects the status each run's runner reports
/// ([ProgramExecutionUseCase.runStatus], §spec:execution-pacing) onto its
/// states and the operator's tasks, without knowing who paces the run.
/// What is its own it decides itself: the start gate and a stop in
/// flight.
class ProgramExecutionBloc
    extends Bloc<ProgramExecutionEvent, ProgramExecutionState> {
  final ProgramExecutionUseCase _programExecutionUseCase;
  final UserTasksRepository _userTasksRepository;
  final EventJournal _journal;

  /// The journal subject of every run event: the next run's start closes
  /// the last run's failures.
  static const runSubject = EventSubject(EventKind.run);
  final MachinePerformanceCubit _machinePerformanceCubit;
  final SystemLifecycleCubit _systemLifecycleCubit;
  final AlarmErrorMetadataCubit _alarmErrorMetadataCubit;
  final MachineConfigurationCubit _machineConfigurationCubit;
  final PreRunValidationGate _preRunValidationGate;

  /// Whether a jog is active, which refuses a start (§spec:jogging).
  final JogActivity _jogActivity;

  /// The owner of the machine position, which a start records as the
  /// run's start.
  final MachineCoordinatesCubit _machineCoordinatesCubit;

  /// The machine position where the run this bloc started began, held
  /// while the state keeps the run ([ProgramExecutionState.keepsRun]).
  Point? _runStart;

  /// The position the start gate read, set only while the start it passed
  /// emits the state that begins its run.
  Point? _gateStart;

  /// Whether a start this bloc's gate passed is emitting the state that
  /// begins its run, set as [_gateStart] is, whether or not a position
  /// was known.
  bool _gateStarting = false;

  /// Whether one link has carried the run in progress from this bloc's own
  /// start, reporting throughout. A run projected from the controller began
  /// where no one watched, and a transport that went stale left a gap.
  bool _runObservedWhole = false;

  /// Whether the app has observed the run in progress whole, so its elapsed
  /// time is a value the app measured (§spec:derived-state, evidence an
  /// event states). False with no run in progress.
  bool get runObservedWhole => _runObservedWhole && _inProgress(state);

  /// Whether [state] is a run in progress, as opposed to one that has
  /// ended or not begun.
  static bool _inProgress(ProgramExecutionState state) => switch (state) {
    ProgramExecutionStarting() ||
    ProgramExecutionRunning() ||
    ProgramExecutionPaused() ||
    ProgramExecutionToolChange() ||
    ProgramExecutionAborting() => true,
    ProgramExecutionInitial() ||
    ProgramExecutionIdle() ||
    ProgramExecutionStopping() ||
    ProgramExecutionStopped() ||
    ProgramExecutionInterrupted() ||
    ProgramExecutionError() ||
    ProgramExecutionCompleted() => false,
  };

  /// The machine position, in machine coordinates, where the run the
  /// state keeps began, or null with no such run (§spec:pre-run-validation).
  ///
  /// A start records the position at the gate, where the validation
  /// verdict's start position equals it. The run's owner publishes it, so
  /// the scene and validation place the program from one value. A run
  /// projected from the controller on reconnect began where no one
  /// recorded, so its start is unknown.
  Point? get runStartPosition => _runStart;
  final TimerFactory _timerFactory;

  /// Publishes transport staleness, which leaves a gap in what this bloc
  /// observed of a run. Null where nothing watches the transport, which is
  /// then never stale.
  final StatusReportWatchdog? _watchdog;
  StreamSubscription<MachinePerformanceState>? _performanceSubscription;
  StreamSubscription<SystemLifecycleState>? _lifecycleSubscription;
  StreamSubscription<bool>? _watchdogSubscription;
  StreamSubscription<void>? _runStatusSubscription;

  StreamSubscription<StreamingProgress>? _progressSubscription;
  StreamSubscription<GCodeFile?>? _selectionSubscription;
  Timer? _completionTimer;

  /// What the start of the run in progress returned: the plan of the run
  /// it began, which the state takes once the run's status shows it under
  /// way. Held while the state keeps the run
  /// ([ProgramExecutionState.keepsRun]).
  StartProgramResult? _started;

  /// The run time profile (§spec:execution-time-estimation), held with the
  /// program and machine definition it was built from. [timeProfileFor]
  /// reads it.
  final RunTimeProfileMemo _timeProfile = RunTimeProfileMemo();

  /// The executing line the controller reports, read from
  /// [MachinePerformanceCubit], which holds it as a fact of the open link
  /// (§spec:derived-state). A run first shown already under way (one its
  /// runner took up on reconnect) seeds the cursor from it.
  LineNumberUpdate get _reportedLine =>
      switch (_machinePerformanceCubit.state) {
        MachinePerformanceUpdated(:final executingLine) => executingLine,
        MachinePerformanceInitial() => const LineNumberUpdate(lineNumber: null),
      };

  /// Line indices of streaming errors already reported as UserTasks.
  /// Prevents duplicate reporting when the cumulative error list is
  /// re-emitted on each progress update.
  final Set<int> _reportedStreamingErrorLines = {};

  /// Timeout duration after streaming completes before surfacing a UserTask.
  /// Configurable via constructor for testability.
  final Duration completionTimeout;

  ProgramExecutionBloc({
    required ProgramExecutionUseCase programExecutionUseCase,
    required UserTasksRepository userTasksRepository,
    required EventJournal eventJournal,
    required MachinePerformanceCubit machinePerformanceCubit,
    required SystemLifecycleCubit systemLifecycleCubit,
    required AlarmErrorMetadataCubit alarmErrorMetadataCubit,
    required MachineConfigurationCubit machineConfigurationCubit,
    required JogActivity jogActivity,
    PreRunValidationGate? preRunValidationGate,
    required MachineCoordinatesCubit machineCoordinatesCubit,
    StatusReportWatchdog? watchdog,
    Stream<GCodeFile?>? selectionChanges,
    TimerFactory timerFactory = const DefaultTimerFactory(),
    this.completionTimeout = const Duration(seconds: 30),
  }) : _programExecutionUseCase = programExecutionUseCase,
       _userTasksRepository = userTasksRepository,
       _journal = eventJournal,
       _machinePerformanceCubit = machinePerformanceCubit,
       _systemLifecycleCubit = systemLifecycleCubit,
       _alarmErrorMetadataCubit = alarmErrorMetadataCubit,
       _machineConfigurationCubit = machineConfigurationCubit,
       _jogActivity = jogActivity,
       _preRunValidationGate = preRunValidationGate ?? PreRunValidationGate(),
       _machineCoordinatesCubit = machineCoordinatesCubit,
       _timerFactory = timerFactory,
       _watchdog = watchdog,
       super(const ProgramExecutionInitial()) {
    on<ProgramExecutionStartRequested>(_onStartRequested);
    on<ProgramExecutionPauseRequested>(_onPauseRequested);
    on<ProgramExecutionResumeRequested>(_onResumeRequested);
    on<ProgramExecutionStopRequested>(_onStopRequested);
    on<_StreamingProgressUpdated>(_onProgressUpdated);
    on<_ProgramFeedEnded>(_onProgramFeedEnded);
    on<ProgramLineNumberUpdated>(_onLineNumberUpdated);
    on<_RunStatusChanged>(_onRunStatusChanged);
    on<_MachineStateChanged>(_onMachineStateChanged);
    on<ProgramExecutionToolChangeConfirmed>(_onToolChangeConfirmed);
    on<_CompletionTimeoutExpired>(_onCompletionTimeoutExpired);
    on<_LinkClosed>(_onLinkClosed);
    on<_StopObserved>(_onStopObserved);
    on<_StopWindowElapsed>(_onStopWindowElapsed);
    on<_SelectionChanged>(_onSelectionChanged);
    // The program on screen keys the last run's record
    // (§spec:derived-state, run records).
    _selectionSubscription = selectionChanges?.listen(
      (program) => add(_SelectionChanged(program)),
    );

    _subscribeToPerformanceUpdates();
    _subscribeToMachineState();
    _subscribeToRunStatus();
    _subscribeToWatchdog();
  }

  /// Returns the run time profile of [program] under the current machine
  /// definition (§spec:execution-time-estimation).
  ///
  /// The bloc owns this derivation, so the Run Job panel reads it here each
  /// time it recomputes, for the selected program and for the program a
  /// run holds (§spec:memoized-derivations). A run state carries no
  /// profile, because a definition that arrives during the run would not
  /// reach a copy. Null when [program] is absent, the rapid rate is
  /// unknown, or the program has no motion.
  ExecutionTimeProfile? timeProfileFor(GCodeFile? program) => _timeProfile
      .profileFor(program, switch (_machineConfigurationCubit.state) {
        MachineConfigurationUpdated(:final definition) => definition,
        MachineConfigurationInitial() => null,
      });

  /// Whether [next] is a valid transition from [current].
  ///
  /// Exhaustive switch on sealed [ProgramExecutionState] — adding a new
  /// subtype without updating this function is a compile error.
  @visibleForTesting
  static bool isValidTransition(
    ProgramExecutionState current,
    ProgramExecutionState next,
  ) => switch (current) {
    // Initial/Idle → Running/Paused: a run its runner took up from the
    // controller (§spec:execution-pacing) — a reconnect onto an
    // already-running or paused job enters the run state directly, without
    // a local start.
    // → Stopping from a state with no run: a Stop sent to the controller
    // for motion no run of Rove's owns (§spec:program-execution "Run
    // Control Routing").
    ProgramExecutionInitial() =>
      next is ProgramExecutionIdle ||
          next is ProgramExecutionStarting ||
          next is ProgramExecutionRunning ||
          next is ProgramExecutionPaused ||
          next is ProgramExecutionStopping,
    ProgramExecutionIdle() =>
      next is ProgramExecutionStarting ||
          next is ProgramExecutionRunning ||
          next is ProgramExecutionPaused ||
          next is ProgramExecutionStopping,
    // Starting → Idle: a start the controller refused
    // (§spec:execution-pacing) returns to a startable state. Starting → Paused:
    // a start the controller confirmed but immediately holds. Starting →
    // Error: an e-stop ends the start.
    ProgramExecutionStarting() =>
      next is ProgramExecutionRunning ||
          next is ProgramExecutionPaused ||
          next is ProgramExecutionStopping ||
          next is ProgramExecutionIdle ||
          next is ProgramExecutionError ||
          next is ProgramExecutionInterrupted,
    ProgramExecutionRunning() =>
      next is ProgramExecutionRunning ||
          next is ProgramExecutionPaused ||
          next is ProgramExecutionToolChange ||
          next is ProgramExecutionStopping ||
          next is ProgramExecutionCompleted ||
          next is ProgramExecutionAborting ||
          next is ProgramExecutionError ||
          next is ProgramExecutionInterrupted,
    // Aborting → Stopping: Stop is honoured while committed motion drains.
    ProgramExecutionAborting() =>
      next is ProgramExecutionAborting ||
          next is ProgramExecutionStopping ||
          next is ProgramExecutionError ||
          next is ProgramExecutionInterrupted,
    ProgramExecutionToolChange() =>
      next is ProgramExecutionToolChange ||
          next is ProgramExecutionRunning ||
          next is ProgramExecutionStopping ||
          next is ProgramExecutionError ||
          next is ProgramExecutionInterrupted,
    ProgramExecutionPaused() =>
      next is ProgramExecutionPaused ||
          next is ProgramExecutionRunning ||
          next is ProgramExecutionStopping ||
          next is ProgramExecutionError ||
          next is ProgramExecutionInterrupted,
    ProgramExecutionStopping() => next is ProgramExecutionStopped,
    // Stopped → Stopped: the controller confirms a stop after its window.
    ProgramExecutionStopped() =>
      next is ProgramExecutionIdle ||
          next is ProgramExecutionStopped ||
          next is ProgramExecutionStopping,
    ProgramExecutionCompleted() =>
      next is ProgramExecutionIdle || next is ProgramExecutionStopping,
    ProgramExecutionError() =>
      next is ProgramExecutionIdle || next is ProgramExecutionStopping,
    ProgramExecutionInterrupted() =>
      next is ProgramExecutionIdle || next is ProgramExecutionStopping,
  };

  void _emitValidated(
    Emitter<ProgramExecutionState> emit,
    ProgramExecutionState nextState,
  ) {
    if (isValidTransition(state, nextState)) {
      emit(nextState);
      if (_endsRun(nextState)) _settleEnded(emit, nextState);
      return;
    }
    assert(
      false,
      'Invalid ProgramExecutionBloc transition: '
      '${state.runtimeType} → ${nextState.runtimeType}',
    );
    _log.warning(
      'Invalid ProgramExecutionBloc transition: '
      '${state.runtimeType} → ${nextState.runtimeType}',
    );
  }

  /// Whether [next] ends the run: completed, stopped and confirmed, failed,
  /// or interrupted. A stop the controller has not confirmed is still a
  /// run in progress, because the machine may still be moving.
  static bool _endsRun(ProgramExecutionState next) => switch (next) {
    ProgramExecutionCompleted() ||
    ProgramExecutionError() ||
    ProgramExecutionInterrupted() ||
    ProgramExecutionStopped(confirmed: true) => true,
    _ => false,
  };

  /// Publishes how the run ended, and returns the run's state to idle
  /// (§spec:derived-state, run outcomes). The outcome is an event, so no
  /// state holds it: the panel shows the owner's program counter, and a
  /// start runs from the top.
  void _settleEnded(
    Emitter<ProgramExecutionState> emit,
    ProgramExecutionState ended,
  ) {
    final outcome = runOutcomeOf(
      ended,
      abortReported: _journal.holdsTask(UserTaskIds.programExecutionAborted),
    );
    if (outcome != null) _journal.publish(outcome);
    // The run is over whoever ended it, and its runner reports none.
    _programExecutionUseCase.runEnded();
    // A run is interrupted only when its link closes, and a closed link
    // leaves the run where a first connection finds it, as the link-close
    // path does for every other phase.
    emit(
      ended is ProgramExecutionInterrupted
          ? const ProgramExecutionInitial()
          : const ProgramExecutionIdle(),
    );
  }

  /// Whether the machine is operational and idle (one term of the start gate).
  ///
  /// Checks machine state only. The validation term of the gate — no blocking
  /// pre-run findings unless overridden — is enforced separately in
  /// [_onStartRequested] via [_preRunValidationGate], because the override is
  /// a per-request intent (§spec:program-execution).
  bool _canStartJob() {
    final lifecycle = _systemLifecycleCubit.state.lifecycle;
    if (lifecycle case SystemLifecycleOperational(:final capabilities)) {
      return capabilities.contains(MachineCapability.canRunProgram);
    }

    return false;
  }

  /// Whether a start passed the gate and has not yet shown its run in the
  /// state. The start awaits the program before it emits, and a jog
  /// decided in that wait would go out ahead of the run's first line.
  bool _startPending = false;

  /// Whether the run excludes a jog (§spec:jogging): from the moment a
  /// start passes the gate, when who paces its run is not yet known, and
  /// then as the run's runner says.
  bool get runExcludesJog =>
      _startPending || _programExecutionUseCase.runExcludesJog;

  /// The run phase the start gate reads: starting from the moment a start
  /// passes the gate, then the phase of the state.
  RunPhase get _runPhase =>
      _startPending ? RunPhase.starting : runPhaseOf(state);

  late final StreamController<StartRefusal?> _startRefusalChanges =
      StreamController<StartRefusal?>.broadcast(
        sync: true,
        onListen: _watchStartFacts,
        onCancel: _unwatchStartFacts,
      );
  List<StreamSubscription<Object?>> _startFactSources = const [];
  StartRefusal? _lastStartRefusal;

  /// Emits [startRefusal] each time it changes, so a start control follows
  /// every fact the gate reads without listing them itself: the run phase,
  /// a start past the gate, the lifecycle, the configuration, the jog
  /// activity, the selection, and the validation gate
  /// (§spec:state-management). The facts are watched while the stream has
  /// a listener.
  Stream<StartRefusal?> get startRefusalChanges => _startRefusalChanges.stream;

  void _watchStartFacts() {
    _lastStartRefusal = startRefusal;
    _startFactSources = [
      stream.listen((_) => _publishStartRefusal()),
      _systemLifecycleCubit.stream.listen((_) => _publishStartRefusal()),
      _machineConfigurationCubit.stream.listen((_) => _publishStartRefusal()),
      _jogActivity.changes.listen((_) => _publishStartRefusal()),
      _programExecutionUseCase.selectedProgramChanges.listen(
        (_) => _publishStartRefusal(),
      ),
    ];
    _preRunValidationGate.onChanged = _publishStartRefusal;
  }

  void _unwatchStartFacts() {
    _preRunValidationGate.onChanged = null;
    for (final source in _startFactSources) {
      unawaited(source.cancel());
    }
    _startFactSources = const [];
  }

  void _publishStartRefusal() {
    if (isClosed || !_startRefusalChanges.hasListener) return;
    final refusal = startRefusal;
    if (refusal == _lastStartRefusal) return;
    _lastStartRefusal = refusal;
    _startRefusalChanges.add(refusal);
  }

  /// Why a start request is refused now, null when one would start
  /// (§spec:program-execution).
  ///
  /// The start handler refuses by it and every start control reads it, so
  /// a control is enabled exactly when its request would start
  /// (§spec:state-management). The validation override is a decision
  /// [PreRunValidationCubit] owns and publishes to the gate.
  StartRefusal? get startRefusal => ProgramExecutionPolicy.refuseStart(
    // The phase includes a start already past the gate, so a second
    // request while the first awaits its program is refused.
    phase: _runPhase,
    configurationOwed: _systemLifecycleCubit.state.initializationOwed,
    reportInches:
        _machineConfigurationCubit.currentConfiguration?.reportInches ?? false,
    // The lifecycle withholds the capability while the configuration
    // is owed or the controller reports inches. The gate asks what the
    // controller reports, so it can name the alarm, the settings or the
    // inch reports, whichever stands in the way.
    canRunProgram:
        _canStartJob() ||
        _systemLifecycleCubit.state.withheldCapabilities.contains(
          MachineCapability.canRunProgram,
        ),
    jogActive: _jogActivity.active,
    // The selection is read in this synchronous step, so the program the
    // gate checks is the program the start runs.
    selectedProgram: _programExecutionUseCase.selectedProgram,
    // The gate names no program when the verdict's inputs have changed
    // since it was computed, so a start refuses a verdict not yet redone.
    validatedProgram: _preRunValidationGate.validatedProgram,
    validationBlocksStart: _preRunValidationGate.state.startBlocked,
  );

  Future<void> _onStartRequested(
    ProgramExecutionStartRequested event,
    Emitter<ProgramExecutionState> emit,
  ) async {
    // The start gate: the policy decides, and this handler reports the
    // refusal.
    switch (startRefusal) {
      case StartRefusal.notIdle:
        _publishRunFailure(
          UserTaskFactory.programExecutionInvalidState('start program'),
        );
        return;
      case StartRefusal.configurationOwed:
        _publishRunFailure(UserTaskFactory.programExecutionConfigurationOwed());
        return;
      case StartRefusal.inchReports:
        _publishRunFailure(UserTaskFactory.programExecutionInchReports());
        return;
      case StartRefusal.jogActive:
        _publishRunFailure(UserTaskFactory.programExecutionWaitsForJog());
        return;
      case StartRefusal.machineNotReady:
        _publishRunFailure(UserTaskFactory.programExecutionAlarmGated());
        return;
      case StartRefusal.programNotValidated:
        // The validation state shows the program being read, and a program
        // that could not be read has its own task.
        _log.warning('Start blocked: no validation verdict for the program');
        return;
      case StartRefusal.validationBlocked:
        // The independent validation UserTask already carries the
        // citation — no additional task here.
        _log.warning('Start blocked: pre-run validation gates cycle-start');
        return;
      case null:
        break;
    }

    // A start over the last run's record ends the record, as an attempt
    // again ends an event task (§spec:derived-state, run records).
    if (runPhaseOf(state) == RunPhase.ended) _endRecord(emit);

    _reportedStreamingErrorLines.clear();
    _closeRunFailures('Started another run');

    // Set in the same synchronous step as the gate, so no jog decided after
    // the gate passed sees the machine free (§spec:jogging). It holds until
    // the state shows the run or the start fails.
    _startPending = true;
    _publishStartRefusal();
    // Read in the gate's step, where the verdict's start position is the
    // machine position.
    final start = _machineCoordinatesCubit.state.machinePosition;
    try {
      await _startAfterGate(emit, start);
    } finally {
      _startPending = false;
      // A start that failed leaves the state as it was, so nothing else
      // announces that the gate is open again.
      _publishStartRefusal();
    }
  }

  /// Starts the program once [_onStartRequested] has passed the gate, as a
  /// run that began at [start].
  Future<void> _startAfterGate(
    Emitter<ProgramExecutionState> emit,
    Point? start,
  ) async {
    final result = await _programExecutionUseCase.startProgram();

    if (result.isSuccess) {
      final startResult = result.value;
      final now = DateTime.now();

      // The run this emission begins is the one the gate passed, so it
      // takes the start the gate read ([onChange]).
      _started = startResult;
      _gateStart = start;
      _gateStarting = true;
      _emitValidated(
        emit,
        ProgramExecutionStarting(
          programFile: startResult.plan.program,
          startTime: now,
        ),
      );
      _gateStart = null;
      _gateStarting = false;

      // The run's runner says whether the start set the program going
      // (§spec:execution-pacing). A sender has fed the first line, so its
      // run is running. A controller that accepted a run request has not
      // necessarily begun, so that run stays Starting until its runner
      // reports the interpreter executing, or the start refused.
      _applyRunStatus(emit, startResult.status, at: now);

      // The progress of the run's feed. A run with no feed reports none.
      await _progressSubscription?.cancel();
      _progressSubscription = startResult.plan.progress.listen(
        (progress) => add(_StreamingProgressUpdated(progress)),
        onError: (Object error) {
          switch (error) {
            case ProgramFeedEnded():
              add(_ProgramFeedEnded(error));
            case TransportFailure():
              _log.warning(
                'Streaming transport failure: '
                '${error.message}',
                error.cause,
              );
            case ProtocolFailure():
              _log.warning(
                'Streaming protocol failure: '
                '${error.message}',
                error.cause,
              );
            case CommandRejection():
              _log.warning('Streaming command rejected: ${error.message}');
            default:
              _log.warning('Streaming error: $error');
          }
        },
      );
    } else {
      final error = result.error;
      _publishRunFailure(
        UserTaskFactory.programExecutionStartFailed(error.message),
      );
    }
  }

  void _onProgressUpdated(
    _StreamingProgressUpdated event,
    Emitter<ProgramExecutionState> emit,
  ) {
    final currentState = state;

    switch (currentState) {
      case ProgramExecutionRunning():
        final enrichedErrors = _enrichErrors(event.progress.errors);
        _emitValidated(
          emit,
          currentState.copyWith(
            commandsSent: event.progress.commandsSent,
            commandsAcknowledged: event.progress.commandsAcknowledged,
            streamingErrors: enrichedErrors,
            lastUpdate: DateTime.now(),
            currentLineIndex: ProgramExecutionPolicy.furthestLineIndex(
              event.progress.executingLineIndex,
              current: currentState.currentLineIndex,
            ),
          ),
        );
        _reportNewStreamingErrors(enrichedErrors);

      case ProgramExecutionToolChange():
        // Streaming is paused, but replies to lines read before the change
        // still arrive, and the progress display shows them. No rule reads
        // these counts: the link's record owns the unanswered lines.
        final lineIndex = ProgramExecutionPolicy.furthestLineIndex(
          event.progress.executingLineIndex,
          current: currentState.currentLineIndex,
        );
        if (lineIndex == currentState.currentLineIndex &&
            event.progress.commandsSent == currentState.commandsSent &&
            event.progress.commandsAcknowledged ==
                currentState.commandsAcknowledged) {
          return;
        }
        _emitValidated(
          emit,
          ProgramExecutionToolChange(
            programFile: currentState.programFile,
            totalCommands: currentState.totalCommands,
            commandsSent: event.progress.commandsSent,
            commandsAcknowledged: event.progress.commandsAcknowledged,
            streamingErrors: currentState.streamingErrors,
            startTime: currentState.startTime,
            currentLineIndex: lineIndex,
            reportedLines: currentState.reportedLines,
            programLines: currentState.programLines,
            commandToMotionIndex: currentState.commandToMotionIndex,
            totalMotionCommands: currentState.totalMotionCommands,
            targetToolNumber: currentState.targetToolNumber,
            preChangePosition: currentState.preChangePosition,
          ),
        );

      default:
        return;
    }
  }

  /// Report streaming errors as UserTasks, skipping already-reported ones.
  void _reportNewStreamingErrors(List<StreamingError> errors) {
    for (final error in errors) {
      if (_reportedStreamingErrorLines.contains(error.lineIndex)) continue;
      _reportedStreamingErrorLines.add(error.lineIndex);
      _publishRunFailure(
        UserTaskFactory.streamingError(
          lineIndex: error.lineIndex,
          errorCode: error.errorCode,
          commandText: error.commandText,
          errorDescription: error.description,
        ),
      );
    }
  }

  /// Enrich streaming errors with descriptions from $EE metadata.
  List<StreamingError> _enrichErrors(List<StreamingError> errors) {
    if (errors.isEmpty) return errors;

    final metadataState = _alarmErrorMetadataCubit.state;
    if (metadataState is! AlarmErrorMetadataLoaded) return errors;

    final errorMetadata = metadataState.errorMetadata;
    if (errorMetadata.isEmpty) return errors;

    return errors.map((error) {
      if (error.description != null) return error;
      final metadata = errorMetadata[error.errorCode];
      if (metadata?.description case final description?) {
        return error.withDescription(description);
      }

      return error;
    }).toList();
  }

  /// Ends the run in [ProgramExecutionError] at the line the feed stopped
  /// at, and reports the abort task. The feed has already stopped, and
  /// the program is not complete, so the run is not left to end as an
  /// ordinary stop when the machine goes idle.
  void _onProgramFeedEnded(
    _ProgramFeedEnded event,
    Emitter<ProgramExecutionState> emit,
  ) {
    final run = runInProgress(state);
    if (run == null) return;

    final ending = event.ending;
    _log.severe('Feed ended at line ${ending.lineIndex} — entering Error');
    _cleanupStreaming();
    _cancelCompletionTimer();
    _publishRunFailure(
      UserTaskFactory.programExecutionAborted(
        sourceLine: null,
        controllerMessage: ending.reason,
      ),
    );
    _emitValidated(
      emit,
      ProgramExecutionError(
        programFile: run.programFile,
        lineReached: ending.lineIndex,
        // A refused line is among the run's streaming errors already.
        errorCount:
            run.errorCount +
            switch (ending) {
              ProgramLineRefused() => 0,
              ProgramLineNotSent() => 1,
            },
        startTime: run.startTime,
      ),
    );
  }

  Future<void> _onPauseRequested(
    ProgramExecutionPauseRequested event,
    Emitter<ProgramExecutionState> emit,
  ) async {
    final currentState = state;

    // Only allow pausing from running state
    if (currentState is! ProgramExecutionRunning) {
      _publishRunFailure(
        UserTaskFactory.programExecutionInvalidState('pause program'),
      );

      return;
    }

    final result = await _programExecutionUseCase.pauseProgram();

    if (result.isSuccess) {
      _applyRunStatus(emit, _programExecutionUseCase.runStatus);
    } else {
      final error = result.error;
      _publishRunFailure(
        UserTaskFactory.programExecutionPauseFailed(error.message),
      );
    }
  }

  Future<void> _onResumeRequested(
    ProgramExecutionResumeRequested event,
    Emitter<ProgramExecutionState> emit,
  ) async {
    final currentState = state;
    final route = _controlRoutes(currentState).resume;

    if (route == ControlRoute.controller) {
      _logControllerControl('resume');
      final result = await _programExecutionUseCase.resumeProgram();
      if (!result.isSuccess) {
        _publishRunFailure(
          UserTaskFactory.programExecutionResumeFailed(result.error.message),
        );
      }

      return;
    }
    if (route == ControlRoute.run && currentState is ProgramExecutionRunning) {
      // The controller holds a run that reads running: release the hold,
      // and the run goes on as it was.
      final result = await _programExecutionUseCase.resumeProgram();
      if (!result.isSuccess) {
        _publishRunFailure(
          UserTaskFactory.programExecutionResumeFailed(result.error.message),
        );
      }

      return;
    }
    if (route != ControlRoute.run || currentState is! ProgramExecutionPaused) {
      _publishRunFailure(
        UserTaskFactory.programExecutionInvalidState('resume program'),
      );

      return;
    }

    final result = await _programExecutionUseCase.resumeProgram();

    if (result.isSuccess) {
      _applyRunStatus(emit, _programExecutionUseCase.runStatus);
    } else {
      final error = result.error;
      _publishRunFailure(
        UserTaskFactory.programExecutionResumeFailed(error.message),
      );
    }
  }

  Future<void> _onStopRequested(
    ProgramExecutionStopRequested event,
    Emitter<ProgramExecutionState> emit,
  ) async {
    final currentState = state;
    final route = _controlRoutes(currentState).stop;

    switch (route) {
      case ControlRoute.inFlight:
        _log.fine('Stop requested while a stop is in flight; nothing sent');
        return;
      case ControlRoute.refused:
        _publishRunFailure(
          UserTaskFactory.programExecutionInvalidState('stop program'),
        );
        return;
      case ControlRoute.controller:
        _logControllerControl('stop');
      case ControlRoute.run:
        break;
    }
    final run = route == ControlRoute.run ? runInProgress(currentState) : null;
    final now = DateTime.now();

    _stopSending = true;
    final Result<ProgramControlResult, ProgramError> result;
    try {
      result = await _programExecutionUseCase.stopProgram();
    } finally {
      _stopSending = false;
    }
    if (!result.isSuccess) {
      // Nothing is in flight, so Stop stays available to try again.
      _publishRunFailure(
        UserTaskFactory.programExecutionStopFailed(result.error.message),
      );
      return;
    }

    _cleanupStreaming();
    _cancelCompletionTimer();
    // The run went on while the stop was written, so the line it reached
    // is read from the state as it stands, not as the request found it.
    final written = run == null ? null : runInProgress(state);
    _pendingStop = (
      programFile: run?.programFile,
      elapsedTime: run == null ? Duration.zero : now.difference(run.startTime),
      lineReached: written?.lineReached ?? run?.lineReached,
      reportedLines: _reportedLinesOf(currentState),
      errorCount: run?.errorCount ?? 0,
      restore: run == null ? currentState : null,
    );
    _emitValidated(
      emit,
      ProgramExecutionStopping(programFile: run?.programFile, stopTime: now),
    );
    _stopWindowTimer?.cancel();
    _stopWindowTimer = Timer(
      _stopWindow,
      () => add(const _StopWindowElapsed()),
    );
    final latest = _systemLifecycleCubit.state.lifecycle;
    if (!latest.isLinkOpen ||
        !ProgramExecutionPolicy.machineInMotion(latest.activityState)) {
      _settleStop(emit, confirmed: true);
    }
  }

  /// Whether a stop is being written. The Stopping state lands once the
  /// write succeeds, and a request decided in the meantime is decided as
  /// if it had.
  bool _stopSending = false;

  /// Where a Stop and a Resume go now ([runControlRoutes]), reading a stop
  /// still being written as in flight.
  ({ControlRoute stop, ControlRoute resume}) _controlRoutes(
    ProgramExecutionState execution,
  ) {
    final lifecycle = _systemLifecycleCubit.state.lifecycle;
    return _stopSending
        ? runControlRoutesWhileStopping(
            activity: lifecycle.activityState,
            capabilities: lifecycle.capabilities,
          )
        : runControlRoutes(
            execution: execution,
            activity: lifecycle.activityState,
            capabilities: lifecycle.capabilities,
          );
  }

  /// How long a stop counts as in flight when the controller does not show
  /// the machine at rest. Past it the stop is reported unconfirmed and Stop
  /// goes out again, so a stop the controller missed never leaves Stop
  /// dead.
  static const Duration _stopWindow = Duration(seconds: 2);

  /// What a stop in flight ends in once the controller shows rest. [restore]
  /// is the state to return to after a stop sent with no run of Rove's,
  /// null when the stop ended a run.
  ///
  /// The machine moves on until the stop lands, so [lineReached] follows
  /// the line the controller reports through the stop, mapped by
  /// [reportedLines], and is the resting line once the stop settles
  /// (§spec:program-execution).
  ({
    GCodeFile? programFile,
    Duration elapsedTime,
    int? lineReached,
    ReportedLines reportedLines,
    int errorCount,
    ProgramExecutionState? restore,
  })?
  _pendingStop;
  Timer? _stopWindowTimer;

  void _clearPendingStop() {
    _pendingStop = null;
    _stopWindowTimer?.cancel();
    _stopWindowTimer = null;
  }

  /// Ends the stop in flight: at rest when [confirmed], otherwise as a stop
  /// the controller may have missed, which a later report of rest confirms.
  void _settleStop(
    Emitter<ProgramExecutionState> emit, {
    required bool confirmed,
  }) {
    final pending = _pendingStop;
    final current = state;
    if (pending == null) return;
    final awaitingConfirmation =
        current is ProgramExecutionStopped && !current.confirmed;
    if (current is! ProgramExecutionStopping && !awaitingConfirmation) {
      _clearPendingStop();
      return;
    }
    if (!confirmed) {
      if (awaitingConfirmation) return;
      _stopWindowTimer = null;
      _log.warning('Stop not confirmed: the controller still reports motion');
      _emitValidated(
        emit,
        ProgramExecutionStopped(
          programFile: pending.programFile,
          elapsedTime: pending.elapsedTime,
          lineReached: pending.lineReached,
          errorCount: pending.errorCount,
          confirmed: false,
        ),
      );
      return;
    }
    _clearPendingStop();
    final restore = pending.restore;
    if (restore != null) {
      // The stop ended no run, so the state it was sent from comes back.
      // A teardown outside the program state machine, as Reset is.
      emit(restore);
      return;
    }
    _emitValidated(
      emit,
      ProgramExecutionStopped(
        programFile: pending.programFile,
        elapsedTime: pending.elapsedTime,
        lineReached: pending.lineReached,
        errorCount: pending.errorCount,
      ),
    );
  }

  void _onStopObserved(
    _StopObserved event,
    Emitter<ProgramExecutionState> emit,
  ) => _settleStop(emit, confirmed: true);

  void _onStopWindowElapsed(
    _StopWindowElapsed event,
    Emitter<ProgramExecutionState> emit,
  ) {
    final lifecycle = _systemLifecycleCubit.state.lifecycle;
    _settleStop(
      emit,
      confirmed:
          !lifecycle.isLinkOpen ||
          !ProgramExecutionPolicy.machineInMotion(lifecycle.activityState),
    );
  }

  /// Logs a Resume or Stop ([action]) sent to the controller alone, for
  /// motion no run of Rove's owns ([ControlRoute.controller]).
  void _logControllerControl(String action) => _log.warning(
    'Controller $action sent with no run tracked '
    '(run: ${state.runtimeType}, activity: '
    '${_systemLifecycleCubit.state.lifecycle.activityState})',
  );

  /// Ends the last run's record and returns to Idle: a start over a
  /// finished run and a change of program end it.
  void _endRecord(Emitter<ProgramExecutionState> emit) {
    _cleanupStreaming();
    _cancelCompletionTimer();
    _clearPendingStop();
    _reportedStreamingErrorLines.clear();
    _programExecutionUseCase.reset();
    _closeRunFailures("Ended the last run's record");
    if (state is! ProgramExecutionIdle) emit(const ProgramExecutionIdle());
  }

  /// Ends the last run's record once the program on screen is not the
  /// program it ran (§spec:derived-state, run records).
  ///
  /// A run in progress is left alone: what a change of program means for
  /// it is the run's decision, not the record's.
  void _onSelectionChanged(
    _SelectionChanged event,
    Emitter<ProgramExecutionState> emit,
  ) {
    final phase = runPhaseOf(state);
    if (phase != RunPhase.ended && phase != RunPhase.interrupted) return;
    final ran = _programOfRecord(state);
    final shown = event.program;
    if (ran != null && shown != null && ran.isSameProgramAs(shown)) return;
    _endRecord(emit);
  }

  /// The program a finished or interrupted run ran.
  static GCodeFile? _programOfRecord(ProgramExecutionState state) =>
      switch (state) {
        ProgramExecutionStopped(:final programFile) => programFile,
        ProgramExecutionCompleted(:final programFile) ||
        ProgramExecutionError(:final programFile) ||
        ProgramExecutionInterrupted(:final programFile) => programFile,
        _ => null,
      };

  /// Leaves no run in progress on a closed link (§spec:derived-state,
  /// "Observable behavior at the link boundary").
  ///
  /// The runners decide what becomes of a run: one ends as interrupted,
  /// and one the controller still holds clears. The state follows the
  /// status they leave. A closed link is a teardown outside the program
  /// state machine, so a cleared run emits [ProgramExecutionInitial]
  /// directly, the seed a fresh bloc starts from.
  void _onLinkClosed(_LinkClosed event, Emitter<ProgramExecutionState> emit) {
    // An outcome its runner reported while the link was open is shown as
    // it stands, and not cleared with the link.
    final standing = _programExecutionUseCase.runStatus;
    if (!standing.inProgress) _applyRunStatus(emit, standing);

    _programExecutionUseCase.linkClosed();
    final interrupted = _programExecutionUseCase.runStatus is RunInterrupted;
    final current = state;
    // The seed state has nothing to clear, and a closed link reports more
    // than once.
    if (current is ProgramExecutionInitial) {
      if (interrupted) _programExecutionUseCase.runEnded();
      return;
    }

    final run = runInProgress(current);
    _cleanupStreaming();
    _cancelCompletionTimer();
    _reportedStreamingErrorLines.clear();
    _programExecutionUseCase.reset();
    _closeRunFailures('The link closed, ending the run');

    if (interrupted && run != null) {
      _log.warning('Link closed during a run — run interrupted');
      _emitValidated(
        emit,
        ProgramExecutionInterrupted(
          programFile: run.programFile,
          elapsedTime: DateTime.now().difference(run.startTime),
          lineReached: run.lineReached,
          errorCount: run.errorCount,
        ),
      );
      return;
    }
    emit(const ProgramExecutionInitial());
  }

  void _onLineNumberUpdated(
    ProgramLineNumberUpdated event,
    Emitter<ProgramExecutionState> emit,
  ) {
    final currentState = state;

    // The distributor fires the status change, which may pause the run or
    // start its abort, before the line of the same report, so every state
    // of a run under way takes the line. An abort's cursor follows the
    // committed motion to its resting line
    // (§spec:linuxcnc-program-execution).
    final int? lineIndex;
    switch (currentState) {
      case ProgramExecutionRunning(
            :final currentLineIndex,
            :final reportedLines,
            :final programLines,
            :final commandToMotionIndex,
          ) ||
          ProgramExecutionToolChange(
            :final currentLineIndex,
            :final reportedLines,
            :final programLines,
            :final commandToMotionIndex,
          ) ||
          ProgramExecutionAborting(
            :final currentLineIndex,
            :final reportedLines,
            :final programLines,
            :final commandToMotionIndex,
          ) ||
          ProgramExecutionPaused(
            :final currentLineIndex,
            :final reportedLines,
            :final programLines,
            :final commandToMotionIndex,
          ):
        lineIndex = ProgramExecutionPolicy.cursorAfterReport(
          current: currentLineIndex,
          reported: event.nWord,
          reportedLines: reportedLines,
          held: event.held,
          optionalStop: event.optionalStop,
          programLines: programLines,
          motionIndexByFileLine: commandToMotionIndex,
        );
        if (lineIndex == currentLineIndex) return;
      case ProgramExecutionStopping():
        _followStop(event);
        return;
      default:
        return;
    }

    _emitValidated(emit, switch (currentState) {
      ProgramExecutionRunning() => currentState.copyWith(
        currentLineIndex: lineIndex,
        lastUpdate: DateTime.now(),
      ),
      ProgramExecutionAborting() => currentState.copyWith(
        currentLineIndex: lineIndex,
      ),
      ProgramExecutionToolChange() => ProgramExecutionToolChange(
        programFile: currentState.programFile,
        totalCommands: currentState.totalCommands,
        commandsSent: currentState.commandsSent,
        commandsAcknowledged: currentState.commandsAcknowledged,
        streamingErrors: currentState.streamingErrors,
        startTime: currentState.startTime,
        currentLineIndex: lineIndex,
        reportedLines: currentState.reportedLines,
        programLines: currentState.programLines,
        commandToMotionIndex: currentState.commandToMotionIndex,
        totalMotionCommands: currentState.totalMotionCommands,
        targetToolNumber: currentState.targetToolNumber,
        preChangePosition: currentState.preChangePosition,
      ),
      ProgramExecutionPaused() => ProgramExecutionPaused(
        programFile: currentState.programFile,
        totalCommands: currentState.totalCommands,
        commandsSent: currentState.commandsSent,
        commandsAcknowledged: currentState.commandsAcknowledged,
        streamingErrors: currentState.streamingErrors,
        startTime: currentState.startTime,
        currentLineIndex: lineIndex,
        reportedLines: currentState.reportedLines,
        programLines: currentState.programLines,
        commandToMotionIndex: currentState.commandToMotionIndex,
        totalMotionCommands: currentState.totalMotionCommands,
      ),
      _ => currentState,
    });
  }

  /// Moves the line a stop in flight will name on to the line [event]
  /// reports, never back. A stop sent with no run of Rove's names none.
  void _followStop(ProgramLineNumberUpdated event) {
    final pending = _pendingStop;
    if (pending == null || pending.restore != null) return;
    final reached = ProgramExecutionPolicy.furthestLineIndex(
      pending.reportedLines.fileLineIndex(event.nWord),
      current: pending.lineReached,
    );
    if (reached == pending.lineReached) return;
    _pendingStop = (
      programFile: pending.programFile,
      elapsedTime: pending.elapsedTime,
      lineReached: reached,
      reportedLines: pending.reportedLines,
      errorCount: pending.errorCount,
      restore: pending.restore,
    );
  }

  /// How the run in [execution] reads the line numbers the controller
  /// reports. With no run there is no line to name, so the reading is not
  /// used.
  static ReportedLines _reportedLinesOf(ProgramExecutionState execution) =>
      switch (execution) {
        ProgramExecutionRunning(:final reportedLines) ||
        ProgramExecutionPaused(:final reportedLines) ||
        ProgramExecutionToolChange(:final reportedLines) ||
        ProgramExecutionAborting(:final reportedLines) => reportedLines,
        _ => const ReportedLines.ofFile(),
      };

  /// Reports the machine's safety and activity to the run's runner and
  /// shows what the runner makes of them (§spec:execution-pacing).
  ///
  /// The runner decides what the report means for its run: a halt of the
  /// machine, a tool change, the rest that completes it, an abort, a reset
  /// from outside, or a run found in progress on the controller. The state
  /// follows in this one synchronous step, so the state it emits is the
  /// state those facts describe.
  void _onMachineStateChanged(
    _MachineStateChanged event,
    Emitter<ProgramExecutionState> emit,
  ) {
    _programExecutionUseCase.observeMachine(
      safety: event.safetyState,
      activity: event.activityState,
    );
    _applyRunStatus(emit, _programExecutionUseCase.runStatus);
  }

  /// A runner changed its run's status, or the plan under it, on a report
  /// this bloc did not carry to it. The status is read as it stands now,
  /// so a change this bloc has already shown, or a run it has since ended,
  /// changes nothing.
  void _onRunStatusChanged(
    _RunStatusChanged event,
    Emitter<ProgramExecutionState> emit,
  ) => _applyRunStatus(emit, _programExecutionUseCase.runStatus);

  /// Shows [status], the run's status as its runner reports it, in the
  /// state and the operator's tasks (§spec:execution-pacing).
  ///
  /// [runStateTransition] decides the states that follow. [at] is the
  /// moment a run first shown under way began, when the caller knows it.
  void _applyRunStatus(
    Emitter<ProgramExecutionState> emit,
    RunStatus status, {
    DateTime? at,
  }) {
    final transition = runStateTransition(
      state,
      status,
      startedPlan: _started?.plan,
      runnerPlan: _programExecutionUseCase.runPlan,
      startPending: _startPending,
      reportedLine: _reportedLine,
      now: DateTime.now(),
      at: at,
    );
    if (transition.answersEndedRun) _programExecutionUseCase.runEnded();
    for (final next in transition.states) {
      _showRunState(emit, status, next);
    }
  }

  /// Shows [next], a state that follows the run's [status], with what
  /// entering it asks for: the progress feed and the completion window it
  /// ends or opens, and the task the operator reads.
  void _showRunState(
    Emitter<ProgramExecutionState> emit,
    RunStatus status,
    ProgramExecutionState next,
  ) {
    final previous = state;
    switch (next) {
      case ProgramExecutionRunning(streamingComplete: true)
          when previous is ProgramExecutionRunning &&
              !previous.streamingComplete:
        // The controller holds all that is left of the program: the run
        // waits on the machine coming to rest, and the completion window
        // opens (§spec:operation-timeout).
        _log.info(
          'Streaming complete — waiting for machine to finish executing',
        );
        _emitValidated(emit, next);
        _cleanupStreaming();
        _startCompletionTimer();
        return;
      case ProgramExecutionToolChange():
        _log.info('Machine entered Tool state — run waits on the tool change');
      case ProgramExecutionAborting():
        _endFeed();
        _reportFault(next);
      case ProgramExecutionStopping():
        _log.info(
          'Controller reset while ${previous.runtimeType} — stopping execution',
        );
        _endFeed();
      case ProgramExecutionCompleted():
        _cancelCompletionTimer();
        _log.info('Machine returned to Idle — program execution complete');
      case ProgramExecutionError():
        _endFeed();
        _reportEndedShort(previous, status, next);
      case ProgramExecutionIdle():
        if (status case RunStartRefused(:final message)) _refuseStart(message);
      case ProgramExecutionInitial() ||
          ProgramExecutionStarting() ||
          ProgramExecutionRunning() ||
          ProgramExecutionPaused() ||
          ProgramExecutionStopped() ||
          ProgramExecutionInterrupted():
        break;
    }
    _emitValidated(emit, next);
  }

  /// Ends the run's progress feed and its completion window.
  void _endFeed() {
    _cleanupStreaming();
    _cancelCompletionTimer();
  }

  /// Surfaces a start the controller accepted and did not begin
  /// (§spec:execution-pacing). The run returns to a startable state
  /// instead of latching "Running."
  void _refuseStart(String message) {
    _log.warning('Start refused — $message; returning to startable');
    _publishRunFailure(UserTaskFactory.programExecutionStartFailed(message));
    _programExecutionUseCase.reset();
  }

  /// Surfaces the fault that began the abort shown by [aborting], citing
  /// the 1-based interpreter read frontier (the error location, ahead of
  /// the cut). The resting line is not yet known, so the task states only
  /// the fact of the fault, and [_reportEndedShort] reports it again with
  /// the resting line once the machine is at rest.
  void _reportFault(ProgramExecutionAborting aborting) {
    final sourceLineIndex = aborting.readFrontierLineIndex;
    _log.warning(
      'Run aborting — interpreter faulted at read frontier '
      '${sourceLineIndex ?? "unknown"}, executing line '
      '${aborting.currentLineIndex ?? "unknown"}, draining committed '
      'motion; message: ${aborting.controllerMessage ?? "(none)"}',
    );
    _publishRunFailure(
      UserTaskFactory.programExecutionAborted(
        sourceLine: _oneBased(sourceLineIndex),
        controllerMessage: aborting.controllerMessage,
      ),
    );
  }

  /// Reports a run that [status] ended short of its program's end, shown
  /// as [ended] after [previous].
  ///
  /// The machine is at rest, so the executing line is the resting line. An
  /// abort's task names it beside the line the controller had read, which
  /// an abort that drained first has held since the fault. A run failed on
  /// a halt has no such line, and its outcome names the halt.
  void _reportEndedShort(
    ProgramExecutionState previous,
    RunStatus status,
    ProgramExecutionError ended,
  ) {
    if (status is! RunAborted) {
      _log.warning(
        ended.eStopped
            ? 'E-stop during execution — entering Error'
            : ended.machineOff
            ? 'Machine off during execution — entering Error'
            : 'Alarm ${ended.alarmCode} during execution — entering Error',
      );
      return;
    }
    final drained =
        previous is ProgramExecutionAborting && status.haltedBy == null;
    final sourceLineIndex = drained
        ? previous.readFrontierLineIndex
        : status.faultLineIndex;
    final sourceLine = _oneBased(sourceLineIndex);
    final restLine = _oneBased(ended.lineReached);
    _log.warning(
      'Run aborted${ended.eStopped
          ? ' on an e-stop'
          : ended.machineOff
          ? ' as the machine turned off'
          : ''} — '
      'read frontier ${sourceLineIndex ?? "unknown"}, resting line '
      '${ended.lineReached ?? "unknown"}',
    );
    _publishRunFailure(
      ended.machineOff
          ? UserTaskFactory.programExecutionMachineOff(
              sourceLine: sourceLine,
              restLine: restLine,
            )
          : ended.eStopped
          ? UserTaskFactory.programExecutionEStopped(
              sourceLine: sourceLine,
              restLine: restLine,
            )
          : UserTaskFactory.programExecutionAborted(
              sourceLine: sourceLine,
              restLine: restLine,
              controllerMessage: drained
                  ? previous.controllerMessage
                  : status.controllerMessage,
            ),
    );
  }

  static int? _oneBased(int? lineIndex) =>
      lineIndex == null ? null : lineIndex + 1;

  /// Confirm tool change: send cycle start (0x7E) and resume streaming.
  Future<void> _onToolChangeConfirmed(
    ProgramExecutionToolChangeConfirmed event,
    Emitter<ProgramExecutionState> emit,
  ) async {
    final currentState = state;
    if (currentState is! ProgramExecutionToolChange) return;

    _log.info('Tool change confirmed — acknowledging the change');

    final result = await _programExecutionUseCase.confirmToolChange();

    if (result.isSuccess) {
      _applyRunStatus(emit, _programExecutionUseCase.runStatus);
    } else {
      final error = result.error;
      _publishRunFailure(
        UserTaskFactory.programExecutionResumeFailed(error.message),
      );
    }
  }

  /// Handle completion timeout expiry (§spec:operation-timeout).
  ///
  /// Handles the completion window running out: the machine did not return
  /// to Idle within [completionTimeout] after streaming completed. The task
  /// follows from the spent timer and the run state in
  /// [_syncConditionTasks].
  void _onCompletionTimeoutExpired(
    _CompletionTimeoutExpired event,
    Emitter<ProgramExecutionState> emit,
  ) {
    if (_completionOverdue(state)) {
      _log.warning(
        'Completion timeout — machine has not returned to Idle after '
        '${completionTimeout.inSeconds}s',
      );
    }
    _syncConditionTasks(state);
  }

  void _startCompletionTimer() {
    _cancelCompletionTimer();
    _completionTimer = _timerFactory.create(completionTimeout, () {
      add(const _CompletionTimeoutExpired());
    });
  }

  void _cancelCompletionTimer() {
    _completionTimer?.cancel();
    _completionTimer = null;
  }

  /// Whether the completion window ran out. The timer in hand is the one
  /// fact: it is spent once it has fired, and gone once cancelled.
  bool get _completionWindowElapsed =>
      _completionTimer != null && !_completionTimer!.isActive;

  /// Whether the machine is overdue to come to rest in [execution]: the
  /// feed has finished, the run is still executing, and the completion
  /// window ran out (§spec:operation-timeout).
  bool _completionOverdue(ProgramExecutionState execution) =>
      _completionWindowElapsed &&
      execution is ProgramExecutionRunning &&
      ProgramExecutionPolicy.completionOverdue(
        phase: runPhaseOf(execution),
        streamingComplete: execution.streamingComplete,
      );

  /// Publishes a failure of the run for the operator to review. The run's
  /// failures share one subject, so they accumulate while the run lasts.
  void _publishRunFailure(UserTask task) {
    _journal.publish(
      OperatorEvent(
        subject: runSubject,
        source: .programExecution,
        summary: '${task.title}: ${task.description}',
        attention: task,
      ),
    );
  }

  /// Closes the event tasks of the run that ended: its refused commands
  /// and streaming errors. They describe that attempt, so they leave when
  /// the next one starts, the run is reset, or its link closes. [summary]
  /// states which. The condition tasks follow [_syncConditionTasks] and
  /// are not touched here.
  void _closeRunFailures(String summary) {
    for (final subject in const [runSubject, runOutcomeSubject]) {
      _journal.supersedeSubject(
        subject,
        source: .programExecution,
        summary: summary,
      );
    }
  }

  /// Keeps each condition task present exactly while its condition holds
  /// in [execution] (§spec:derived-state).
  ///
  /// Runs after every execution state, and after the completion window
  /// runs out, so no way out of a condition can leave its task behind.
  void _syncConditionTasks(ProgramExecutionState execution) {
    _userTasksRepository.replaceConditionTasks(.programExecution, [
      if (execution is ProgramExecutionToolChange)
        UserTaskFactory.programExecutionToolChange(),
      if (_completionOverdue(execution))
        UserTaskFactory.executionCompletionTimeout(),
      if (execution is ProgramExecutionStopped && !execution.confirmed)
        UserTaskFactory.programExecutionStopUnconfirmed(),
    ]);
  }

  /// Subscribes to [SystemLifecycleCubit] for the link, the rest that
  /// settles a stop, and the machine reports the run's runner judges.
  void _subscribeToMachineState() {
    _lifecycleSubscription = _systemLifecycleCubit.stream.listen((
      lifecycleState,
    ) {
      final lifecycle = lifecycleState.lifecycle;

      // A stop settles when the controller shows the machine at rest, or
      // the link it went out on closes.
      if (_pendingStop != null &&
          (!lifecycle.isLinkOpen ||
              !ProgramExecutionPolicy.machineInMotion(
                lifecycle.activityState,
              ))) {
        add(const _StopObserved());
      }

      // Report the closed link before the activity guard below drops the
      // frame: a closed link carries no activity.
      if (!lifecycle.isLinkOpen) add(const _LinkClosed());

      final safety = lifecycle.safetyState;
      final activity = lifecycle.activityState;
      if (safety == null || activity == null) return;

      // Every report goes to the run's runner, a halted machine's
      // included: what an alarm or an e-stop means for the run is the
      // runner's to decide.
      add(_MachineStateChanged(safetyState: safety, activityState: activity));
    });
  }

  /// Subscribes to the status of the run, for the changes a runner makes
  /// on reports this bloc does not carry to it: a start the controller did
  /// not begin, an error it drained, a program it closed, a controller
  /// that restarted (§spec:execution-pacing).
  void _subscribeToRunStatus() {
    _runStatusSubscription = _programExecutionUseCase.runStatusChanges.listen(
      (_) => add(const _RunStatusChanged()),
    );
  }

  /// Notes the gap a stale transport leaves in the run's observation,
  /// when the watchdog publishes it.
  void _subscribeToWatchdog() {
    final watchdog = _watchdog;
    if (watchdog == null) return;
    _watchdogSubscription = watchdog.staleSignalledChanges.listen((_) {
      if (watchdog.staleSignalled) {
        // owns: whether this bloc watched the run whole; a gap ends that
        _runObservedWhole = false;
      }
    });
  }

  @override
  void onChange(Change<ProgramExecutionState> change) {
    super.onChange(change);
    // A run that begins takes the start the gate read, and one that no
    // start of this bloc's began, as a run projected from the controller,
    // takes none. A state that keeps no run lets the start go. Either way
    // a run never carries the start of an earlier one.
    final next = change.nextState;
    if (!next.keepsRun) {
      _runStart = null;
      _runObservedWhole = false;
      _started = null;
    } else if (_inProgress(next) && !_inProgress(change.currentState)) {
      _runStart = _gateStart;
      _runObservedWhole =
          _gateStarting && !(_watchdog?.staleSignalled ?? false);
    }
    _syncConditionTasks(change.nextState);
  }

  /// Subscribe to MachinePerformanceCubit for Ln: updates.
  ///
  /// Forwards line number updates in Running, ToolChange, and Paused states.
  /// The status change from a realtime report is distributed before the Ln:
  /// field (§spec:program-execution distributor ordering). Without accepting Ln: in Paused,
  /// every Hold report's line number is dropped because the bloc transitions
  /// to Paused before the Ln: update arrives.
  void _subscribeToPerformanceUpdates() {
    _performanceSubscription = _machinePerformanceCubit.stream.listen((
      perfState,
    ) {
      if (perfState
          case MachinePerformanceUpdated(
            :final lineNumber?,
            :final lineHeld,
            :final optionalStop,
          )
          when state is ProgramExecutionRunning ||
              state is ProgramExecutionToolChange ||
              state is ProgramExecutionPaused ||
              state is ProgramExecutionAborting ||
              state is ProgramExecutionStopping) {
        add(
          ProgramLineNumberUpdated(
            lineNumber,
            held: lineHeld,
            optionalStop: optionalStop,
          ),
        );
      }
    });
  }

  /// Clean up streaming subscription
  void _cleanupStreaming() {
    _progressSubscription?.cancel();
    _progressSubscription = null;
  }

  @override
  Future<void> close() {
    _cleanupStreaming();
    _cancelCompletionTimer();
    _clearPendingStop();
    _performanceSubscription?.cancel();
    _lifecycleSubscription?.cancel();
    _runStatusSubscription?.cancel();
    _selectionSubscription?.cancel();
    _watchdogSubscription?.cancel();
    _unwatchStartFacts();
    unawaited(_startRefusalChanges.close());

    return super.close();
  }
}
