import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart' show Point;

import '../blocs/fixture_table_cubit.dart';
import '../blocs/machine_configuration_cubit.dart';
import '../blocs/profile_management/profile_management_bloc.dart';
import '../blocs/system_lifecycle/system_lifecycle_cubit.dart';
import 'controller_fact_cache.dart';

/// Reports the machine and setup condition tasks: the one reporter of
/// [UserTaskSource.machineState] and [UserTaskSource.sanityCheck]
/// (§spec:derived-state).
///
/// [MachineSetupTaskPolicy] derives the whole set from current facts, and
/// this reporter hands it to the repository, so each task is present
/// exactly while its condition holds:
///
/// - The controller is in alarm or in an e-stop on an open link.
/// - A pendant holds the controller's input, or the controller reports
///   positions in inches, on an open link.
/// - G92 offset is non-zero (global offset across all WCS slots).
/// - G30 tool change position is all-zero (likely never set).
/// - TLO is non-zero with no tool loaded (stale offset).
/// - The controller's tool change mode probes on its own.
/// - The profile's tool setter is enabled without a position.
///
/// The reporter derives again when a fact it reads changes, and reads
/// each fact from its owner at that moment. The offsets, the tool, and the
/// units the controller reports as events are read from the
/// [ControllerFactCache].
class MachineSetupTaskReporter {
  final UserTasksRepository _userTasksRepository;
  final SystemLifecycleCubit _lifecycleCubit;
  final MachineConfigurationCubit _configurationCubit;
  final ProfileManagementBloc _profileBloc;
  final FixtureTableCubit _fixtureTableCubit;

  late final List<StreamSubscription<void>> _subscriptions;

  final ControllerFactCache _factCache;

  MachineSetupTaskReporter({
    required UserTasksRepository userTasksRepository,
    required SystemLifecycleCubit systemLifecycleCubit,
    required MachineConfigurationCubit configurationCubit,
    required ProfileManagementBloc profileManagementBloc,
    required FixtureTableCubit fixtureTableCubit,
    required ControllerFactCache factCache,
  }) : _userTasksRepository = userTasksRepository,
       _lifecycleCubit = systemLifecycleCubit,
       _configurationCubit = configurationCubit,
       _profileBloc = profileManagementBloc,
       _fixtureTableCubit = fixtureTableCubit,
       _factCache = factCache {
    _subscriptions = [
      _factCache.changes.listen((_) => _evaluate()),
      // Each owner emits for changes this reporter does not read, the
      // configuration once per setting. A stream of the value read, with
      // repeats dropped, derives only when that value changes.
      _lifecycleCubit.stream
          .map((_) => _lifecycleFacts)
          .distinct()
          .listen((_) => _evaluate()),
      _configurationCubit.stream
          .map((_) => (_toolChangeMode, _reportInches))
          .distinct()
          .listen((_) => _evaluate()),
      _profileBloc.stream
          .map((_) => _toolSetter)
          .distinct()
          .listen((_) => _evaluate()),
      _fixtureTableCubit.stream
          .map((_) => _toolChangePosition)
          .distinct()
          .listen((_) => _evaluate()),
    ];
    _evaluate();
  }

  /// The lifecycle facts the tasks depend on: the phase, the controller's
  /// safety state, whether initialization is command-gated, whether the
  /// configuration is owed, and whether a pendant holds the controller's
  /// input.
  (SystemPhase, SafetyState?, bool, bool, bool?) get _lifecycleFacts {
    final lifecycleState = _lifecycleCubit.state;
    return (
      lifecycleState.lifecycle.phase,
      lifecycleState.lastKnownSafetyState,
      lifecycleState.initializationCommandGated,
      lifecycleState.initializationOwed,
      lifecycleState.mpgMode,
    );
  }

  bool? get _reportInches =>
      _configurationCubit.currentConfiguration?.reportInches;

  ToolChangeMode? get _toolChangeMode =>
      _configurationCubit.currentConfiguration?.toolChangeMode;

  WellKnownDestination? get _toolSetter =>
      _profileBloc.state.activeProfile?.toolSetter;

  /// The G30 position, null until the controller reports it.
  Point? get _toolChangePosition => _fixtureTableCubit
      .state
      .homePositions[MachineDestinationKind.toolChange]
      ?.coordinates;

  /// Derives the tasks from current facts and hands over the set for
  /// each source. The repository decides what that changes.
  void _evaluate() {
    final (phase, safetyState, initializationCommandGated, _, mpgMode) =
        _lifecycleFacts;
    _userTasksRepository.replaceConditionTasks(.machineState, [
      ?MachineSetupTaskPolicy.alarmTask(
        phase: phase,
        safetyState: safetyState,
        initializationCommandGated: initializationCommandGated,
      ),
      ...MachineSetupTaskPolicy.controllerModeTasks(
        phase: phase,
        mpgMode: mpgMode,
        reportInches: _reportInches,
      ),
    ]);
    _userTasksRepository.replaceConditionTasks(
      .sanityCheck,
      MachineSetupTaskPolicy.sanityTasks(
        phase: phase,
        machineUnitsReported: _factCache.machineUnitsReported,
        g92Offset: _factCache.g92Offset,
        toolChangePosition: _toolChangePosition,
        toolLengthOffset: _factCache.toolLengthOffset,
        toolNumber: _factCache.toolNumber,
        toolChangeMode: _toolChangeMode,
        toolSetter: _toolSetter,
      ),
    );
  }

  /// Stops listening and clears the reported tasks.
  void dispose() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _userTasksRepository.replaceConditionTasks(.machineState, const []);
    _userTasksRepository.replaceConditionTasks(.sanityCheck, const []);
  }
}

/// Disposes [reporter] when the service locator releases it.
void disposeMachineSetupTaskReporter(MachineSetupTaskReporter reporter) =>
    reporter.dispose();
