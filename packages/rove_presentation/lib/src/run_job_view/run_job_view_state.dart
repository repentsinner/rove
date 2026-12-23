import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';

/// Immutable view-model state for the Run Job panel.
///
/// Aggregates file selection, program execution, and lifecycle
/// into a single state so the widget needs one [BlocBuilder].
@immutable
class RunJobViewState extends Equatable {
  /// Currently selected G-code file, null when no file is selected.
  final GCodeFile? selectedFile;

  /// Current program execution state (idle, running, paused, etc.).
  final ProgramExecutionState programExecutionState;

  /// What the controller offers now, empty while the machine is not
  /// operational. Each run control and override row takes its enabled
  /// state from the capability its command needs
  /// (§spec:capability-provenance).
  final Set<MachineCapability> capabilities;

  /// Why the execution bloc refuses a start request now, null when a
  /// request would start ([ProgramExecutionBloc.startRefusal]). Every start
  /// control reads it.
  final StartRefusal? startRefusal;

  /// Whether a start request would start the program.
  bool get canStart => startRefusal == null;

  /// Motion-executor activity from the controller, null when not operational.
  /// Motion-control affordances derive from this, not [programExecutionState]
  /// (§spec:program-execution).
  final ActivityState? activityState;

  /// Physics-based total run estimate from programmed feeds and the
  /// machine's rapid rate (§spec:execution-time-estimation): of the program
  /// a run holds while [programExecutionState] is running, and of the
  /// selected file otherwise. Null when there is no such program, the
  /// machine definition has not arrived, or the program has no motion.
  /// The Current Job pane shows this before Start, and scales it by the
  /// remaining progress during a run.
  final Duration? estimatedTotalTime;

  /// Whether one link has carried the run in progress from its own start,
  /// reporting throughout ([ProgramExecutionBloc.runObservedWhole]). The
  /// panel shows the run's elapsed time only then, so it states no
  /// duration the app did not measure (§spec:derived-state).
  final bool elapsedObserved;

  /// The run's progress through the program's motion, the executing move
  /// included, as the scene reads it from the machine position
  /// ([SceneManager.toolpathProgress]), or the moves before the cursor's
  /// until the scene reads it; null with no run executing. It advances
  /// between line reports, so the panel moves through a long move
  /// (§spec:derived-state).
  final double? moveProgress;

  const RunJobViewState({
    this.selectedFile,
    this.programExecutionState = const ProgramExecutionIdle(),
    this.capabilities = const {},
    this.startRefusal = StartRefusal.machineNotReady,
    this.activityState,
    this.estimatedTotalTime,
    this.elapsedObserved = false,
    this.moveProgress,
  });

  @override
  List<Object?> get props => [
    selectedFile,
    programExecutionState,
    capabilities,
    startRefusal,
    activityState,
    estimatedTotalTime,
    elapsedObserved,
    moveProgress,
  ];
}
