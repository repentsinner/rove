import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:collection/collection.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';
import 'package:rove_domain/rove_domain.dart';

import '../../services/controller_fact_cache.dart';
import '../../services/controller_fact_refresh.dart';
import '../../services/controller_state_comparison.dart';
import '../../services/implicit_state_validation.dart';
import '../../services/jog_activity.dart';
import '../../services/pre_run_validation_gate.dart';
import '../machine_configuration_cubit.dart';
import '../machine_coordinates_cubit.dart';
import '../program_execution/program_execution_bloc.dart';
import '../state_changes.dart';
import '../system_lifecycle/system_lifecycle_cubit.dart';
import '../system_lifecycle/system_lifecycle_state.dart';
import 'pre_run_validation_state.dart';

final _log = Logger('PreRunValidationCubit');

/// Orchestrates the two-stage pre-run validation pipeline.
///
/// Stage 1 (envelope check): runs on file load when machine configuration
/// is available. Pure offline check.
///
/// Stage 2 (controller-level): runs when Stage 1 finds nothing that blocks
/// and the machine is connected and idle, with or without a work envelope.
/// It asks the controller whether it accepts the program, through the
/// validator for the connected backend's program pacing.
///
/// Every result is derived from the facts it was computed from
/// (§spec:derived-state): each state names the program its verdict is for,
/// reading a program clears the previous verdict and its override, a
/// program that cannot be read has no verdict, the envelope report follows
/// the file, the work offset, the machine's travel, and for a program that
/// depends on it the start position, and what the controller reported (its
/// modal state and its Stage 2 verdict) is discarded when the link closes.
/// Cancels in-progress validation on job start.
class PreRunValidationCubit extends Cubit<PreRunValidationState> {
  final GCodeProcessingService _gCodeProcessingService;
  final SystemLifecycleCubit _systemLifecycleCubit;
  final MachineConfigurationCubit _machineConfigCubit;
  final MachineCoordinatesCubit _machineCoordinatesCubit;
  final ProgramExecutionBloc _programExecutionBloc;
  final EnvelopeViolationChecker _envelopeChecker;

  /// Stage 2 validators, one per program pacing.
  final Map<ProgramPacing, ControllerProgramValidator> _controllerValidators;
  final CommunicationRepository? _communicationRepository;
  final UserTasksRepository? _userTasksRepository;

  /// Where the modal state the controller last reported is read.
  final ControllerFactCache? _factCache;

  /// Whether a jog is active, the fact the start gate reads
  /// (§spec:jogging). A jog is active from its send, before any status
  /// report shows it, so the machine is not at rest while one is.
  final JogActivity? _jogActivity;

  /// Where the modal state a comparison reads is asked for.
  final ControllerFactRefresh? _factRefresh;

  /// Neutral holder the bloc reads at cycle-start (§spec:program-execution).
  /// Published on every state emit so the start gate sees the current
  /// verdict without the bloc depending on this cubit.
  final PreRunValidationGate? _preRunValidationGate;

  /// Whether [next] is a valid transition from [current].
  ///
  /// Exhaustive switch on sealed [PreRunValidationState] — adding a new
  /// subtype without updating this function is a compile error.
  @visibleForTesting
  static bool isValidTransition(
    PreRunValidationState current,
    PreRunValidationState next,
  ) => switch (current) {
    // Reading a program may begin from any state, and the processor may
    // report that it could not read one at any time.
    _
        when next is PreRunValidationReading ||
            next is PreRunValidationUnreadable =>
      true,
    PreRunValidationIdle() =>
      next is PreRunValidationRunning || next is PreRunValidationIdle,
    PreRunValidationReading() =>
      next is PreRunValidationRunning ||
          next is PreRunValidationCompleted ||
          next is PreRunValidationIdle,
    PreRunValidationUnreadable() => next is PreRunValidationIdle,
    PreRunValidationRunning() =>
      next is PreRunValidationCompleted ||
          next is PreRunValidationRunning ||
          next is PreRunValidationIdle,
    PreRunValidationCompleted() =>
      next is PreRunValidationRunning ||
          next is PreRunValidationIdle ||
          next is PreRunValidationCompleted,
  };

  /// Set the operator override of the current result's blocking findings
  /// (§spec:program-execution). Re-emits the completed result with the new
  /// override so every start surface and the gate see one decision. No-op
  /// unless validation has completed.
  void setOverride(bool overridden) {
    final current = state;
    if (current is PreRunValidationCompleted &&
        current.canOverride &&
        current.overridden != overridden) {
      _emitValidated(current.copyWith(overridden: overridden));
    }
  }

  void _emitValidated(PreRunValidationState nextState) {
    if (isValidTransition(state, nextState)) {
      // Publish the verdict and the inputs it was computed from to the
      // start gate (§spec:program-execution) in the same step as the emit.
      // A verdict for the held Stage 1 result's program read that result's
      // inputs; an override changes the decision, not the inputs. A Stage 2
      // run that holds the controller is published as holding it, so no
      // start is offered under it.
      final memo = _stage1Memo;
      _preRunValidationGate?.publish(
        nextState,
        inputs: memo != null && identical(memo.key.program, nextState.program)
            ? memo.key
            : null,
        holdsMachine:
            nextState is PreRunValidationRunning && _validationHoldsMachine,
      );
      emit(nextState);
      return;
    }
    assert(
      false,
      'Invalid PreRunValidationCubit transition: '
      '${state.runtimeType} → ${nextState.runtimeType}',
    );
    _log.warning(
      'Invalid PreRunValidationCubit transition: '
      '${state.runtimeType} → ${nextState.runtimeType}',
    );
  }

  StreamSubscription<GCodeProcessingEvent>? _gcodeSub;
  StreamSubscription<SystemLifecycleState>? _lifecycleSub;
  StreamSubscription<MachineConfigurationState>? _configSub;
  StreamSubscription<MachineCoordinatesState>? _coordinatesSub;
  StreamSubscription<Change<ProgramExecutionState>>? _executionSub;
  StreamSubscription<void>? _factCacheSub;
  StreamSubscription<void>? _jogSub;

  /// The most recent Stage 1 result with the inputs it was computed from
  /// (§spec:memoized-derivations). Read it through [_stage1], which returns
  /// it only while those inputs are current.
  _Stage1? _stage1Memo;

  /// The start modes the loaded program was last checked in. They outlive
  /// a recomputed report, so a check made while a run holds the link reads
  /// the modes the run started in.
  StartModes? _heldStartModes;

  /// Characters in the loaded file's code that no line may carry
  /// (§spec:pre-run-validation). They follow the file alone, so they stand
  /// with or without a controller.
  List<ValidationError> _refusedCharacters = const [];

  /// Implicit state warnings from the most recent file analysis. Set
  /// through [_holdImplicitWarnings], which keeps [_assumedFields] with
  /// them.
  List<ImplicitStateWarning> _implicitWarnings = const [];

  /// The modal fields [_implicitWarnings] name, which the start modes
  /// read on every key. Built once per analysis.
  Set<ModalField> _assumedFields = const {};

  void _holdImplicitWarnings(List<ImplicitStateWarning> warnings) {
    _implicitWarnings = warnings;
    _assumedFields = {for (final warning in warnings) warning.field};
  }

  /// The program the current reports were computed for. Null when no
  /// program is loaded, while one is read, and after one could not be read.
  GCodeFile? _program;

  PreRunValidationCubit({
    required GCodeProcessingService gCodeProcessingService,
    required SystemLifecycleCubit systemLifecycleCubit,
    required MachineConfigurationCubit machineConfigCubit,
    required MachineCoordinatesCubit machineCoordinatesCubit,
    required ProgramExecutionBloc programExecutionBloc,
    required EnvelopeViolationChecker envelopeChecker,
    Map<ProgramPacing, ControllerProgramValidator> controllerValidators =
        const {},
    CommunicationRepository? communicationRepository,
    UserTasksRepository? userTasksRepository,
    ControllerFactCache? factCache,
    PreRunValidationGate? preRunValidationGate,
    ControllerFactRefresh? factRefresh,
    JogActivity? jogActivity,
    ConnectionStateProvider? link,
  }) : _gCodeProcessingService = gCodeProcessingService,
       _systemLifecycleCubit = systemLifecycleCubit,
       _machineConfigCubit = machineConfigCubit,
       _machineCoordinatesCubit = machineCoordinatesCubit,
       _programExecutionBloc = programExecutionBloc,
       _envelopeChecker = envelopeChecker,
       _controllerValidators = controllerValidators,
       _communicationRepository = communicationRepository,
       _userTasksRepository = userTasksRepository,
       _factCache = factCache,
       _preRunValidationGate = preRunValidationGate,
       _factRefresh = factRefresh,
       _jogActivity = jogActivity,
       _link = link,
       super(const PreRunValidationIdle()) {
    _preRunValidationGate?.readInputs = _stage1Key;
    _gcodeSub = _gCodeProcessingService.events.listen(_onGCodeEvent);
    _lifecycleSub = _systemLifecycleCubit.stream.listen(_onLifecycleChanged);
    _configSub = _machineConfigCubit.stream.listen(
      (_) => _onConfigurationChanged(),
    );
    _coordinatesSub = _machineCoordinatesCubit.stream.listen(
      _onCoordinatesChanged,
    );
    _executionSub = _programExecutionBloc.changes.listen(
      _onExecutionStateChanged,
    );
    _jogSub = _jogActivity?.changes.listen((_) => _onConditionsChanged());
    _factCacheSub = _factCache?.changes.listen((_) {
      if (isClosed) return;
      _syncConditionTasks();
      _reconcileStage1();
    });
  }

  /// Compares the implicit assumptions against the modal state the cache
  /// holds now. Returns null while the modal state is unknown: a comparison
  /// against a stale one would confirm an assumption the controller no
  /// longer holds (§spec:derived-state).
  List<ControllerStateComparison>? _controllerComparisons() {
    final modalState = _factCache?.modalState;
    if (modalState == null || _implicitWarnings.isEmpty) return null;
    return compareControllerState(
      warnings: _implicitWarnings,
      activeCodes: modalState,
    );
  }

  /// The distance mode and units the loaded program starts in
  /// ([PreRunValidationPolicy.startModes]), from the modes last checked
  /// in, whether a run holds the link, whether a validation holds the
  /// machine, the modal state the controller last reported and the fields
  /// the program assumes.
  StartModes _startModes() => PreRunValidationPolicy.startModes(
    held: _heldStartModes,
    runHoldsLink: _programExecutionBloc.state.holdsLink,
    validationHoldsMachine: _validationHoldsMachine,
    modalState: _factCache?.modalState,
    assumed: _assumedFields,
  );

  /// The start position the loaded program reads, or null when its shape
  /// in [startModes] does not depend on one
  /// ([PreRunValidationPolicy.startPosition]).
  ///
  /// A check parses a shape not yet parsed in [startModes], and reads the
  /// key again from that parse. The run's owner publishes where a run
  /// began ([ProgramExecutionBloc.runStartPosition]).
  StartPosition? _startPosition(GCodeFile program, StartModes startModes) =>
      PreRunValidationPolicy.startPosition(
        dependsOnStart: _parseIn(program, startModes)?.dependsOnStartPosition,
        validationHoldsMachine: _validationHoldsMachine,
        validationStart: _stage1Memo?.key.start,
        runStart: _programExecutionBloc.runStartPosition,
        runHoldsLink: _programExecutionBloc.state.holdsLink,
        machinePosition: _machineCoordinatesCubit.state.machinePosition,
        atRest: PreRunValidationPolicy.atRestForStart(
          controllerAtRest: _systemLifecycleCubit.state.lifecycle.isAtRest,
          jogActive: _jogActivity?.active ?? false,
        ),
      );

  /// Whether a Stage 2 run holds the controller where no motion executes
  /// ([ControllerProgramValidator.holdsMachine]).
  bool get _validationHoldsMachine => switch (_stage1Memo?.stage2) {
    _Stage2Running(:final validator?) => validator.holdsMachine,
    _ => false,
  };

  /// The processor's parse of [program] in [startModes], or null while it
  /// holds another.
  GCodePath? _parseIn(GCodeFile program, StartModes startModes) {
    final parse = GCodeParseKey(
      program: program,
      startDistanceMode: startModes.distance,
      startUnits: startModes.units,
    );
    return _gCodeProcessingService.currentParseKey == parse
        ? _gCodeProcessingService.currentParsedData
        : null;
  }

  /// The inputs a Stage 1 result for the loaded program reads now, or null
  /// while no program is loaded.
  ValidationInputs? _stage1Key() {
    final program = _program;
    if (program == null) return null;
    final startModes = _startModes();
    return (
      program: program,
      startModes: startModes,
      start: _startPosition(program, startModes),
      wco: _currentWco(),
      envelope: _currentEnvelope(),
    );
  }

  /// Whether a check of [key] holds off until the machine rests
  /// ([PreRunValidationPolicy.waitsForRest]).
  bool _waitsForRest(ValidationInputs key) =>
      PreRunValidationPolicy.waitsForRest(
        envelopeKnown: key.envelope != null,
        start: key.start,
        shapeParsed: _parseIn(key.program, key.startModes) != null,
      );

  /// The Stage 1 result for the current inputs, or null when the held one
  /// was computed from other inputs or none is held.
  _Stage1? get _stage1 {
    final memo = _stage1Memo;
    final key = _stage1Key();
    return memo != null && key != null && memo.matches(key) ? memo : null;
  }

  /// Computes the Stage 1 result again when an input it read has changed
  /// (§spec:memoized-derivations). An input that became absent is part of
  /// the key, so the comparison covers a closed link and a cleared
  /// configuration as well. [mayStartStage2] works as in [_runStage1].
  void _reconcileStage1({bool mayStartStage2 = true}) {
    if (isClosed) return;
    _recomputeStaleStage1(mayStartStage2: mayStartStage2);
    // Every input change comes through here. The published verdict names
    // its program only for the inputs it read, so the gate's answer can
    // change with no verdict published: while the machine moves off the
    // start position, and when it returns to it.
    _preRunValidationGate?.inputsMayHaveChanged();
  }

  void _recomputeStaleStage1({required bool mayStartStage2}) {
    if (_stage1 != null) return;
    final key = _stage1Key();
    if (key == null || _waitsForRest(key)) return;
    final program = _program;
    if (program == null ||
        program != _gCodeProcessingService.currentFile ||
        !_gCodeProcessingService.hasValidFile) {
      return;
    }
    _runStage1(mayStartStage2: mayStartStage2);
  }

  /// Asks the controller for its modal state on [occasion], when the
  /// policy says it is wanted ([PreRunValidationPolicy.asksForModalState]):
  /// the program assumes modal state, the link is operational, and the
  /// occasion calls for it. The comparison is made when the answer
  /// arrives.
  void _requestModalState(ModalStateOccasion occasion) {
    final asks = PreRunValidationPolicy.asksForModalState(
      occasion: occasion,
      programAssumesState: _implicitWarnings.isNotEmpty,
      modalStateKnown: _factCache?.modalState != null,
      operational: _systemLifecycleCubit.state.lifecycle.isOperational,
    );
    if (asks) _factRefresh?.oweParserState();
  }

  // -- Event handlers --

  void _onGCodeEvent(GCodeProcessingEvent event) {
    if (isClosed) return;
    // The processor owns which program is loaded. An event about another
    // program comes from a processing a newer one superseded, and the newer
    // one's events follow it.
    if (event is! GCodeProcessingCleared &&
        event.file != _gCodeProcessingService.currentFile) {
      return;
    }
    switch (event) {
      case GCodeProcessingStarted():
        _forgetProgram();
        _emitValidated(const PreRunValidationReading());
        _syncConditionTasks();
      // A parse carries the key it was started with. One whose key is not
      // the processor's current key was superseded by a newer program or
      // start modes, and no work starts from it (§spec:memoized-derivations).
      case GCodeProcessingCompleted(:final key)
          when key != _gCodeProcessingService.currentParseKey:
        break;
      // Stage 1 asks for a parse in the controller's modes and checks it
      // at once, so the processing that reports that parse is already
      // checked.
      case GCodeProcessingCompleted(:final key) when key == _stage1Memo?.parse:
        break;
      case GCodeProcessingCompleted():
        _resetAndValidate();
      case GCodeProcessingFailed(:final file):
        _forgetProgram();
        _emitValidated(PreRunValidationUnreadable(file));
        _syncConditionTasks();
      case GCodeProcessingCleared():
        _cancelAndReset();
      case GCodeProcessingParsing():
        break;
    }
  }

  void _onCoordinatesChanged(MachineCoordinatesState coordState) {
    if (isClosed) return;
    _onConditionsChanged();
  }

  void _onLifecycleChanged(SystemLifecycleState lifecycleState) {
    if (isClosed) return;
    if (!lifecycleState.lifecycle.isLinkOpen) {
      _onLinkClosed();
      return;
    }
    _onConditionsChanged();
    // The hand-over names the session, which this change may have moved.
    _syncConditionTasks();
  }

  /// Discards the modal state the controller reported over a link that has
  /// closed (§spec:derived-state). A closed link gives no work envelope, so
  /// the envelope report and its Stage 2 verdict no longer match the key.
  ///
  /// The lifecycle and the configuration cubit both report a closed link,
  /// in either order. Either one leaves the envelope absent, so the result
  /// is the same single emission whichever arrives first.
  void _onLinkClosed() {
    _heldStartModes = null;
    _reconcileStage1();
    _syncConditionTasks();
  }

  void _onConfigurationChanged() {
    if (isClosed) return;
    _onConditionsChanged();
  }

  void _onConditionsChanged() {
    if (isClosed) return;
    _reconcileStage1();
    _discardStage2UnderOtherSettings();

    // A Stage 1 result with no blocking finding on a connected, idle
    // machine starts Stage 2. It returns at once unless it has not started.
    if (_mayStartStage2(_stage1)) _runStage2();
  }

  /// Whether Stage 2 may start from [stage1]: the machine is connected and
  /// idle, and Stage 1 found nothing that blocks. A result with no envelope
  /// holds no report, and only the refused characters can block it
  /// ([PreRunValidationPolicy.stage2MayStart]).
  bool _mayStartStage2(_Stage1? stage1) =>
      PreRunValidationPolicy.stage2MayStart(
        stage1Held: stage1 != null,
        blockingFindings: stage1?.report?.hasBlockingErrors,
        refusedCharacters: _refusedCharacters.isNotEmpty,
        configurationKnown: _currentConfiguration() != null,
        machineFreeToRun: _isMachineConnectedAndIdle(),
      );

  void _onExecutionStateChanged(Change<ProgramExecutionState> change) {
    final execState = change.nextState;
    if (execState is ProgramExecutionStarting ||
        execState is ProgramExecutionRunning ||
        execState is ProgramExecutionToolChange) {
      if (_cancelValidation()) _settleOnStage1();
    }

    // The run has let go of the link, so the next start begins in the
    // modal state the run left. Check again in what is known of it, and
    // ask the controller when that is nothing. The bloc owns whether a run
    // holds the link, and the change carries the state it left.
    if (!change.currentState.holdsLink || execState.holdsLink) return;
    _requestModalState(.runEnded);
    _reconcileStage1();
  }

  /// Drops a Stage 2 verdict, or a run, that read controller settings
  /// other than the controller's now (§spec:controller-interpreter-validation).
  /// The envelope reads only some settings, so the Stage 1 result stands,
  /// and Stage 2 runs again from it.
  void _discardStage2UnderOtherSettings() {
    final stage1 = _stage1;
    final read = stage1?.stage2.settings;
    if (stage1 == null ||
        read == null ||
        _settingsEquality.equals(read, _currentConfiguration()?.settings)) {
      return;
    }
    _cancelValidation();
    stage1.stage2 = const _Stage2NotStarted();
    _settleOnStage1();
  }

  // -- Validation orchestration --

  void _resetAndValidate() {
    _holdImplicitWarnings(const []);
    final file = _gCodeProcessingService.currentFile;
    _program = file;
    _refusedCharacters = file == null
        ? const []
        : refusedCharacterFindings(file.content);

    // Implicit state analysis needs only the file — run it regardless of
    // machine connection so operators see warnings even when disconnected.
    _analyzeImplicitState();

    _runStage1();
  }

  /// Settles on the findings that need only the file: idle when there are
  /// none, and a completed report of them otherwise.
  void _settleOnFileFindings() {
    final program = _program;
    if (_refusedCharacters.isEmpty || program == null) {
      _emitValidated(PreRunValidationIdle(program: program));
      return;
    }
    if (state is PreRunValidationIdle) {
      _emitValidated(
        PreRunValidationRunning(program: program, activeStage: .characters),
      );
    }
    _emitValidated(
      PreRunValidationCompleted(
        program: program,
        report: ValidationReport(errors: _refusedCharacters),
      ),
    );
  }

  /// Settles on the Stage 1 report alone, dropping Stage 2 findings from the
  /// state and from the task list.
  ///
  /// A held result computed from other inputs is no verdict for these, so
  /// one is computed from the current inputs. Stage 2 is not started from
  /// it, because the caller has just ended or cancelled one.
  void _settleOnStage1() {
    final program = _program;
    if (program == null) return;
    if (_stage1 == null) {
      _reconcileStage1(mayStartStage2: false);
      if (_stage1 == null) {
        _settleOnFileFindings();
        _syncConditionTasks();
      }
      return;
    }
    final stage1 = _stage1!;
    final report = stage1.report;
    if (report == null) {
      _settleOnFileFindings();
      _syncConditionTasks();
      return;
    }
    _emitValidated(
      PreRunValidationCompleted(
        program: program,
        report: report,
        envelopeClassification: stage1.classification,
        startDistanceMode: stage1.key.startModes.distance,
        startUnits: stage1.key.startModes.units,
      ),
    );
    _syncConditionTasks();
  }

  /// Computes the Stage 1 result for the current inputs and holds it with
  /// them (§spec:memoized-derivations), then settles on it or starts
  /// Stage 2 from it. With [mayStartStage2] false it always settles.
  void _runStage1({bool mayStartStage2 = true}) {
    if (isClosed) return;

    final parsedData = _gCodeProcessingService.currentParsedData;
    final requested = _stage1Key();
    // A processor that has moved on to another program holds that
    // program's parse; its events bring the program here.
    if (parsedData == null ||
        requested == null ||
        requested.program != _gCodeProcessingService.currentFile) {
      return;
    }
    final program = requested.program;

    // A Stage 2 run reads the result this one replaces. Cancelling it
    // spares the controller; the key check alone keeps its verdict out.
    _cancelValidation();

    final envelope = requested.envelope;
    if (envelope == null) {
      // Without a configuration, or one that holds no travel limits, there
      // is no envelope to check against. The program is not validated,
      // which an empty report would misstate as validated with no findings.
      final stage1 = _stage1Memo = _Stage1(requested);
      if (_currentConfiguration() != null) {
        _emitValidated(
          PreRunValidationRunning(program: program, activeStage: .envelope),
        );
      }
      // The controller can still say whether it accepts the program.
      if (mayStartStage2 && _stage2Available && _mayStartStage2(stage1)) {
        _syncConditionTasks();
        _runStage2();
        return;
      }
      _settleOnFileFindings();
      _syncConditionTasks();
      return;
    }

    _emitValidated(
      PreRunValidationRunning(program: program, activeStage: .envelope),
    );
    _log.fine('Running Stage 1 envelope check');

    // Use real WCO from the machine so work coordinates convert to machine
    // coordinates correctly. Fall back to zero when WCO is unavailable.
    final wco = requested.wco ?? Point.xyz(0, 0, 0);

    // The processor parses a program in the power-on modes. One that
    // assumes the controller's other modes is parsed again in them, and the
    // scene draws that parse too, so both read the moves the controller
    // will make.
    final startModes = requested.startModes;
    _heldStartModes = startModes;
    _gCodeProcessingService.reparse(
      startDistanceMode: startModes.distance,
      startUnits: startModes.units,
    );
    // A parse that failed leaves none, and the failed processing it reports
    // makes the program unreadable.
    final path = _gCodeProcessingService.currentParsedData;
    final parse = _gCodeProcessingService.currentParseKey;
    if (path == null || parse == null) return;

    // The parse in the start modes tells whether the shape reads a start
    // position, so the key is read again from it.
    final key = _stage1Key() ?? requested;
    final moving = PreRunValidationPolicy.startIsMoving(
      envelopeKnown: key.envelope != null,
      start: key.start,
    );
    if (moving) {
      // The result holds no report and never matches, so the gate refuses
      // a start until the machine rests and the check runs from there.
      _stage1Memo = _Stage1(key);
      _log.fine('Stage 1 waits for the machine to rest');
      return;
    }
    final start = key.start?.machine;

    final envelopeReport = _envelopeChecker.check(
      path: path,
      envelope: envelope,
      wco: wco,
      startPosition: start,
    );

    // Each frame's bounds are placed in machine coordinates by its own
    // transform, so the comparison uses the envelope's coordinate system.
    final classification = ToolpathEnvelopeClassification.placed(
      path: path,
      machineEnvelope: envelope,
      wco: wco,
      start: start,
    );

    // Convert envelope violations to ValidationErrors.
    // lineIndex = file line (for overlay annotations).
    // motionIndex = motion command index (for toolpath tinting).
    final errors = envelopeReport.violations
        .map(
          (v) => ValidationError(
            lineIndex: v.lineNumber - 1,
            motionIndex: v.segmentIndex,
            commandText: 'line ${v.lineNumber}',
            errorCode: -1,
            severity: .blocking,
            stage: .envelope,
            description: _formatEnvelopeViolation(v),
          ),
        )
        .toList();

    // The characters need only the file, and no override lifts them, so
    // they travel with the envelope findings and hold Stage 2 back.
    final report = ValidationReport(errors: [..._refusedCharacters, ...errors]);
    _stage1Memo = _Stage1(
      key,
      report: report,
      classification: classification,
      parse: parse,
    );
    final completed = PreRunValidationCompleted(
      program: program,
      report: report,
      envelopeClassification: classification,
      startDistanceMode: startModes.distance,
      startUnits: startModes.units,
    );

    if (report.hasBlockingErrors) {
      _emitValidated(completed);
      _syncConditionTasks();
      _log.info('Stage 1 found ${errors.length} envelope violation(s)');
      return;
    }

    // Stage 1 passed. Check if Stage 2 can run immediately.
    if (mayStartStage2 && _stage2Available && _mayStartStage2(_stage1Memo)) {
      // The state is still the envelope stage with no findings, so this
      // drops the tasks of an earlier report while Stage 2 runs.
      _syncConditionTasks();
      _runStage2();
    } else {
      _emitValidated(completed);
      _syncConditionTasks();
      _log.fine('Stage 1 passed, waiting for connected+idle for Stage 2');
    }
  }

  /// Whether any Stage 2 controller-level check is wired
  /// (§spec:controller-interpreter-validation).
  bool get _stage2Available => _controllerValidators.isNotEmpty;

  /// The owner of the link, whose generation keys [_validationOutdated].
  final ConnectionStateProvider? _link;

  /// Whether the last Stage 2 outcome on the link was that the
  /// controller's validation service is too old to give a verdict. The
  /// update task is derived from it, so the task stands while that is the
  /// link's last outcome and is gone on the next link
  /// (§spec:derived-state).
  final LinkFact<bool> _validationOutdated = LinkFact<bool>();

  /// Records the outcome of a Stage 2 run as a fact of the open link.
  void _recordStage2Outcome({required bool outdated}) {
    final generation = _link?.openLinkGeneration;
    if (generation != null) _validationOutdated.hold(outdated, generation);
  }

  /// Stage 2: ask the connected controller whether it accepts the program.
  ///
  /// The validator is selected by the connected backend's program pacing.
  /// When the controller has no validator, or nothing to validate the file
  /// against, validation settles on the Stage 1 report. The same holds
  /// when the validation could not be carried out: an inconclusive check
  /// does not block Start.
  ///
  /// The run belongs to the current Stage 1 result. A result computed from
  /// other inputs holds no run, so a late verdict finds another status and
  /// is dropped.
  Future<void> _runStage2() async {
    final stage1 = _stage1;
    if (isClosed || stage1 == null || stage1.stage2 is! _Stage2NotStarted) {
      return;
    }

    final file = _program;
    if (file == null) return;

    final run = _Stage2Running(_currentConfiguration()?.settings);
    stage1.stage2 = run;
    bool superseded() => isClosed || _stage1?.stage2 != run;

    final backend = await _communicationRepository?.getConnectionBackend();
    if (superseded()) return;
    if (backend == null) {
      // No link reports its backend, so there is no controller to ask. The
      // check has not been made, and runs once one is reported.
      stage1.stage2 = const _Stage2NotStarted();
      _settleOnStage1();
      return;
    }
    final validator = _controllerValidators[backend.programPacing];

    if (validator == null || !validator.canValidate(file)) {
      stage1.stage2 = const _Stage2Settled();
      _settleOnStage1();
      return;
    }

    run.validator = validator;
    final stage1Report = stage1.report ?? ValidationReport.empty;
    _emitValidated(
      PreRunValidationRunning(
        program: file,
        activeStage: validator.stage,
        partialReport: stage1Report,
      ),
    );
    _log.fine('Running Stage 2 ${validator.stage.name} validation');

    try {
      final errors = await validator.validate(file);
      if (superseded()) return;

      final combined = stage1Report.merge(ValidationReport(errors: errors));
      _log.info('Stage 2 complete: ${errors.length} error(s)');
      _recordStage2Outcome(outdated: false);
      stage1.stage2 = _Stage2Settled(settings: run.settings);
      if (stage1.report == null && errors.isEmpty) {
        // No envelope was checked, so the program is not validated.
        _settleOnFileFindings();
      } else {
        _emitValidated(
          PreRunValidationCompleted(
            program: file,
            report: combined,
            envelopeClassification: stage1.classification,
            startDistanceMode: stage1.key.startModes.distance,
            startUnits: stage1.key.startModes.units,
          ),
        );
      }
      _syncConditionTasks();
    } on Exception catch (e) {
      if (superseded()) return;
      _log.warning('Stage 2 validation could not run: $e');
      final outdated = e is InterpreterValidationOutdatedException;
      _recordStage2Outcome(outdated: outdated);
      // An inconclusive check is not a verdict: Stage 2 may start again.
      // An outdated service answers every request the same way, so asking
      // it again for this result would only run its interpreter again.
      stage1.stage2 = outdated
          ? const _Stage2Settled()
          : const _Stage2NotStarted();
      _settleOnStage1();
    }
  }

  /// Cancels a Stage 2 run in progress. Returns whether one was running; its
  /// result is dropped when the validator returns.
  bool _cancelValidation() {
    final stage1 = _stage1Memo;
    final run = stage1?.stage2;
    if (stage1 == null || run is! _Stage2Running) return false;
    run.validator?.cancel();
    stage1.stage2 = const _Stage2NotStarted();
    return true;
  }

  void _cancelAndReset() {
    _forgetProgram();
    _emitValidated(const PreRunValidationIdle());
    _syncConditionTasks();
  }

  /// Forgets the loaded program and the facts read from it: its refused
  /// characters and its implicit-state analysis. The Stage 1 result is
  /// keyed by the program, so it no longer matches; a Stage 2 run for it is
  /// cancelled.
  void _forgetProgram() {
    _cancelValidation();
    _heldStartModes = null;
    _program = null;
    _refusedCharacters = const [];
    _holdImplicitWarnings(const []);
  }

  // -- Implicit state analysis --

  /// Analyze the current file for implicit state assumptions.
  void _analyzeImplicitState() {
    final file = _gCodeProcessingService.currentFile;
    if (file == null) {
      _holdImplicitWarnings(const []);
      _syncConditionTasks();
      return;
    }

    final lines = file.content.split('\n');
    _holdImplicitWarnings(analyzeImplicitState(lines));
    _requestModalState(.programRead);

    if (_implicitWarnings.isNotEmpty) {
      _log.fine(
        'Implicit state: ${_implicitWarnings.length} assumption(s) '
        'before first motion',
      );
    }

    _syncConditionTasks();
  }

  // -- UserTask helpers --

  /// The report [_findingTasks] was built from.
  ValidationReport? _findingTasksReport;

  /// The envelope and parser tasks for [_findingTasksReport]. Building
  /// them joins every finding into text, so they are built once per
  /// report and reused while only the controller's modal state changes.
  List<UserTask> _findingTasks = const [];

  /// Hands over the validation tasks that hold: the findings of the
  /// current state's report and the implicit-state assumptions of the
  /// loaded file (§spec:derived-state).
  ///
  /// Runs where a verdict or the implicit-state analysis settles, not on
  /// every state. The envelope stage starts with no findings, and handing
  /// that over would end each condition for the length of one recompute.
  ///
  /// The implicit-state assumptions of a file stand across connections,
  /// so the hand-over names the session: a dismissed task shows again
  /// when a later connection becomes operational (§spec:user-tasks).
  void _syncConditionTasks() {
    final repository = _userTasksRepository;
    if (repository == null) return;

    final current = state;
    final report = switch (current) {
      PreRunValidationCompleted() => current.report,
      PreRunValidationRunning() => current.partialReport,
      PreRunValidationIdle() ||
      PreRunValidationReading() ||
      PreRunValidationUnreadable() => ValidationReport.empty,
    };
    if (!identical(report, _findingTasksReport)) {
      _findingTasksReport = report;
      _findingTasks = _validationTasks(report);
    }
    repository.replaceConditionTasks(.programValidation, [
      if (current case PreRunValidationUnreadable(:final file))
        UserTaskFactory.validationProgramUnreadable(filename: file.filename),
      if (_validationOutdated.read(_link?.openLinkGeneration) ?? false)
        UserTaskFactory.validationServiceOutdated(),
      ..._findingTasks,
      ..._implicitStateTasks(),
    ], session: _systemLifecycleCubit.state.lifecycle.isOperational);
  }

  /// Returns the implicit-state tasks for the current analysis.
  ///
  /// When controller comparisons are available, the warning task narrows
  /// to only unverified assumptions (fields `$G` cannot report). Confirmed
  /// assumptions are dropped (no action needed) and conflicts are promoted
  /// to a separate task. This avoids duplicating the same field in both
  /// tasks.
  List<UserTask> _implicitStateTasks() {
    final filename = _gCodeProcessingService.currentFile?.filename;
    final comparisons = _controllerComparisons();

    if (comparisons == null) {
      // Offline — show all assumptions as warnings.
      return buildImplicitStateUserTasks(
        warnings: _implicitWarnings,
        filename: filename,
      );
    }

    // Connected — split by comparison result.
    return [
      // Only unverified assumptions (feed rate, spindle speed).
      ...buildImplicitStateUserTasks(
        warnings: comparisons
            .where((c) => c.severity == ComparisonSeverity.unverified)
            .map((c) => c.warning)
            .toList(),
        filename: filename,
        hasControllerState: true,
      ),
      // Only conflicts.
      ...buildControllerComparisonUserTasks(
        comparisons: comparisons,
        filename: filename,
        controllerName: _systemLifecycleCubit.state.profileName,
      ),
    ];
  }

  /// Returns the tasks for the findings in [report].
  List<UserTask> _validationTasks(ValidationReport report) {
    final envelopeErrors = report.errors
        .where((e) => e.stage == ValidationStage.envelope)
        .toList();
    final characterErrors = report.errors
        .where((e) => e.stage == ValidationStage.characters)
        .toList();
    // Controller-level parser/interpreter findings share one task: grblHAL
    // `$C` check mode and the LinuxCNC RS274 interpreter both validate the
    // program against the controller's own semantics
    // (§spec:controller-interpreter-validation).
    final parserErrors = report.errors
        .where(
          (e) =>
              e.stage == ValidationStage.parser ||
              e.stage == ValidationStage.interpreter,
        )
        .toList();

    return [
      if (characterErrors.isNotEmpty)
        UserTaskFactory.validationRefusedCharacters(findings: characterErrors),
      if (envelopeErrors.isNotEmpty)
        UserTaskFactory.validationEnvelopeViolation(violations: envelopeErrors),
      if (parserErrors.isNotEmpty)
        UserTaskFactory.validationParserError(errors: parserErrors),
    ];
  }

  // -- Helpers --

  /// Format a segment violation into an actionable description that includes
  /// the violated bound direction (above max / below min), the actual
  /// coordinate, and the envelope boundary value.
  static String _formatEnvelopeViolation(SegmentViolation v) {
    final parts = <String>[];
    for (final axis in v.violatedAxes) {
      final axisName = axis.name.toUpperCase();
      final direction = v.overageDirections[axis];
      final actual = v.actualCoordinates[axis];
      final boundary = v.boundaryValues[axis];
      final overage = v.overageAmounts[axis];

      if (direction != null && actual != null && boundary != null) {
        final dirLabel = direction == BoundDirection.aboveMax
            ? 'above max'
            : 'below min';
        parts.add(
          '$axisName $dirLabel: ${actual.toStringAsFixed(3)}mm '
          '(limit: ${boundary.toStringAsFixed(3)}mm, '
          'over by ${overage?.toStringAsFixed(3) ?? "?"}mm)',
        );
      } else {
        // Fallback for violations without direction info.
        parts.add('$axisName: ${overage?.toStringAsFixed(3) ?? "?"}mm over');
      }
    }
    return 'Exceeds work envelope: ${parts.join("; ")}';
  }

  bool _isMachineConnectedAndIdle() {
    final lifecycle = _systemLifecycleCubit.state.lifecycle;
    if (lifecycle case SystemLifecycleOperational(:final capabilities)) {
      return capabilities.contains(MachineCapability.canRunProgram);
    }
    return false;
  }

  WorkEnvelope? _currentEnvelope() {
    final config = _currentConfiguration();
    return config == null ? null : WorkEnvelope.fromConfiguration(config);
  }

  /// The configuration of the controller on the current link, or null
  /// while none is known. A closed link has no controller to describe,
  /// whatever the configuration cubit still holds.
  MachineConfiguration? _currentConfiguration() {
    if (!_systemLifecycleCubit.state.lifecycle.isLinkOpen) return null;
    final configState = _machineConfigCubit.state;
    return switch (configState) {
      MachineConfigurationUpdated(:final configuration) => configuration,
      MachineConfigurationInitial() => null,
    };
  }

  Point? _currentWco() {
    final coordState = _machineCoordinatesCubit.state;
    return switch (coordState) {
      MachineCoordinatesUpdated(:final workCoordinateOffsets) =>
        workCoordinateOffsets,
      MachineCoordinatesInitial() => null,
    };
  }

  @override
  Future<void> close() {
    _gcodeSub?.cancel();
    _lifecycleSub?.cancel();
    _configSub?.cancel();
    _coordinatesSub?.cancel();
    _executionSub?.cancel();
    _factCacheSub?.cancel();
    _jogSub?.cancel();
    return super.close();
  }
}

/// A Stage 1 result held with the inputs it was computed from, and where
/// Stage 2 stands for it.
final class _Stage1 {
  _Stage1(this.key, {this.report, this.classification, this.parse});

  /// The inputs this result was computed from.
  final ValidationInputs key;

  /// The envelope findings with the refused characters, or null when there
  /// was no envelope to check against.
  final ValidationReport? report;

  /// Where the toolpath lies against the envelope, or null with [report].
  final ToolpathEnvelopeClassification? classification;

  /// The key of the parse the envelope check read, or null with [report].
  final GCodeParseKey? parse;

  /// Where Stage 2 stands for this result.
  _Stage2Status stage2 = const _Stage2NotStarted();

  /// Whether this result was computed from [current].
  bool matches(ValidationInputs current) => validationInputsMatch(key, current);
}

/// Where Stage 2 stands for a Stage 1 result.
sealed class _Stage2Status {
  const _Stage2Status();

  /// The controller settings a run or a verdict read, or null when none
  /// did.
  Map<int, ConfigurationEntry>? get settings => null;
}

/// Stage 2 has no run and no verdict, so it may start.
final class _Stage2NotStarted extends _Stage2Status {
  const _Stage2NotStarted();
}

/// A Stage 2 run is in progress. The instance identifies the run: a run
/// that was cancelled finds another status when its validator returns, and
/// drops its result.
final class _Stage2Running extends _Stage2Status {
  _Stage2Running(this.settings);

  /// The controller settings when the run started.
  @override
  final Map<int, ConfigurationEntry>? settings;

  /// The validator the run is using, once the backend has been resolved.
  ControllerProgramValidator? validator;
}

/// Stage 2 reached a verdict, or found that the controller cannot give
/// one, which stands until the Stage 1 report or the link changes. A
/// verdict also stands only while the controller keeps [settings].
final class _Stage2Settled extends _Stage2Status {
  const _Stage2Settled({this.settings});

  /// The controller settings the verdict read, or null when no verdict was
  /// given.
  @override
  final Map<int, ConfigurationEntry>? settings;
}

const _settingsEquality = MapEquality<int, ConfigurationEntry>();
