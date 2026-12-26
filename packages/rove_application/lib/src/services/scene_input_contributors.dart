import 'dart:async';

import 'package:gcode_core/gcode_core.dart';
import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../blocs/machine_configuration_cubit.dart';
import '../blocs/machine_coordinates_cubit.dart';
import '../blocs/machine_performance_cubit.dart';
import '../blocs/machine_safety_cubit.dart';
import '../blocs/pre_run_validation/pre_run_validation_cubit.dart';
import '../blocs/pre_run_validation/pre_run_validation_state.dart';
import '../blocs/program_execution/execution_cursor.dart';
import '../blocs/program_execution/program_execution_bloc.dart';
import '../blocs/route_management/route_management_cubit.dart';
import '../blocs/route_management/route_management_state.dart';
import '../blocs/system_lifecycle/system_lifecycle_cubit.dart';
import '../blocs/system_lifecycle/system_lifecycle_state.dart';
import '../blocs/z_reference_chain_cubit.dart';
import 'report_freshness.dart';
import 'scene_inputs.dart';
import 'spindle_arc_motion.dart';
import 'timed_path_ahead.dart';

final _log = Logger('SceneInputs');

/// Shared shape of a contributor that follows one stream: subscribe on
/// attach, translate each state, cancel on dispose.
abstract class _StreamSceneContributor<S> implements SceneInputContributor {
  StreamSubscription<S>? _subscription;

  /// The stream to follow.
  Stream<S> get states;

  /// A name for the source, for the error log.
  String get source;

  /// Translate one state into a patch.
  ScenePatch translate(S state);

  @override
  void attach(void Function(ScenePatch patch) onPatch) {
    _subscription = states.listen(
      (state) => onPatch(translate(state)),
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              '$source transport failure: ${error.message}',
              error.cause,
            );
          case ProtocolFailure():
            _log.severe(
              '$source protocol failure: ${error.message}',
              error.cause,
            );
          case CommandRejection():
            _log.severe('$source command rejected: ${error.message}');
          default:
            _log.severe('$source stream error: $error');
        }
      },
    );
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _subscription = null;
  }
}

/// The configuration as of now, with the lifecycle's current phase.
MachineConfigurationPatch _configurationPatch(
  MachineConfigurationCubit configuration,
  SystemLifecycleCubit lifecycle,
) => MachineConfigurationPatch(
  isOperational: lifecycle.state.lifecycle.isOperational,
  configuration: configuration.currentConfiguration,
);

/// A notice each time the route management cubit's state changes, and
/// each time it builds its routes again.
///
/// The scene reads the destinations and the routes through
/// [SceneSnapshots] when either patch arrives (§spec:memoized-derivations).
class RouteSceneContributor
    extends _StreamSceneContributor<RouteManagementState> {
  RouteSceneContributor(this._cubit);

  final RouteManagementCubit _cubit;

  StreamSubscription<void>? _rebuilds;

  @override
  Stream<RouteManagementState> get states => _cubit.stream;

  @override
  String get source => 'Route management';

  @override
  ScenePatch translate(RouteManagementState state) => const RoutesPatch();

  @override
  void attach(void Function(ScenePatch patch) onPatch) {
    super.attach(onPatch);
    _rebuilds = _cubit.routesRebuilt.listen(
      (_) => onPatch(const RoutesRebuiltPatch()),
    );
  }

  @override
  void dispose() {
    _rebuilds?.cancel();
    _rebuilds = null;
    super.dispose();
  }
}

/// Machine configuration from the configuration cubit.
class MachineConfigurationSceneContributor
    extends _StreamSceneContributor<MachineConfigurationState> {
  MachineConfigurationSceneContributor(this._cubit, this._lifecycle);

  final MachineConfigurationCubit _cubit;
  final SystemLifecycleCubit _lifecycle;

  @override
  Stream<MachineConfigurationState> get states => _cubit.stream;

  @override
  String get source => 'Machine configuration';

  @override
  ScenePatch translate(MachineConfigurationState state) =>
      _configurationPatch(_cubit, _lifecycle);
}

/// Machine position and work offset from the coordinates cubit.
class MachineCoordinatesSceneContributor
    extends _StreamSceneContributor<MachineCoordinatesState> {
  MachineCoordinatesSceneContributor(this._cubit);

  final MachineCoordinatesCubit _cubit;

  @override
  Stream<MachineCoordinatesState> get states => _cubit.stream;

  @override
  String get source => 'Machine coordinates';

  @override
  ScenePatch translate(MachineCoordinatesState state) {
    Point? machinePosition;
    vm.Vector3? workCoordinateOffset;

    if (state case final MachineCoordinatesUpdated coordsUpdated) {
      final mPos = coordsUpdated.machinePosition;
      final wPos = coordsUpdated.workPosition;

      if (mPos != null) {
        machinePosition = Point.xyz(mPos.x, mPos.y, mPos.z);
      }

      // Derive WCO from explicit offsets or by computing MPos - WPos
      final wco = coordsUpdated.workCoordinateOffsets;
      if (wco != null) {
        workCoordinateOffset = vm.Vector3(wco.x, wco.y, wco.z);
      } else if (mPos != null && wPos != null) {
        workCoordinateOffset = vm.Vector3(
          mPos.x - wPos.x,
          mPos.y - wPos.y,
          mPos.z - wPos.z,
        );
      }
    }

    return MachineCoordinatesPatch(
      machinePosition: machinePosition,
      workCoordinateOffset: workCoordinateOffset,
    );
  }
}

/// Lifecycle phase, jog capability and profile name from the lifecycle
/// cubit, with the configuration as of each change.
class LifecycleSceneContributor
    extends _StreamSceneContributor<SystemLifecycleState> {
  LifecycleSceneContributor(this._cubit, this._configuration);

  final SystemLifecycleCubit _cubit;
  final MachineConfigurationCubit _configuration;

  @override
  Stream<SystemLifecycleState> get states => _cubit.stream;

  @override
  String get source => 'Lifecycle';

  @override
  ScenePatch translate(SystemLifecycleState state) {
    final lifecycle = state.lifecycle;
    return LifecyclePatch(
      isOperational: lifecycle.isOperational,
      canJog:
          lifecycle is SystemLifecycleOperational &&
          lifecycle.capabilities.contains(MachineCapability.canJog),
      machineName: state.profileName,
      configuration: _configurationPatch(_configuration, _cubit),
    );
  }
}

/// The execution cursor from the program execution bloc.
class ProgramExecutionSceneContributor
    extends _StreamSceneContributor<ProgramExecutionState> {
  ProgramExecutionSceneContributor(this._bloc);

  final ProgramExecutionBloc _bloc;

  @override
  Stream<ProgramExecutionState> get states => _bloc.stream;

  @override
  String get source => 'Program execution';

  // The cursor is derived once by [resolveExecutionCursor] and shared with
  // the gcode overlay, so the two visualizers cannot drift on the current
  // line (§spec:program-execution). Non-null while a program is loaded —
  // including the interpreter-abort drain (§spec:linuxcnc-program-execution),
  // where committed motion is still draining and the visualizer keeps
  // following the machine to its resting line rather than freezing.
  @override
  ScenePatch translate(ProgramExecutionState state) => ExecutionPatch(
    cursor: resolveExecutionCursor(state),
    clearsProgress: !state.keepsRun,
    runPhase: runPhaseOf(state),
    program: _runProgram(state),
    runStartPosition: _bloc.runStartPosition,
  );

  /// The program the run in [state] executes, or null with no run.
  static GCodeFile? _runProgram(ProgramExecutionState state) => switch (state) {
    // A stop sent with no run of Rove's names no program.
    ProgramExecutionStarting(:final GCodeFile? programFile) ||
    ProgramExecutionRunning(:final GCodeFile? programFile) ||
    ProgramExecutionPaused(:final GCodeFile? programFile) ||
    ProgramExecutionToolChange(:final GCodeFile? programFile) ||
    ProgramExecutionAborting(:final GCodeFile? programFile) ||
    ProgramExecutionError(:final GCodeFile? programFile) ||
    ProgramExecutionInterrupted(:final GCodeFile? programFile) ||
    ProgramExecutionCompleted(:final GCodeFile? programFile) ||
    ProgramExecutionStopping(:final GCodeFile? programFile) ||
    ProgramExecutionStopped(:final GCodeFile? programFile) => programFile,
    ProgramExecutionInitial() || ProgramExecutionIdle() => null,
  };
}

/// The active profile's clearance offset and operator side, read from the
/// profile repository as it holds them each time its active profile
/// changes, and once on attach (§spec:derived-state).
class ProfileSceneContributor extends _StreamSceneContributor<MachineProfile?> {
  ProfileSceneContributor(this._profiles);

  final ProfileRepository _profiles;

  @override
  Stream<MachineProfile?> get states => _profiles.activeProfileStream;

  @override
  String get source => 'Active profile';

  // The repository holds the profile when the change is read, so the
  // patch reads it there and not from the event.
  @override
  ScenePatch translate(MachineProfile? state) {
    final profile = _profiles.activeProfile;
    return ProfilePatch(
      clearanceHeightOffset: profile?.clearanceHeightOffset ?? 0.0,
      machineFront: profile?.machineFront ?? MachineFront.standard,
    );
  }

  /// Delivers the profile the repository holds now, which may have become
  /// active before the scene was built, then follows its changes.
  ///
  /// A change between the first delivery and the subscription is not
  /// lost. Both run in one synchronous step, and [translate] reads the
  /// repository rather than the event, so the first delivery or the next
  /// patch carries the profile as the repository then holds it.
  @override
  void attach(void Function(ScenePatch patch) onPatch) {
    onPatch(translate(_profiles.activeProfile));
    super.attach(onPatch);
  }
}

/// The envelope classification from pre-run validation.
class ValidationSceneContributor
    extends _StreamSceneContributor<PreRunValidationState> {
  ValidationSceneContributor(this._cubit);

  final PreRunValidationCubit _cubit;

  @override
  Stream<PreRunValidationState> get states => _cubit.stream;

  @override
  String get source => 'Pre-run validation';

  @override
  ScenePatch translate(PreRunValidationState state) => ValidationPatch(
    envelopeStatus: state.envelopeClassification?.status,
    violatingMotionIndices: _violatingMotionIndices(state),
  );

  /// The motion command indices that violate the envelope. Each index is
  /// an index into the path's motion commands, for toolpath tinting.
  static Set<int> _violatingMotionIndices(PreRunValidationState state) {
    if (state is! PreRunValidationCompleted) return const {};
    final envelopeErrors = state.report.errors.where(
      (e) => e.stage == ValidationStage.envelope && e.motionIndex != null,
    );
    if (envelopeErrors.isEmpty) return const {};
    return envelopeErrors.map((e) => e.motionIndex!).toSet();
  }
}

/// The effective envelope from the Z reference chain cubit.
class ZReferenceChainSceneContributor
    extends _StreamSceneContributor<ZReferenceChainState> {
  ZReferenceChainSceneContributor(this._cubit);

  final ZReferenceChainCubit _cubit;

  @override
  Stream<ZReferenceChainState> get states => _cubit.stream;

  @override
  String get source => 'Z reference chain';

  @override
  ScenePatch translate(ZReferenceChainState state) =>
      EffectiveEnvelopePatch(state.effectiveEnvelope);
}

/// The spindle as the controller reports it: whether it runs and which
/// way from the safety projection, and how near commanded speed from the
/// feed and spindle report (§spec:tool-activity-glyphs).
class SpindleActivitySceneContributor implements SceneInputContributor {
  SpindleActivitySceneContributor(this._safety, this._performance);

  final MachineSafetyCubit _safety;
  final MachinePerformanceCubit _performance;
  final List<StreamSubscription<Object>> _subscriptions = [];
  SpindleActivity? _last;

  @override
  void attach(void Function(ScenePatch patch) onPatch) {
    void send() {
      final activity = _activity();
      if (activity == _last) return;
      _last = activity;
      onPatch(SpindleActivityPatch(activity));
    }

    _subscriptions
      ..add(_safety.stream.listen((_) => send()))
      ..add(_performance.stream.listen((_) => send()));
  }

  SpindleActivity _activity() {
    final projection = switch (_safety.state) {
      MachineSafetyUpdated(:final projection) => projection,
      _ => null,
    };
    if (projection == null) return SpindleActivity.unknown;
    return SpindleActivity(
      running: projection.spindleRunning ?? false,
      clockwise: projection.spindleClockwise,
      speedRatio: switch (_performance.state) {
        MachinePerformanceUpdated(
          feedSpindleStatus: FeedSpindleStatus(
            :final programmedSpindleRpm,
            actualSpindleRpm: final actual?,
          ),
        )
            when programmedSpindleRpm > 0 =>
          actual / programmedSpindleRpm,
        _ => 1,
      },
    );
  }

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _subscriptions.clear();
  }
}

/// Whether the controller's status reports are overdue, from their one
/// owner (§spec:status-report-watchdog).
class ReportFreshnessSceneContributor extends _StreamSceneContributor<bool> {
  ReportFreshnessSceneContributor(this._freshness);

  final ReportFreshness _freshness;

  @override
  Stream<bool> get states => _freshness.reportsOverdueChanges;

  @override
  String get source => 'Report freshness';

  @override
  ScenePatch translate(bool state) =>
      ReportFreshnessPatch(overdue: _freshness.reportsOverdue);

  /// Delivers the answer as it stands, since a scene can be built during a
  /// stall, then follows its changes.
  @override
  void attach(void Function(ScenePatch patch) onPatch) {
    onPatch(translate(_freshness.reportsOverdue));
    super.attach(onPatch);
  }
}

/// Reads the scene's on-demand values from the cubits that hold them.
class CubitSceneSnapshots implements SceneSnapshots {
  const CubitSceneSnapshots({
    required MachineCoordinatesCubit coordinates,
    required RouteManagementCubit routes,
    required SystemLifecycleCubit lifecycle,
    required ProgramExecutionBloc execution,
    required MachinePerformanceCubit performance,
  }) : _coordinates = coordinates,
       _routes = routes,
       _lifecycle = lifecycle,
       _execution = execution,
       _performance = performance;

  final MachineCoordinatesCubit _coordinates;
  final RouteManagementCubit _routes;
  final SystemLifecycleCubit _lifecycle;
  final ProgramExecutionBloc _execution;
  final MachinePerformanceCubit _performance;

  @override
  ExecutionTimeProfile? timeProfileFor(GCodeFile? program) =>
      _execution.timeProfileFor(program);

  @override
  int get feedOverridePercent => switch (_performance.state) {
    MachinePerformanceUpdated(:final overrides?) => overrides.feedOverride,
    _ => fullOverridePercent,
  };

  @override
  int get rapidOverridePercent => switch (_performance.state) {
    MachinePerformanceUpdated(:final overrides?) => overrides.rapidsOverride,
    _ => fullOverridePercent,
  };

  @override
  bool get isOperational => _lifecycle.state.lifecycle.isOperational;

  @override
  String? get wcsLabel => switch (_coordinates.state) {
    MachineCoordinatesUpdated(:final workCoordinateSystem) =>
      workCoordinateSystem?.gCodeName,
    _ => null,
  };

  @override
  List<Destination>? get destinations => switch (_routes.state) {
    RouteManagementLoaded(:final destinations) => destinations,
    _ => null,
  };

  @override
  Map<String, ClearanceRoute> get currentRoutes => _routes.currentRoutes;
}

/// The scene's input contributors in subscription order.
List<SceneInputContributor> cubitSceneContributors({
  required RouteManagementCubit routes,
  required MachineConfigurationCubit configuration,
  required MachineCoordinatesCubit coordinates,
  required SystemLifecycleCubit lifecycle,
  required ProgramExecutionBloc execution,
  PreRunValidationCubit? validation,
  ZReferenceChainCubit? zReferenceChain,
  ProfileRepository? profiles,
  MachineSafetyCubit? safety,
  MachinePerformanceCubit? performance,
  ReportFreshness? freshness,
}) => [
  RouteSceneContributor(routes),
  MachineConfigurationSceneContributor(configuration, lifecycle),
  MachineCoordinatesSceneContributor(coordinates),
  LifecycleSceneContributor(lifecycle, configuration),
  ProgramExecutionSceneContributor(execution),
  if (validation != null) ValidationSceneContributor(validation),
  if (zReferenceChain != null) ZReferenceChainSceneContributor(zReferenceChain),
  if (profiles != null) ProfileSceneContributor(profiles),
  if ((safety, performance) case (final safety?, final performance?))
    SpindleActivitySceneContributor(safety, performance),
  if (freshness != null) ReportFreshnessSceneContributor(freshness),
];
