import 'package:gcode_core/gcode_core.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../blocs/program_execution/execution_cursor.dart';
import 'spindle_arc_motion.dart';

/// A typed change to what the scene shows, produced by one input source.
///
/// A patch carries values, never the state object of the source it came
/// from, so the scene coordinator depends on no source's types.
sealed class ScenePatch {
  const ScenePatch();
}

/// The machine configuration as of now, and whether the system was
/// operational when it was read.
final class MachineConfigurationPatch extends ScenePatch {
  const MachineConfigurationPatch({
    required this.isOperational,
    required this.configuration,
  });

  final bool isOperational;

  /// Null when the controller has reported no configuration.
  final MachineConfiguration? configuration;
}

/// The system lifecycle changed phase, capabilities, or profile.
final class LifecyclePatch extends ScenePatch {
  const LifecyclePatch({
    required this.isOperational,
    required this.canJog,
    required this.machineName,
    required this.configuration,
  });

  final bool isOperational;
  final bool canJog;

  /// The active profile's name, shown on the envelope label.
  final String? machineName;

  /// The configuration as of this lifecycle change. Settings may arrive
  /// before the system is operational, so entering operational re-applies
  /// the configuration.
  final MachineConfigurationPatch configuration;
}

/// The machine reported its position.
final class MachineCoordinatesPatch extends ScenePatch {
  const MachineCoordinatesPatch({
    required this.machinePosition,
    required this.workCoordinateOffset,
  });

  /// Null when the controller has reported no position.
  final Point? machinePosition;

  /// The active work coordinate offset: as reported, or derived from the
  /// machine and work positions. Null when neither is available.
  final vm.Vector3? workCoordinateOffset;
}

/// The route owner's state changed: the destinations it offers, or
/// whether it offers routes at all.
///
/// The patch carries none of them. The scene reads them from
/// [SceneSnapshots.destinations] and [SceneSnapshots.currentRoutes] as it
/// composes.
final class RoutesPatch extends ScenePatch {
  const RoutesPatch();
}

/// The route owner built its routes again, because an input they read
/// changed: the machine position, a destination, the profile or the
/// configuration.
final class RoutesRebuiltPatch extends ScenePatch {
  const RoutesRebuiltPatch();
}

/// The program execution cursor moved, or the run ended.
final class ExecutionPatch extends ScenePatch {
  const ExecutionPatch({
    required this.cursor,
    required this.clearsProgress,
    required this.runPhase,
    this.program,
    this.runStartPosition,
  });

  /// The machine position the run began at, as the run's owner publishes
  /// it, or null with no run or when the run's start is unknown.
  final Point? runStartPosition;

  /// Where the program is, while one is loaded and running or draining.
  final ExecutionCursor? cursor;

  /// The program the run executes, or null with no run. A cursor indexes
  /// this program's moves.
  final GCodeFile? program;

  /// Whether, with no cursor, the progress shown so far is cleared. False
  /// for transient and error states, which hold the last cursor.
  final bool clearsProgress;

  /// Where the run stands, which the framing target reads
  /// (§spec:framing-target).
  final RunPhase runPhase;
}

/// The active profile's scene facts, as the profile repository holds them
/// now. A profile it does not hold, as after a failed load, gives the
/// defaults.
final class ProfilePatch extends ScenePatch {
  const ProfilePatch({
    required this.clearanceHeightOffset,
    required this.machineFront,
  });

  /// How far the clearance plane hangs below the top of the travel; zero
  /// draws no clearance plane.
  final double clearanceHeightOffset;

  /// The side of the machine the operator works from.
  final MachineFront machineFront;
}

/// Pre-run validation classified the toolpath against the envelope.
final class ValidationPatch extends ScenePatch {
  const ValidationPatch({
    required this.envelopeStatus,
    required this.violatingMotionIndices,
  });

  final EnvelopeStatus? envelopeStatus;

  /// Motion command indices that leave the envelope, for toolpath tinting
  /// (§spec:work-envelope-protection).
  final Set<int> violatingMotionIndices;
}

/// The effective envelope derived from the Z reference chain changed.
final class EffectiveEnvelopePatch extends ScenePatch {
  const EffectiveEnvelopePatch(this.effectiveEnvelope);

  final EffectiveEnvelope? effectiveEnvelope;
}

/// The spindle as the controller reports it, which the tool's rotation
/// arcs follow (§spec:tool-activity-glyphs).
final class SpindleActivityPatch extends ScenePatch {
  const SpindleActivityPatch(this.activity);

  final SpindleActivity activity;
}

/// The controller's status reports fell overdue or resumed, so the tool
/// stands at a last known position or at a current one
/// (§spec:status-report-watchdog).
final class ReportFreshnessPatch extends ScenePatch {
  const ReportFreshnessPatch({required this.overdue});

  final bool overdue;
}

/// One input source of the scene: owns its subscription and translates
/// each change into a [ScenePatch].
abstract interface class SceneInputContributor {
  /// Start delivering patches to [onPatch].
  void attach(void Function(ScenePatch patch) onPatch);

  /// Stop delivering patches.
  void dispose();
}

/// Values the scene coordinator reads on demand, outside any patch.
abstract interface class SceneSnapshots {
  /// Whether the link is operational, as the lifecycle holds it now.
  bool get isOperational;

  /// The active work coordinate system's name (`G54`), or null.
  String? get wcsLabel;

  /// The destinations the route owner offers, as its state holds them at
  /// the read, or null while it offers no routes: the link is not
  /// operational, or the owner could not build them.
  List<Destination>? get destinations;

  /// The clearance routes the route owner builds from its inputs as they
  /// stand at the read, keyed by [Destination.routeKey]. Empty while the
  /// owner knows no start point. A [RoutesRebuiltPatch] says when they
  /// changed.
  Map<String, ClearanceRoute> get currentRoutes;

  /// The run time profile of [program], as its owner holds it for the
  /// machine definition at the read, or null while it has none
  /// (§spec:execution-time-estimation). The owner returns the instance it
  /// holds while its inputs stand, so a reader keys on its identity.
  ExecutionTimeProfile? timeProfileFor(GCodeFile? program);

  /// The feed override the controller reports, in percent, or 100 while
  /// it reports none.
  int get feedOverridePercent;

  /// The rapid override the controller reports, in percent, or 100 while
  /// it reports none.
  int get rapidOverridePercent;
}
