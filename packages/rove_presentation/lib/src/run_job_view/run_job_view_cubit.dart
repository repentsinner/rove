import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart' show StartRefusal;

import 'run_job_view_state.dart';

/// View-model cubit for the Run Job panel.
///
/// Subscribes to [FileManagementBloc], [ProgramRunBloc],
/// [SystemLifecycleCubit] and [MachineConfigurationCubit] for what the
/// panel shows. Emits a single [RunJobViewState] so the widget needs only
/// one [BlocBuilder].
///
/// The start gate is the execution bloc's, which publishes each change of
/// its verdict ([ProgramRunBloc.startRefusalChanges]), so this cubit
/// keeps no list of the facts the gate reads.
class RunJobViewCubit extends Cubit<RunJobViewState> {
  final FileManagementBloc _fileBloc;
  final ProgramRunBloc _executionBloc;
  final SystemLifecycleCubit _lifecycleCubit;
  final MachineConfigurationCubit _configCubit;

  /// The scene, which reads the cursor's progress along the active move
  /// from the machine position. Null leaves the progress line-based.
  final SceneManager? _scene;

  /// The ticks on which the panel reads the move's progress while a run
  /// executes.
  final Stream<void> Function() _progressTicks;
  StreamSubscription<void>? _tickSub;

  /// How often the panel reads the move's progress. The machine position
  /// changes at the status rate; a few reads a second move the figures
  /// smoothly, and the readout notifies only on a change, so the panel
  /// rebuilds at most that often (§spec:frame-budget-ratchet).
  static const moveProgressInterval = Duration(milliseconds: 250);

  StreamSubscription<FileManagementState>? _fileSub;
  StreamSubscription<ProgramRunState>? _execSub;
  StreamSubscription<SystemLifecycleState>? _lifecycleSub;
  StreamSubscription<MachineConfigurationState>? _configSub;
  StreamSubscription<StartRefusal?>? _startRefusalSub;
  StreamSubscription<void>? _parseSub;

  RunJobViewCubit({
    required FileManagementBloc fileManagementBloc,
    required ProgramRunBloc programRunBloc,
    required SystemLifecycleCubit systemLifecycleCubit,
    required MachineConfigurationCubit machineConfigurationCubit,
    SceneManager? sceneManager,
    Stream<void>? programParses,
    Stream<void> Function()? progressTicks,
  }) : _fileBloc = fileManagementBloc,
       _scene = sceneManager,
       _progressTicks =
           progressTicks ?? (() => Stream<void>.periodic(moveProgressInterval)),
       _executionBloc = programRunBloc,
       _lifecycleCubit = systemLifecycleCubit,
       _configCubit = machineConfigurationCubit,
       super(const RunJobViewState()) {
    // Listened to before the first read, so no change of the verdict
    // falls between the two.
    _startRefusalSub = _executionBloc.startRefusalChanges.listen(
      (_) => _recompute(),
    );
    _recompute();

    _fileSub = _fileBloc.stream.listen((_) => _recompute());
    _execSub = _executionBloc.stream.listen((_) => _recompute());
    _lifecycleSub = _lifecycleCubit.stream.listen((_) => _recompute());
    _configSub = _configCubit.stream.listen((_) => _recompute());
    // The estimate reads the loaded program's parse, which ends after the
    // selection or the mode change that called for it.
    _parseSub = programParses?.listen((_) => _recompute());
  }

  void _recompute() {
    final fileState = _fileBloc.state;
    final execState = _executionBloc.state;
    final lifecycle = _lifecycleCubit.state.lifecycle;

    final executing = execState is ProgramRunning;
    _followMove(executing: executing);

    emit(
      RunJobViewState(
        selectedFile: fileState.selectedFile,
        programRunState: execState,
        capabilities: lifecycle.capabilities,
        // The verdict that refuses a start request, read from the bloc
        // that refuses it (§spec:state-management).
        startRefusal: _executionBloc.startRefusal,
        activityState: lifecycle.activityState,
        // The execution bloc owns the run time profile and holds it keyed
        // by program and definition, so this read costs no parse per tick
        // (§spec:memoized-derivations). A run is estimated from the
        // program it runs, which on a controller-paced backend can differ
        // from the selection.
        estimatedTotalTime: _executionBloc.timeProfileFor(switch (execState) {
          ProgramRunning(:final programFile) => programFile,
          _ => fileState.selectedFile,
        })?.totalTime,
        // Read from the run's owner, which watched the run, so the panel
        // states no duration the app did not measure.
        elapsedObserved: _executionBloc.runObservedWhole,
        // Read from the scene, which projects the machine position onto the
        // move the cursor names. Until the scene has the run, the moves
        // before the cursor's stand in: the line-based progress counts
        // lines, so it can stand ahead and Progress would go backwards.
        moveProgress: executing && _scene != null
            ? _scene.toolpathProgress.cursor ??
                  progressBeforeActiveMoveOf(resolveExecutionCursor(execState))
            : null,
      ),
    );
  }

  /// Reads the move's progress on [_progressTicks] while a run executes,
  /// and stops when it does not.
  void _followMove({required bool executing}) {
    if (executing && _scene != null) {
      _tickSub ??= _progressTicks().listen((_) => _recompute());
    } else {
      _tickSub?.cancel();
      _tickSub = null;
    }
  }

  @override
  Future<void> close() {
    _fileSub?.cancel();
    _execSub?.cancel();
    _lifecycleSub?.cancel();
    _configSub?.cancel();
    _startRefusalSub?.cancel();
    _tickSub?.cancel();
    _parseSub?.cancel();
    return super.close();
  }
}
